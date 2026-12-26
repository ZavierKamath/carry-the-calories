//! One private diary per server. Serialize writes on a singleton revision, never across a model call.
use super::*;
use axum::{Extension, Json, extract::State};
use sqlx::{Postgres, Transaction, types::Json as DbJson};
use std::{
    collections::VecDeque,
    sync::{Arc, Mutex},
    time::{Duration, Instant},
};

type Tx = Transaction<'static, Postgres>;
pub const STALE: Error = (
    StatusCode::CONFLICT,
    "The diary changed or the review expired. Check again before saving.",
);

#[derive(Deserialize)]
pub struct Link {
    id: Uuid,
    batch_id: Uuid,
}

#[derive(Clone, Default, Serialize, Deserialize, PartialEq)]
pub struct Memory {
    pub links: BTreeMap<Uuid, Uuid>,
    // Grams given away or discarded. Missing means we don't know the starting balance.
    pub shared: BTreeMap<Uuid, f64>,
    pub usuals: BTreeMap<String, Vec<Log>>,
    pub last: Vec<Uuid>,
}

#[derive(Clone, Default, Serialize, Deserialize)]
pub struct Change {
    pub rows: Vec<Log>,
    pub remove: Vec<Uuid>,
    pub recipe: Option<Recipe>,
    pub drop_recipe: Option<Uuid>,
    pub memory: Memory,
}

#[derive(Default, Serialize, Deserialize)]
#[serde(default)]
pub struct Journal {
    pub revision: Uuid,
    pub memory: Memory,
    pub undo: Option<Change>,
}

pub async fn lock(db: &PgPool) -> Result<(Tx, Journal), Error> {
    let mut tx = db.begin().await.map_err(db_error)?;
    let DbJson(journal) =
        sqlx::query_scalar("SELECT data FROM carry_voice WHERE singleton FOR UPDATE")
            .fetch_one(&mut *tx)
            .await
            .map_err(db_error)?;
    Ok((tx, journal))
}

fn validate(rows: &[Log]) -> Result<(), Error> {
    let mut ids = BTreeSet::new();
    if rows.len() > 64
        || rows.iter().any(|r| {
            !ids.insert(r.id)
                || r.name.trim().is_empty()
                || r.name.len() > 512
                || !(0.0..=100000.).contains(&r.calories)
                || !(0.0..=10000.).contains(&r.protein)
                || r.grams.is_some_and(|g| !(0.0..=100000.).contains(&g))
        })
    {
        return Err(INVALID);
    }
    Ok(())
}

// All mutations, including manual edits, invalidate pending reviews and have a one-step inverse.
async fn write(
    mut tx: Tx,
    journal: Journal,
    mut change: Change,
    id: Uuid,
    undoing: bool,
    legacy: bool,
) -> Result<StatusCode, Error> {
    validate(&change.rows)?;
    let ids: Vec<_> = change
        .rows
        .iter()
        .map(|r| r.id)
        .chain(change.remove.iter().copied())
        .collect();
    let before: Vec<Log> = sqlx::query_as("SELECT id, datetime, diary_day, name, calories, protein, grams FROM logs WHERE id=ANY($1) FOR UPDATE")
        .bind(&ids).fetch_all(&mut *tx).await.map_err(db_error)?;
    let mut inverse = Change {
        memory: journal.memory,
        rows: before,
        ..Default::default()
    };
    for row in &mut change.rows {
        row.name = row.name.trim().to_string();
        if let Some(old) = inverse.rows.iter().find(|r| r.id == row.id) {
            if legacy {
                row.datetime = old.datetime;
                row.diary_day = old.diary_day;
            }
        } else {
            inverse.remove.push(row.id);
        }
    }
    if let Some(batch) = &change.recipe {
        batch.validate()?;
        let old: Option<DbJson<Recipe>> =
            sqlx::query_scalar("SELECT batch FROM carry_recipes WHERE id=$1 FOR UPDATE")
                .bind(batch.id)
                .fetch_optional(&mut *tx)
                .await
                .map_err(db_error)?;
        if let Some(DbJson(old)) = old {
            if legacy && old != *batch {
                return Err(STALE);
            }
            if old != *batch {
                inverse.recipe = Some(old);
                sqlx::query("UPDATE carry_recipes SET batch=$2 WHERE id=$1")
                    .bind(batch.id)
                    .bind(DbJson(batch))
                    .execute(&mut *tx)
                    .await
                    .map_err(db_error)?;
            }
        } else {
            batch.save(&mut tx).await?;
            inverse.drop_recipe = Some(batch.id);
        }
    }
    if let Some(batch) = change.drop_recipe {
        sqlx::query("DELETE FROM carry_recipes WHERE id=$1")
            .bind(batch)
            .execute(&mut *tx)
            .await
            .map_err(db_error)?;
    }
    if !undoing
        && inverse.drop_recipe.is_none()
        && inverse.recipe.is_none()
        && inverse.remove.is_empty()
        && inverse.memory == change.memory
        && inverse.rows.len() == change.rows.len()
        && change.rows.iter().all(|r| inverse.rows.contains(r))
    {
        return Ok(StatusCode::NO_CONTENT);
    }
    if !change.remove.is_empty() {
        sqlx::query("DELETE FROM logs WHERE id=ANY($1)")
            .bind(&change.remove)
            .execute(&mut *tx)
            .await
            .map_err(db_error)?;
    }
    if !change.rows.is_empty() {
        sqlx::query("INSERT INTO logs (id,datetime,name,calories,protein,grams,diary_day)
            SELECT id,datetime,name,calories,protein,grams,diary_day FROM jsonb_to_recordset($1)
            AS r(id uuid, datetime timestamptz, name text, calories float8, protein float8, grams float8, diary_day date)
            ON CONFLICT (id) DO UPDATE SET datetime=excluded.datetime, diary_day=excluded.diary_day,
            name=excluded.name, calories=excluded.calories, protein=excluded.protein, grams=excluded.grams")
            .bind(DbJson(&change.rows)).execute(&mut *tx).await.map_err(db_error)?;
    }
    let next = Journal {
        revision: id,
        memory: change.memory,
        undo: (!undoing).then_some(inverse),
    };
    sqlx::query("UPDATE carry_voice SET data=$1 WHERE singleton")
        .bind(DbJson(next))
        .execute(&mut *tx)
        .await
        .map_err(db_error)?;
    tx.commit().await.map_err(db_error)?;
    Ok(StatusCode::NO_CONTENT)
}

pub async fn save(
    db: PgPool,
    rows: Vec<Log>,
    recipe: Option<Recipe>,
    links: Vec<Link>,
    photos: Vec<Uuid>,
    review: Option<(Reviews, Uuid)>,
) -> Result<StatusCode, Error> {
    if rows.is_empty() && recipe.is_none() {
        return Err(INVALID);
    }
    validate(&rows)?;
    let (mut tx, journal) = lock(&db).await?;
    let mut memory = journal.memory.clone();
    let mut revision = Uuid::new_v4();
    let ids: Vec<_> = rows.iter().map(|r| r.id).collect();
    crate::photo::attach(&mut tx, &photos, &ids).await?;
    if let Some((reviews, id)) = review {
        if journal.revision == id && !id.is_nil() {
            return Ok(StatusCode::NO_CONTENT);
        }
        let ticket = reviews.lookup(id, journal.revision)?;
        revision = id;
        // Never reapply the staged rows over the user's edits. Keep recipe
        // associations for untouched copies and portions, including after a reply.
        for row in &rows {
            if let Some(batch) = ticket.change.memory.links.get(&row.id)
                && ticket.change.rows.iter().any(|r| {
                    r.id == row.id
                        && r.grams == row.grams
                        && r.name == row.name
                        && r.calories == row.calories
                        && r.protein == row.protein
                })
            {
                memory.links.insert(row.id, *batch);
            }
        }
    }
    if let Some(batch) = &recipe {
        memory.shared.entry(batch.id).or_insert(0.);
    }
    if !rows.is_empty() {
        memory.last = rows.iter().map(|r| r.id).collect();
        // A manual conversion to a counted serving no longer has a batch weight.
        for row in &rows {
            if row.grams.is_none_or(|g| g <= 0.) {
                memory.links.remove(&row.id);
            }
        }
    }
    if !links.is_empty() {
        let ids: Vec<_> = links.iter().map(|l| l.batch_id).collect();
        let batches: Vec<Uuid> =
            sqlx::query_scalar("SELECT id FROM carry_recipes WHERE id=ANY($1)")
                .bind(&ids)
                .fetch_all(&mut *tx)
                .await
                .map_err(db_error)?;
        for link in links {
            if !rows
                .iter()
                .any(|r| r.id == link.id && r.grams.is_some_and(|g| g > 0.))
                || !(batches.contains(&link.batch_id)
                    || recipe.as_ref().is_some_and(|r| r.id == link.batch_id))
            {
                return Err(INVALID);
            }
            memory.links.insert(link.id, link.batch_id);
        }
    }
    write(
        tx,
        journal,
        Change {
            rows,
            recipe,
            memory,
            ..Default::default()
        },
        revision,
        false,
        true,
    )
    .await
}

pub async fn remove(db: PgPool, id: Uuid) -> Result<StatusCode, Error> {
    let (tx, journal) = lock(&db).await?;
    let mut memory = journal.memory.clone();
    memory.links.remove(&id);
    memory.last.retain(|i| *i != id);
    write(
        tx,
        journal,
        Change {
            remove: vec![id],
            memory,
            ..Default::default()
        },
        Uuid::new_v4(),
        false,
        true,
    )
    .await
}

pub async fn edit(db: PgPool, before: Recipe, after: Recipe) -> Result<StatusCode, Error> {
    let (mut tx, journal) = lock(&db).await?;
    let matches: bool = sqlx::query_scalar(
        "SELECT EXISTS(SELECT 1 FROM carry_recipes WHERE id=$1 AND (batch=$2 OR batch=$3))",
    )
    .bind(before.id)
    .bind(DbJson(before))
    .bind(DbJson(&after))
    .fetch_one(&mut *tx)
    .await
    .map_err(db_error)?;
    if !matches {
        return Err(STALE);
    }
    let memory = journal.memory.clone();
    write(
        tx,
        journal,
        Change {
            recipe: Some(after),
            memory,
            ..Default::default()
        },
        Uuid::new_v4(),
        false,
        false,
    )
    .await
}

// Opaque, short-lived tickets keep draft contents off disk. The demo router has its own queue.
#[derive(Clone, Default)]
pub struct Reviews(Arc<Mutex<VecDeque<Ticket>>>);
#[derive(Clone)]
struct Ticket {
    id: Uuid,
    revision: Uuid,
    change: Change,
    undo: bool,
    created: Instant,
}
impl Reviews {
    fn lookup(&self, id: Uuid, revision: Uuid) -> Result<Ticket, Error> {
        self.0
            .lock()
            .unwrap()
            .iter()
            .find(|t| {
                t.id == id
                    && t.revision == revision
                    && t.created.elapsed() < Duration::from_secs(900)
            })
            .cloned()
            .ok_or(STALE)
    }
    pub fn stage(&self, revision: Uuid, change: Change, undo: bool) -> Result<Uuid, Error> {
        validate(&change.rows)?;
        if change.remove.len() + change.rows.len() > 64 {
            return Err(INVALID);
        }
        let id = Uuid::new_v4();
        let mut tickets = self.0.lock().unwrap();
        if tickets.len() >= 32 {
            tickets.pop_front();
        }
        tickets.push_back(Ticket {
            id,
            revision,
            change,
            undo,
            created: Instant::now(),
        });
        Ok(id)
    }
}
#[derive(Deserialize)]
pub struct Apply {
    id: Uuid,
}
pub async fn apply(
    State(db): State<PgPool>,
    Extension(reviews): Extension<Reviews>,
    Json(input): Json<Apply>,
) -> Result<StatusCode, Error> {
    let (tx, journal) = lock(&db).await?;
    if journal.revision == input.id && !input.id.is_nil() {
        return Ok(StatusCode::NO_CONTENT);
    }
    let ticket = reviews.lookup(input.id, journal.revision)?;
    write(tx, journal, ticket.change, input.id, ticket.undo, false).await
}
