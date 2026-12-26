use crate::{
    Error,
    ai::{self, Client, FAILURE, TERRA},
    db_error, photo, voice,
};
use axum::{Extension, Json, extract::State, http::StatusCode};
use backend::models::Log;
use serde::{Deserialize, Serialize};
use serde_json::json;
use sqlx::{PgPool, Postgres, Transaction, types::Json as DbJson};
use uuid::Uuid;

const UNCLEAR: Error = (
    StatusCode::UNPROCESSABLE_ENTITY,
    "Say the recipe name and amounts. For a saved meal, include grams or a fraction of the batch.",
);
const INVALID: Error = (
    StatusCode::BAD_REQUEST,
    "Check the recipe name, ingredients and weights.",
);

#[derive(Clone, PartialEq, Serialize, Deserialize)]
struct Ingredient {
    name: String,
    grams: f64,
    basis_g: f64,
    calories: f64,
    protein_g: f64,
    source: Option<String>,
    state: Option<String>,
}
#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct Recipe {
    pub id: Uuid,
    pub name: String,
    pub variant: String,
    pub weight_g: Option<f64>,
    ingredients: Vec<Ingredient>,
    #[serde(skip_deserializing, skip_serializing_if = "Option::is_none")]
    pub saved_at: Option<String>,
}
fn weight(g: f64) -> bool {
    (0.001..=100000.).contains(&g)
}
impl Recipe {
    pub fn description(&self) -> String {
        self.ingredients
            .iter()
            .map(|i| {
                format!(
                    "{} {} g ({} kcal, {} g protein per {} g)",
                    i.name, i.grams, i.calories, i.protein_g, i.basis_g
                )
            })
            .collect::<Vec<_>>()
            .join(", ")
    }
    pub fn weight(&self) -> f64 {
        self.weight_g
            .unwrap_or_else(|| self.ingredients.iter().map(|i| i.grams).sum())
    }
    pub fn nutrition(&self, grams: f64) -> (f64, f64) {
        let scale = grams / self.weight();
        (
            self.ingredients
                .iter()
                .map(|i| i.grams * i.calories / i.basis_g)
                .sum::<f64>()
                * scale,
            self.ingredients
                .iter()
                .map(|i| i.grams * i.protein_g / i.basis_g)
                .sum::<f64>()
                * scale,
        )
    }
    pub fn validate(&self) -> Result<(), Error> {
        if self.name.trim().is_empty()
            || self.name.len() > 180
            || self.variant.len() > 200
            || self.weight_g.is_some_and(|g| !weight(g))
            || !(1..=64).contains(&self.ingredients.len())
            || self.ingredients.iter().any(|i| {
                i.name.trim().is_empty()
                    || i.name.len() > 240
                    || !weight(i.grams)
                    || !weight(i.basis_g)
                    || !(0.0..=i.basis_g * 10.).contains(&i.calories)
                    || !(0.0..=i.basis_g * 1.1).contains(&i.protein_g)
            })
        {
            return Err(INVALID);
        }
        Ok(())
    }
    pub async fn save(&self, tx: &mut Transaction<'_, Postgres>) -> Result<(), Error> {
        self.validate()?;
        let result = sqlx::query(
            "INSERT INTO carry_recipes (id,batch) VALUES ($1,$2) ON CONFLICT (id) DO NOTHING",
        )
        .bind(self.id)
        .bind(DbJson(self))
        .execute(&mut **tx)
        .await
        .map_err(db_error)?;
        if result.rows_affected() == 0
            && !sqlx::query_scalar::<_, bool>("SELECT batch=$2 FROM carry_recipes WHERE id=$1")
                .bind(self.id)
                .bind(DbJson(self))
                .fetch_one(&mut **tx)
                .await
                .map_err(db_error)?
        {
            return Err((
                StatusCode::CONFLICT,
                "This batch already exists. Save a new version.",
            ));
        }
        Ok(())
    }
}

pub async fn list(State(db): State<PgPool>) -> Result<Json<Vec<Recipe>>, Error> {
    let data: Vec<(DbJson<Recipe>, chrono::DateTime<chrono::Utc>)> =
        sqlx::query_as("SELECT batch,saved_at FROM carry_recipes ORDER BY saved_at DESC, id")
            .fetch_all(&db)
            .await
            .map_err(db_error)?;
    Ok(Json(
        data.into_iter()
            .map(|(DbJson(mut r), time)| {
                r.saved_at = Some(time.to_rfc3339_opts(chrono::SecondsFormat::Secs, true));
                r
            })
            .collect(),
    ))
}
#[derive(Deserialize)]
pub struct Edit {
    before: Recipe,
    after: Recipe,
}

pub async fn edit(State(db): State<PgPool>, Json(edit): Json<Edit>) -> Result<StatusCode, Error> {
    edit.after.validate()?;
    if edit.before.id != edit.after.id {
        return Err(INVALID);
    }
    voice::store::edit(db, edit.before, edit.after).await
}

pub async fn check(
    Extension(client): Extension<Client>,
    Json(mut recipe): Json<Recipe>,
) -> Result<Json<Recipe>, Error> {
    recipe.validate()?;
    let indices = (0..recipe.ingredients.len()).collect();
    research(&client, &mut recipe, indices).await;
    Ok(Json(recipe))
}

// Search only new estimates, not a whole transcript, recipe or saved labels.
// Prioritize substantial ingredients and keep the draft usable if search times out.
async fn research(client: &Client, recipe: &mut Recipe, mut indices: Vec<usize>) {
    let ingredients = &mut recipe.ingredients;
    indices.retain(|&i| {
        matches!(
            ingredients[i].source.as_deref(),
            None | Some("" | "Estimated by Carry")
        )
    });
    indices.sort_by(|&a, &b| ingredients[b].grams.total_cmp(&ingredients[a].grams));
    let mut tasks = tokio::task::JoinSet::new();
    let limit = std::sync::Arc::new(tokio::sync::Semaphore::new(5));
    for i in indices.into_iter().take(10) {
        let item = &mut ingredients[i];
        item.source = Some("Estimated by Carry".into());
        let name = item.name.clone();
        let client = client.clone();
        let gate = limit.clone();
        tasks.spawn(super::debug::child(async move {
            let _permit = gate.acquire().await.unwrap();
            (i, client.label(&name).await)
        }));
    }
    let _ = tokio::time::timeout(std::time::Duration::from_secs(15), async {
        while let Some(result) = tasks.join_next().await {
            let Ok((i, Some(label))) = result else {
                continue;
            };
            if weight(label.basis_g)
                && (0.0..=10. * label.basis_g).contains(&label.calories)
                && (0.0..=1.1 * label.basis_g).contains(&label.protein_g)
            {
                let item = &mut ingredients[i];
                // A small serving on a US label can round a nonzero sauce down to 0.
                // Don't scale those rounded zeros up to a full batch.
                if label.calories == 0.0
                    && label.protein_g == 0.0
                    && (item.calories > 0.0 || item.protein_g > 0.0)
                {
                    continue;
                }
                item.basis_g = label.basis_g;
                item.calories = label.calories;
                item.protein_g = label.protein_g;
                item.source = Some(label.url);
            }
        }
    })
    .await;
}
#[derive(Deserialize)]
pub struct Commit {
    review_id: Option<Uuid>,
    batch: Option<Recipe>,
    rows: Vec<Log>,
    #[serde(default)]
    links: Vec<voice::store::Link>,
    #[serde(default)]
    photos: Vec<Uuid>,
}
pub async fn commit(
    State(db): State<PgPool>,
    Extension(reviews): Extension<voice::store::Reviews>,
    Json(input): Json<Commit>,
) -> Result<StatusCode, Error> {
    voice::store::save(
        db,
        input.rows,
        input.batch,
        input.links,
        input.photos,
        input.review_id.map(|id| (reviews, id)),
    )
    .await
}

#[derive(Deserialize)]
#[serde(tag = "action", rename_all = "lowercase")]
enum Change {
    Add {
        ingredient: Ingredient,
    },
    Remove {
        index: usize,
    },
    Resize {
        index: usize,
        grams: f64,
    },
    Replace {
        index: usize,
        ingredient: Ingredient,
    },
}
#[derive(Deserialize)]
struct Patch {
    name: String,
    variant: String,
    weight_g: Option<f64>,
    changes: Vec<Change>,
}
pub async fn make(client: &Client, text: &str, base: Option<&Recipe>) -> Result<Recipe, Error> {
    let input = json!({"transcript":text,"base":base.map(|r|json!({"name":r.name,"variant":r.variant,"rows":r.ingredients.iter().enumerate().map(|(i,v)|json!([i+1,v.name,v.grams,v.basis_g,v.calories,v.protein_g,v.state])).collect::<Vec<_>>() }))});
    let mut patches = client
        .ask::<Patch>(
            TERRA,
            "medium",
            include_str!("batch.txt"),
            &input.to_string(),
        )
        .await?;
    if patches.len() != 1 {
        return Err(UNCLEAR);
    }
    let patch = patches.remove(0);
    // Only the named ingredients may change. Indices refer to the original, even after a removal.
    let mut slots: Vec<_> = base
        .into_iter()
        .flat_map(|r| r.ingredients.iter().cloned().map(Some))
        .collect();
    let mut extra = vec![];
    let mut replaced = vec![false; slots.len()];
    for change in patch.changes {
        match change {
            Change::Add { ingredient } => extra.push(ingredient),
            Change::Remove { index } => *slot(&mut slots, index)? = None,
            Change::Resize { index, grams } => {
                slot(&mut slots, index)?.as_mut().ok_or(UNCLEAR)?.grams = grams
            }
            Change::Replace { index, ingredient } => {
                *slot(&mut slots, index)? = Some(ingredient);
                replaced[index - 1] = true;
            }
        }
    }
    let (mut ingredients, changed): (Vec<_>, Vec<_>) = slots
        .into_iter()
        .zip(replaced)
        .filter_map(|(row, changed)| row.map(|r| (r, changed)))
        .chain(extra.into_iter().map(|r| (r, true)))
        .unzip();
    let mut lookup = vec![];
    for (i, changed) in changed.into_iter().enumerate() {
        if changed && ingredients[i].source.as_deref() != Some("Your label") {
            ingredients[i].source = Some("Estimated by Carry".into());
            lookup.push(i);
        }
    }
    let mut batch = Recipe {
        id: Uuid::new_v4(),
        name: patch.name,
        variant: patch.variant,
        weight_g: patch.weight_g,
        ingredients,
        saved_at: None,
    };
    batch.validate()?;
    research(client, &mut batch, lookup).await;
    Ok(batch)
}
fn slot(slots: &mut [Option<Ingredient>], index: usize) -> Result<&mut Option<Ingredient>, Error> {
    slots
        .get_mut(index.checked_sub(1).ok_or(UNCLEAR)?)
        .ok_or(UNCLEAR)
}

#[derive(Deserialize)]
pub struct Transcript {
    text: String,
    draft: Option<Vec<ai::Entry>>,
    // In the order of the transcript's [photo N] marks.
    #[serde(default)]
    photos: Vec<Uuid>,
    #[serde(default)]
    recipe: bool,
    #[serde(default)]
    voice: bool,
    #[serde(flatten)]
    calendar: voice::CalendarInput,
}
#[derive(Deserialize)]
#[serde(tag = "kind", rename_all = "lowercase")]
enum Action {
    Make {
        base: Option<usize>,
    },
    Portion {
        index: usize,
        grams: Option<f64>,
        fraction: Option<f64>,
    },
    Food {
        name: String,
        amount: Option<f64>,
        unit: Option<String>,
        seen: Option<bool>,
        #[serde(flatten)]
        values: ai::LabelValues,
    },
    Clarify {
        question: Option<String>,
    },
    Correct {
        index: usize,
        calories: Option<f64>,
        protein: Option<f64>,
        grams: Option<f64>,
    },
    Remove {
        index: usize,
    },
    History {
        #[serde(default)]
        dates: Vec<chrono::NaiveDate>,
        search: Option<String>,
    },
}
#[derive(Serialize)]
struct Portion {
    batch: Recipe,
    grams: Option<f64>,
    fraction: Option<f64>,
}
#[derive(Serialize)]
struct EditRow {
    index: usize,
    remove: bool,
    calories: Option<f64>,
    protein: Option<f64>,
    grams: Option<f64>,
}

#[derive(Serialize, Default)]
pub struct Draft {
    #[serde(skip_serializing_if = "Vec::is_empty")]
    edits: Vec<EditRow>,
    batch: Option<Recipe>,
    foods: Vec<ai::Entry>,
    portions: Vec<Portion>,
    #[serde(skip_serializing_if = "Option::is_none")]
    voice: Option<voice::Review>,
}

pub async fn interpret(
    State(db): State<PgPool>,
    Extension(client): Extension<Client>,
    Extension(reviews): Extension<voice::store::Reviews>,
    Json(input): Json<Transcript>,
) -> Result<Json<Draft>, Error> {
    if input.text.trim().is_empty() || input.text.len() > 5000 {
        return Err(UNCLEAR);
    }
    let Json(book) = list(State(db.clone())).await?;
    let catalog: Vec<_> = book
        .iter()
        .enumerate()
        .map(|(i, r)| json!([i + 1, r.name, r.variant, r.saved_at]))
        .collect();
    let smart = input.voice && !input.recipe;
    // A correction to a reviewed draft works from its rows, not the photos again.
    let images = if smart && input.draft.is_none() {
        photo::load(&db, &input.photos).await?
    } else {
        vec![]
    };
    let mut data = json!({"catalog":catalog,"recipe_mode":input.recipe,"transcript":input.text});
    let prompt = if let Some(rows) = &input.draft {
        if !smart || rows.is_empty() || rows.len() > 64 {
            return Err(UNCLEAR);
        }
        data["draft"] = json!(rows);
        concat!(include_str!("interpret.txt"), include_str!("correct.txt"))
    } else if smart {
        data["today"] = json!(input.calendar.today);
        data["selected_day"] = json!(input.calendar.day);
        if !images.is_empty() {
            concat!(
                include_str!("interpret.txt"),
                include_str!("voice/gate.txt"),
                include_str!("photo.txt")
            )
        } else {
            concat!(
                include_str!("interpret.txt"),
                include_str!("voice/gate.txt")
            )
        }
    } else {
        include_str!("interpret.txt")
    };
    let plan: Vec<Action> = client
        .ask_about(TERRA, "low", prompt, &data.to_string(), &images)
        .await?;
    if let [Action::Clarify { question: Some(q) }] = plan.as_slice()
        && !q.trim().is_empty()
        && q.len() <= 512
    {
        return Ok(Json(Draft {
            voice: Some(voice::Review::ask(q)),
            ..Default::default()
        }));
    }
    if smart && input.draft.is_none() {
        let history = plan.iter().find_map(|s| match s {
            Action::History { dates, search } => Some((dates.as_slice(), search.as_deref())),
            _ => None,
        });
        if let Some((dates, search)) = history {
            let review = voice::plan(
                &db,
                &client,
                &reviews,
                input.calendar,
                &input.text,
                dates,
                search,
            )
            .await?;
            return Ok(Json(Draft {
                voice: Some(review),
                ..Default::default()
            }));
        }
    }
    if plan.is_empty() || plan.len() > 33 {
        return Err(UNCLEAR);
    }
    let lookup = |index: usize| {
        book.get(index.checked_sub(1).ok_or(UNCLEAR)?)
            .ok_or(UNCLEAR)
    };
    let mut edits = vec![];
    let mut prepare = None;
    let mut ordinary = vec![];
    let mut marks = vec![];
    let mut portions = vec![];
    for step in plan {
        match step {
            Action::Make { base } if prepare.is_none() && input.draft.is_none() => {
                prepare = Some(base.map(lookup).transpose()?)
            }
            Action::Food {
                name,
                amount,
                unit,
                seen,
                values,
            } => {
                marks.push(seen == Some(true));
                ordinary.push(((name, amount, unit), values))
            }
            Action::Correct {
                index,
                calories,
                protein,
                grams,
            } if calories.is_some() || protein.is_some() || grams.is_some() => {
                edits.push(EditRow {
                    index,
                    remove: false,
                    calories,
                    protein,
                    grams,
                });
            }
            Action::Remove { index } => edits.push(EditRow {
                index,
                remove: true,
                calories: None,
                protein: None,
                grams: None,
            }),
            Action::Portion {
                index,
                grams,
                fraction,
            } if grams.is_some() != fraction.is_some()
                && grams.is_none_or(weight)
                && fraction.is_none_or(|f| f > 0. && f <= 1.) =>
            {
                portions.push((index, grams, fraction))
            }
            _ => return Err(UNCLEAR),
        }
    }
    let mut touched = std::collections::BTreeSet::new();
    for edit in &edits {
        if edit.index == 0
            || edit.index > input.draft.as_ref().map_or(0, Vec::len)
            || !touched.insert(edit.index)
            || edit.grams.is_some_and(|g| !weight(g))
            || edit.calories.is_some_and(|n| !(0.0..=100000.).contains(&n))
            || edit.protein.is_some_and(|n| !(0.0..=10000.).contains(&n))
        {
            return Err(INVALID);
        }
    }
    if input.recipe && prepare.is_none() {
        return Err(UNCLEAR);
    }
    let (batch, mut foods) = tokio::try_join!(
        async {
            match prepare {
                Some(base) => make(&client, &input.text, base).await.map(Some),
                None => Ok(None),
            }
        },
        ai::labeled(&client, ordinary)
    )?;
    for (food, seen) in foods.iter_mut().zip(marks) {
        if seen && !images.is_empty() {
            food.seen = true;
            food.name = ai::guessed(std::mem::take(&mut food.name));
        }
    }
    let portions = portions
        .into_iter()
        .map(|(index, grams, fraction)| {
            let recipe = if index == 0 {
                batch.as_ref().ok_or(FAILURE)?
            } else {
                lookup(index)?
            };
            Ok(Portion {
                batch: recipe.clone(),
                grams,
                fraction,
            })
        })
        .collect::<Result<_, Error>>()?;
    Ok(Json(Draft {
        edits,
        batch,
        foods,
        portions,
        voice: None,
    }))
}
