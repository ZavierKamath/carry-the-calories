use super::*;

#[derive(Deserialize)]
#[serde(tag = "kind", rename_all = "lowercase", deny_unknown_fields)]
pub(super) enum Step {
    Clarify {
        question: String,
    },
    Undo,
    Query {
        day: Option<NaiveDate>,
    },
    Copy {
        id: usize,
        factor: Option<f64>,
        day: Option<NaiveDate>,
        #[serde(default)]
        project: bool,
    },
    Edit {
        id: usize,
        grams: Option<f64>,
        factor: Option<f64>,
        name: Option<String>,
        calories: Option<f64>,
        protein: Option<f64>,
    },
    Move {
        id: usize,
        day: NaiveDate,
    },
    Delete {
        id: usize,
    },
    Split {
        id: usize,
        day: NaiveDate,
        fraction: f64,
    },
    Food {
        name: String,
        amount: Option<f64>,
        unit: Option<String>,
        calories: Option<f64>,
        protein: Option<f64>,
        calories_each: Option<f64>,
        protein_each: Option<f64>,
        day: Option<NaiveDate>,
        #[serde(default)]
        project: bool,
    },
    Portion {
        index: usize,
        grams: Option<f64>,
        fraction: Option<f64>,
        day: Option<NaiveDate>,
        #[serde(default)]
        project: bool,
    },
    Remaining {
        index: usize,
        factor: Option<f64>,
        day: Option<NaiveDate>,
    },
    Share {
        index: usize,
        grams: f64,
    },
    Balance {
        index: usize,
        grams: f64,
    },
    Batch {
        index: usize,
        grams: Option<f64>,
        #[serde(default)]
        ingredients: bool,
        #[serde(default)]
        recalculate: bool,
    },
    Remember {
        name: String,
        ids: Vec<usize>,
    },
    Forget {
        name: String,
    },
    Usual {
        name: String,
        factor: Option<f64>,
        day: Option<NaiveDate>,
        #[serde(default)]
        omit: Vec<usize>,
        #[serde(default)]
        project: bool,
    },
}

fn scaled(row: &Log, factor: f64, grams: Option<f64>) -> Result<Log, Error> {
    if !(0.0001..=1000.).contains(&factor) {
        return Err(INVALID);
    }
    let mut out = row.clone();
    out.calories = (row.calories * factor).round();
    out.protein = (row.protein * factor * 10.).round() / 10.;
    out.grams = grams.or_else(|| row.grams.map(|g| g * factor));
    let base = row
        .name
        .split_once(" · ")
        .map_or(row.name.as_str(), |(s, _)| s);
    if let Some(g) = grams {
        out.name = ai::label((base.into(), Some(g), Some("g".into())));
    } else if factor != 1. {
        if let Some((_, amount)) = row.name.split_once(" · ") {
            let (qty, unit) = amount.split_once(' ').unwrap_or((amount, "each"));
            // "~90 g" from a photo scales like a spoken weight, and stays a guess.
            let guess = if unit == "g" { "~" } else { "" };
            let number = match qty {
                "½" => Some(0.5),
                "¼" => Some(0.25),
                "⅓" => Some(1. / 3.),
                _ => qty.strip_prefix(guess).unwrap_or(qty).parse::<f64>().ok(),
            };
            if let Some(q) = number {
                out.name = ai::label((base.into(), Some(q * factor), Some(unit.into())));
                if qty.starts_with('~') {
                    out.name = ai::guessed(out.name);
                }
                return Ok(out);
            }
        }
        out.name = format!("{factor} × {}", row.name);
    }
    Ok(out)
}
fn portion(batch: &Recipe, g: f64) -> Result<Log, Error> {
    if !(0.001..=100000.).contains(&g) {
        return Err(INVALID);
    }
    let (calories, protein) = batch.nutrition(g);
    let name = if batch.variant.is_empty() || batch.variant == "From cal" {
        batch.name.clone()
    } else {
        format!("{} ({})", batch.name, batch.variant)
    };
    Ok(Log {
        id: Uuid::new_v4(),
        name: ai::label((name, Some(g), Some("g".into()))),
        grams: Some(g),
        calories: calories.round(),
        protein: (protein * 10.).round() / 10.,
        datetime: Utc::now(),
        diary_day: None,
    })
}
fn one<T>(items: &[T], index: usize) -> Result<&T, Error> {
    items
        .get(index.checked_sub(1).ok_or(INVALID)?)
        .ok_or(INVALID)
}

struct Draft<'a> {
    diary: &'a Diary,
    change: Change,
    review: Review,
    added: Vec<Log>,
    projected: Vec<Log>,
    queries: BTreeSet<NaiveDate>,
}
impl<'a> Draft<'a> {
    fn new(diary: &'a Diary) -> Self {
        Self {
            diary,
            change: Change {
                memory: diary.journal.memory.clone(),
                ..Default::default()
            },
            review: Review::default(),
            added: vec![],
            projected: vec![],
            queries: BTreeSet::new(),
        }
    }
    fn batch(&self, index: usize) -> Result<&Recipe, Error> {
        let b = one(&self.diary.book, index)?;
        Ok(self
            .change
            .recipe
            .as_ref()
            .filter(|r| r.id == b.id)
            .unwrap_or(b))
    }
    fn rows(&self) -> impl Iterator<Item = &Log> {
        self.diary
            .rows
            .iter()
            .filter(|r| {
                !self.change.remove.contains(&r.id)
                    && !self.change.rows.iter().any(|v| v.id == r.id)
            })
            .chain(&self.change.rows)
    }
    fn add(
        &mut self,
        mut row: Log,
        day: Option<NaiveDate>,
        batch: Option<Uuid>,
        project: bool,
    ) -> Result<(), Error> {
        let day = day.unwrap_or(self.diary.calendar.selected);
        row.id = Uuid::new_v4();
        row.diary_day = Some(day);
        row.datetime = self.diary.calendar.date(day, None)?
            + Duration::milliseconds(self.added.len() as i64 * 10);
        if project {
            self.queries.insert(day);
            self.projected.push(row);
            return Ok(());
        }
        if let Some(batch) = batch {
            self.change.memory.links.insert(row.id, batch);
        }
        self.added.push(row.clone());
        self.change.rows.push(row);
        Ok(())
    }
    fn put(&mut self, row: Log) -> Result<(), Error> {
        if self.change.remove.contains(&row.id) || self.change.rows.iter().any(|r| r.id == row.id) {
            return Err(INVALID);
        }
        self.change.rows.push(row);
        Ok(())
    }
    fn describe(&self, r: &Log) -> String {
        let c = &self.diary.calendar;
        format!(
            "{} {} · {} · {:.0} kcal, {:.1} g protein",
            c.day(r),
            c.local(r.datetime).format("%H:%M"),
            r.name,
            r.calories,
            r.protein
        )
    }
    fn finish(mut self, reviews: &Reviews, undo: bool) -> Result<Review, Error> {
        let c = &self.diary.calendar;
        // Expose structured rows for the notebook only when saving them alone
        // represents the entire request. Never flatten a mixed or cross-day plan.
        if !undo
            && !self.added.is_empty()
            && self.added == self.change.rows
            && self.change.remove.is_empty()
            && self.change.recipe.is_none()
            && self.review.lines.is_empty()
            && self.queries.is_empty()
            && self.added.iter().all(|r| c.day(r) == c.selected)
        {
            self.review.additions = Some(std::mem::take(&mut self.added));
        }
        let mut days = BTreeSet::new();
        let mut last = vec![];
        for id in &self.change.remove {
            let old = self
                .diary
                .rows
                .iter()
                .find(|r| r.id == *id)
                .ok_or(store::STALE)?;
            days.insert(c.day(old));
            self.review
                .lines
                .push(format!("Remove {}", self.describe(old)));
        }
        for row in &self.change.rows {
            let line = if let Some(old) = self.diary.rows.iter().find(|r| r.id == row.id) {
                days.insert(c.day(old));
                format!("Change {}\nto {}", self.describe(old), self.describe(row))
            } else {
                format!("Add {}", self.describe(row))
            };
            self.review.lines.push(line);
            days.insert(c.day(row));
            last.push(row.id);
        }
        if let Some(b) = &self.change.recipe {
            self.review.lines.push(format!(
                "{} · {:.1} g finished\n{}",
                b.name,
                b.weight(),
                b.description()
            ));
        }
        if let Some(id) = self.change.drop_recipe {
            let b = self
                .diary
                .book
                .iter()
                .find(|b| b.id == id)
                .ok_or(store::STALE)?;
            self.review.lines.push(format!("Remove batch: {}", b.name));
        }
        let original = &self.diary.journal.memory;
        let m = &self.change.memory;
        if undo {
            for key in original
                .usuals
                .keys()
                .chain(m.usuals.keys())
                .collect::<BTreeSet<_>>()
            {
                if original.usuals.get(key) != m.usuals.get(key) {
                    self.review.lines.push(if m.usuals.contains_key(key) {
                        format!("Restore usual: {key}")
                    } else {
                        format!("Forget usual: {key}")
                    });
                }
            }
            for b in &self.diary.book {
                if original.shared.get(&b.id) != m.shared.get(&b.id)
                    && Some(b.id) != self.change.drop_recipe
                {
                    self.review
                        .lines
                        .push(format!("Restore previous balance: {}", b.name));
                }
            }
        }
        let changes = !self.change.rows.is_empty()
            || !self.change.remove.is_empty()
            || self.change.recipe.is_some()
            || self.change.drop_recipe.is_some()
            || m != original;
        days.extend(&self.queries);
        for day in days {
            let (mut kcal, mut protein) = (0., 0.);
            for r in self.rows().filter(|r| c.day(r) == day) {
                kcal += r.calories;
                protein += r.protein;
            }
            let prefix = if changes { "After saving" } else { "Logged" };
            self.review.lines.push(format!(
                "{prefix} · {day}: {kcal:.0} kcal, {protein:.1} g protein"
            ));
            let projected: Vec<_> = self.projected.iter().filter(|r| c.day(r) == day).collect();
            if !projected.is_empty() {
                let mut names = vec![];
                for r in projected {
                    kcal += r.calories;
                    protein += r.protein;
                    names.push(r.name.as_str());
                }
                self.review.lines.push(format!(
                    "With {} (not logged): {kcal:.0} kcal, {protein:.1} g protein",
                    names.join(", ")
                ));
            }
        }
        if changes {
            if !undo && !last.is_empty() {
                self.change.memory.last = last;
            }
            self.review.destructive |= undo
                || !self.change.remove.is_empty()
                || self.change.recipe.is_some()
                || (self.change.rows.len() > 1 && self.review.additions.is_none());
            self.review.id = Some(reviews.stage(self.diary.journal.revision, self.change, undo)?);
        } else {
            self.review.answer = Some(
                if self.review.lines.is_empty() {
                    "Nothing to change."
                } else {
                    "No changes to your diary."
                }
                .into(),
            );
        }
        Ok(self.review)
    }
}

pub(super) async fn resolve(
    diary: &Diary,
    logs: &[&Log],
    steps: Vec<Step>,
    client: &Client,
    reviews: &Reviews,
    text: &str,
) -> Result<Review, Error> {
    if steps.len() > 40 {
        return Err(INVALID);
    }
    let mut draft = Draft::new(diary);
    if matches!(steps.as_slice(), [Step::Undo]) {
        let Some(change) = diary.journal.undo.clone() else {
            return Ok(Review {
                answer: Some("No recent save to undo.".into()),
                ..Default::default()
            });
        };
        draft.change = change;
        draft.review.lines.push("Undo the last save".into());
        return draft.finish(reviews, true);
    }
    let mut foods = vec![];
    for step in &steps {
        match step {
            Step::Clarify { question } => return Ok(Review::ask(question)),
            Step::Food {
                name,
                amount,
                unit,
                calories,
                protein,
                calories_each,
                protein_each,
                ..
            } => foods.push((
                (name.clone(), *amount, unit.clone()),
                ai::LabelValues {
                    calories: *calories,
                    protein: *protein,
                    calories_each: *calories_each,
                    protein_each: *protein_each,
                },
            )),
            _ => {}
        }
    }
    let mut estimates = ai::labeled(client, foods).await?.into_iter();
    for step in steps {
        match step {
            Step::Clarify { .. } | Step::Undo => return Err(INVALID),
            Step::Query { day } => {
                draft.queries.insert(day.unwrap_or(diary.calendar.selected));
            }
            Step::Copy {
                id,
                factor,
                day,
                project,
            } => {
                let r = *one(logs, id)?;
                let copy = scaled(r, factor.unwrap_or(1.), None)?;
                let link = diary.journal.memory.links.get(&r.id).copied();
                draft.add(copy, day, link, project)?;
            }
            Step::Edit {
                id,
                grams,
                factor,
                name,
                calories,
                protein,
            } => {
                let r = *one(logs, id)?;
                let mut out = if let Some(g) = grams {
                    if factor.is_some() || g <= 0. {
                        return Err(INVALID);
                    }
                    if let Some(old) = r.grams.filter(|w| *w > 0.) {
                        scaled(r, g / old, Some(g))?
                    } else {
                        let food = r.name.split(" · ").next().unwrap_or(&r.name);
                        let e = ai::estimates(
                            client,
                            vec![(food.into(), Some(g), Some("g".into()))],
                            true,
                        )
                        .await?
                        .pop()
                        .ok_or(INVALID)?;
                        Log {
                            name: e.name,
                            grams: Some(g),
                            calories: e.calories.ok_or(INVALID)?,
                            protein: e.protein.ok_or(INVALID)?,
                            ..r.clone()
                        }
                    }
                } else {
                    scaled(r, factor.unwrap_or(1.), None)?
                };
                if let Some(n) = name {
                    out.name = n;
                }
                if let Some(k) = calories {
                    out.calories = k;
                }
                if let Some(p) = protein {
                    out.protein = p;
                }
                draft.put(out)?;
            }
            Step::Move { id, day } => {
                let mut out = (*one(logs, id)?).clone();
                out.datetime = diary.calendar.date(day, Some(out.datetime))?;
                out.diary_day = Some(day);
                draft.put(out)?;
            }
            Step::Delete { id } => {
                let r = *one(logs, id)?;
                if draft.change.rows.iter().any(|v| v.id == r.id)
                    || draft.change.remove.contains(&r.id)
                {
                    return Err(INVALID);
                }
                draft.change.remove.push(r.id);
                draft.change.memory.links.remove(&r.id);
                draft.change.memory.last.retain(|i| *i != r.id);
            }
            Step::Split { id, day, fraction } => {
                let r = *one(logs, id)?;
                let part = scaled(r, fraction, None)?;
                let mut rest = scaled(r, 1. - fraction, None)?;
                rest.calories = r.calories - part.calories;
                rest.protein = (r.protein - part.protein).max(0.);
                draft.put(rest)?;
                draft.add(
                    part,
                    Some(day),
                    diary.journal.memory.links.get(&r.id).copied(),
                    false,
                )?;
            }
            Step::Food { day, project, .. } => {
                let estimate = estimates.next().ok_or(INVALID)?;
                let row = Log {
                    id: Uuid::new_v4(),
                    datetime: Utc::now(),
                    diary_day: None,
                    name: estimate.name,
                    grams: estimate.grams,
                    calories: estimate.calories.ok_or(INVALID)?,
                    protein: estimate.protein.ok_or(INVALID)?,
                };
                draft.add(row, day, None, project)?;
            }
            Step::Portion {
                index,
                grams,
                fraction,
                day,
                project,
            } => {
                let b = draft.batch(index)?;
                let g = match (grams, fraction) {
                    (Some(g), None) => g,
                    (None, Some(f)) if f <= 1. => b.weight() * f,
                    _ => return Err(INVALID),
                };
                draft.add(portion(b, g)?, day, Some(b.id), project)?;
            }
            Step::Remaining { index, factor, day } => {
                let b = draft.batch(index)?;
                let factor = factor.unwrap_or(1.);
                if !(0.0001..=1.).contains(&factor) {
                    return Err(INVALID);
                }
                let Some(left) =
                    remaining(b, &draft.change.memory, draft.rows()).filter(|g| *g > 0.)
                else {
                    return Ok(Review::ask(format!(
                        "How many grams of {} were left before you ate?",
                        b.name
                    )));
                };
                draft.add(portion(b, left * factor)?, day, Some(b.id), false)?;
            }
            Step::Share { index, grams } | Step::Balance { index, grams } => {
                let b = draft.batch(index)?;
                let (id, name) = (b.id, b.name.clone());
                if !(0.0..=b.weight()).contains(&grams) {
                    return Err(INVALID);
                }
                let shared = if matches!(step, Step::Share { .. }) {
                    if remaining(b, &draft.change.memory, draft.rows()).is_none_or(|g| g < grams) {
                        return Ok(Review::ask("How many grams are left in the batch now?"));
                    }
                    draft.review.lines.push(format!(
                        "Shared or discarded: {grams} g of {name} (not logged)"
                    ));
                    draft.change.memory.shared[&id] + grams
                } else {
                    let eaten: f64 = draft
                        .rows()
                        .filter(|r| draft.change.memory.links.get(&r.id) == Some(&id))
                        .filter_map(|r| r.grams)
                        .sum();
                    let shared = b.weight() - eaten - grams;
                    if shared < -0.01 {
                        return Ok(Review::ask(
                            "That exceeds the batch weight after logged portions. Check the finished weight?",
                        ));
                    }
                    draft
                        .review
                        .lines
                        .push(format!("Set remaining {name} to {grams} g"));
                    shared.max(0.)
                };
                draft.change.memory.shared.insert(id, shared);
            }
            Step::Batch {
                index,
                grams,
                ingredients,
                recalculate,
            } => {
                if draft.change.recipe.is_some() {
                    return Err(INVALID);
                }
                let old = draft.batch(index)?;
                let mut batch = if ingredients {
                    let mut revised = recipes::make(client, text, Some(old)).await?;
                    revised.id = old.id;
                    revised.weight_g = old.weight_g;
                    revised
                } else {
                    old.clone()
                };
                if let Some(g) = grams {
                    batch.weight_g = Some(g);
                }
                batch.validate()?;
                if recalculate {
                    for r in &diary.rows {
                        if diary.journal.memory.links.get(&r.id) == Some(&batch.id) {
                            let revised = portion(&batch, r.grams.ok_or(INVALID)?)?;
                            draft.put(Log {
                                id: r.id,
                                datetime: r.datetime,
                                diary_day: r.diary_day,
                                ..revised
                            })?;
                        }
                    }
                }
                draft.change.recipe = Some(batch);
            }
            Step::Remember { name, ids } => {
                let name = name.trim().to_lowercase();
                if name.is_empty() || name.len() > 100 || ids.len() > 24 {
                    return Err(INVALID);
                }
                let items = if ids.is_empty() {
                    draft.added.clone()
                } else {
                    ids.into_iter()
                        .map(|i| one(logs, i).map(|r| (*r).clone()))
                        .collect::<Result<Vec<_>, _>>()?
                };
                if items.is_empty() || items.len() > 24 {
                    return Ok(Review::ask("Which foods should I remember?"));
                }
                draft.review.lines.push(format!(
                    "Remember {name}: {}",
                    items
                        .iter()
                        .map(|r| r.name.as_str())
                        .collect::<Vec<_>>()
                        .join(", ")
                ));
                draft.review.destructive |=
                    draft.change.memory.usuals.insert(name, items).is_some();
                if draft.change.memory.usuals.len() > 100 {
                    return Err(INVALID);
                }
            }
            Step::Forget { name } => {
                draft
                    .change
                    .memory
                    .usuals
                    .remove(&name.to_lowercase())
                    .ok_or(INVALID)?;
                draft.review.destructive = true;
                draft.review.lines.push(format!("Forget usual: {name}"));
            }
            Step::Usual {
                name,
                factor,
                day,
                omit,
                project,
            } => {
                let items = draft
                    .change
                    .memory
                    .usuals
                    .get(&name.to_lowercase())
                    .ok_or(INVALID)?
                    .clone();
                if omit.iter().any(|&i| i == 0 || i > items.len()) {
                    return Err(INVALID);
                }
                for (i, r) in items.iter().enumerate() {
                    if !omit.contains(&(i + 1)) {
                        draft.add(scaled(r, factor.unwrap_or(1.), None)?, day, None, project)?;
                    }
                }
            }
        }
    }
    if !draft.projected.is_empty()
        && (!draft.change.rows.is_empty()
            || !draft.change.remove.is_empty()
            || draft.change.recipe.is_some()
            || draft.change.memory != diary.journal.memory)
    {
        return Err(INVALID);
    }
    draft.finish(reviews, false)
}
