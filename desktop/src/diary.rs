use anyhow::{Result, ensure};
use chrono::{DateTime, Days, Duration, Local, NaiveDate, TimeZone, Timelike, Utc};
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;
use uuid::Uuid;

pub type Day = NaiveDate;

// Compare wall time rather than subtracting four hours across a DST change.
pub fn diary_day<T: TimeZone>(time: DateTime<T>) -> Day {
    time.date_naive() - Days::new(u64::from(time.hour() < 4))
}

pub fn today() -> Day {
    diary_day(Local::now())
}

pub fn number(n: f64) -> String {
    format!("{n:.1}").trim_end_matches(".0").to_owned()
}

#[derive(Clone, Deserialize, Serialize, Debug)]
pub struct Entry {
    pub id: Uuid,
    pub datetime: DateTime<Utc>,
    pub diary_day: Option<Day>,
    // /commit expects recipe associations in links, not inside rows.
    #[serde(skip_serializing)]
    pub batch_id: Option<Uuid>,
    pub name: String,
    pub calories: f64,
    pub protein: f64,
    pub grams: Option<f64>,
}

impl Entry {
    pub fn day(&self) -> Day {
        self.diary_day
            .unwrap_or_else(|| diary_day(self.datetime.with_timezone(&Local)))
    }

    pub fn new(day: Day, existing: &[Entry]) -> Self {
        let noon = day
            .and_hms_opt(12, 0, 0)
            .unwrap()
            .and_local_timezone(Local)
            .earliest()
            .unwrap()
            .to_utc();
        let mut datetime = if day == today() { Utc::now() } else { noon };
        if let Some(last) = existing
            .iter()
            .filter(|e| e.day() == day)
            .map(|e| e.datetime)
            .max()
        {
            datetime = datetime.max(last + Duration::milliseconds(10));
            if diary_day(datetime.with_timezone(&Local)) != day {
                datetime = noon;
            }
        }
        Self {
            id: Uuid::new_v4(),
            datetime,
            diary_day: Some(day),
            batch_id: None,
            name: String::new(),
            calories: 0.,
            protein: 0.,
            grams: None,
        }
    }
}

#[derive(Default, Clone, Copy, Debug, Serialize)]
pub struct Total {
    pub calories: f64,
    pub protein: f64,
}

impl Total {
    pub fn add(&mut self, entry: &Entry) {
        self.calories += entry.calories;
        self.protein += entry.protein;
    }
}

/// The API streams entries in timestamp order. Index them once during sync so
/// painting a note and editing a row only touch the selected day.
#[derive(Default)]
pub struct Diary {
    rows: BTreeMap<Day, Vec<Entry>>,
    pub totals: BTreeMap<Day, Total>,
}

impl Diary {
    pub fn push(&mut self, entry: Entry) {
        let day = entry.day();
        self.totals.entry(day).or_default().add(&entry);
        self.rows.entry(day).or_default().push(entry);
    }

    pub fn on(&self, day: Day) -> &[Entry] {
        self.rows.get(&day).map_or(&[], Vec::as_slice)
    }

    pub fn apply(&mut self, day: Day, additions: Vec<Entry>, delete: Option<Uuid>) {
        if additions.is_empty() && delete.is_none() {
            return;
        }
        let rows = self.rows.entry(day).or_default();
        rows.retain(|e| Some(e.id) != delete && !additions.iter().any(|n| n.id == e.id));
        rows.extend(additions);
        if rows.is_empty() {
            self.rows.remove(&day);
            self.totals.remove(&day);
        } else {
            rows.sort_by_key(|e| e.datetime);
            let mut total = Total::default();
            for row in rows {
                total.add(row);
            }
            self.totals.insert(day, total);
        }
    }
}

// Only the Past chart fills incomplete days. Never use estimates for the notebook or bar.
pub fn chart(days: &BTreeMap<Day, Total>, end: Day, period: u64) -> Vec<(Total, bool)> {
    // No estimate can need more than seven complete days before the chart.
    let mut complete: Vec<_> = days
        .range(..end)
        .rev()
        .filter(|(_, t)| t.calories >= 1000.)
        .take(period as usize + 7)
        .collect();
    let Some((&first, _)) = days.first_key_value() else {
        return vec![];
    };
    if complete.is_empty() {
        return vec![];
    }
    (1..=period)
        .rev()
        .map(|i| end - Days::new(i))
        .filter(|day| *day >= first)
        .map(|day| {
            if let Some(actual) = days.get(&day).filter(|t| t.calories >= 1000.) {
                return (*actual, false);
            }
            complete.sort_unstable_by_key(|(d, _)| ((**d - day).num_days().abs(), **d));
            let near = &complete[..complete.len().min(7)];
            let count = near.len() as f64;
            (
                Total {
                    calories: near.iter().map(|(_, t)| t.calories).sum::<f64>() * 1.2 / count,
                    protein: near.iter().map(|(_, t)| t.protein).sum::<f64>() / count,
                },
                true,
            )
        })
        .collect()
}

#[derive(Clone, Deserialize, Serialize, Debug)]
pub struct Ingredient {
    pub name: String,
    pub grams: f64,
    pub basis_g: f64,
    pub calories: f64,
    pub protein_g: f64,
    pub source: Option<String>,
    pub state: Option<String>,
}

#[derive(Clone, Deserialize, Serialize, Debug)]
pub struct Recipe {
    pub id: Uuid,
    pub name: String,
    pub variant: String,
    pub weight_g: Option<f64>,
    pub ingredients: Vec<Ingredient>,
    pub saved_at: Option<String>,
}

impl Recipe {
    pub fn label(&self) -> String {
        match self.variant.as_str() {
            "" | "From cal" => self.name.clone(),
            _ => format!("{} ({})", self.name, self.variant),
        }
    }

    pub fn weight(&self) -> f64 {
        self.weight_g
            .unwrap_or_else(|| self.ingredients.iter().map(|i| i.grams).sum())
    }

    pub fn nutrition(&self) -> Total {
        let mut t = Total::default();
        for i in &self.ingredients {
            t.calories += i.grams * i.calories / i.basis_g;
            t.protein += i.grams * i.protein_g / i.basis_g;
        }
        t
    }

    pub fn portion(&self, mut row: Entry, grams: f64) -> Result<Entry> {
        ensure!(
            (0.001..=100000.).contains(&grams) && self.weight() > 0.,
            "Check the portion weight."
        );
        let t = self.nutrition();
        row.name = format!("{} · {} g", self.label(), number(grams));
        row.batch_id = Some(self.id);
        row.grams = Some(grams);
        row.calories = (t.calories * grams / self.weight()).round();
        row.protein = (t.protein * grams / self.weight() * 10.).round() / 10.;
        Ok(row)
    }

    pub fn parse_weight(&self, text: &str) -> Result<f64> {
        let parse = |s: &str| s.trim().parse::<f64>().unwrap_or(f64::NAN);
        let grams = if let Some((n, d)) = text.split_once('/') {
            let fraction = parse(n) / parse(d);
            ensure!(
                parse(n) > 0. && fraction > 0. && fraction <= 1.,
                "Use a fraction like 1/4."
            );
            fraction * self.weight()
        } else {
            parse(text.trim_end_matches('g'))
        };
        ensure!(
            (0.001..=100000.).contains(&grams),
            "Enter grams or a fraction like 1/4."
        );
        Ok(grams)
    }
}

pub enum Review {
    Meal(Commit),
    Voice(VoiceReview),
}

#[derive(Deserialize)]
pub struct VoiceReview {
    pub lines: Vec<String>,
    pub answer: Option<String>,
    pub question: Option<String>,
    pub destructive: bool,
    pub id: Option<Uuid>,
}

impl VoiceReview {
    pub fn follow_up(&self, original: &str, reply: &str) -> String {
        match &self.question {
            Some(question) => format!("{original}\nCarry asked: {question}\nMy answer: {reply}"),
            None => format!("{original}\nFollow-up: {reply}"),
        }
    }
}

#[derive(Deserialize)]
pub struct Meal {
    batch: Option<Recipe>,
    portions: Vec<Portion>,
    foods: Vec<Food>,
}

#[derive(Deserialize)]
struct Portion {
    batch: Recipe,
    grams: Option<f64>,
    fraction: Option<f64>,
}
#[derive(Deserialize)]
struct Food {
    name: String,
    calories: Option<f64>,
    protein: Option<f64>,
    grams: Option<f64>,
}

#[derive(Clone, Default, Serialize, Debug)]
pub struct Commit {
    pub rows: Vec<Entry>,
    pub batch: Option<Recipe>,
}

impl Meal {
    pub fn review(self, first: Entry) -> Result<Commit> {
        let mut rows = Vec::new();
        let next = |i| Entry {
            id: Uuid::new_v4(),
            datetime: first.datetime + Duration::milliseconds(i as i64 * 10),
            ..first.clone()
        };
        for p in self.portions {
            let grams = p
                .grams
                .unwrap_or_else(|| p.batch.weight() * p.fraction.unwrap_or_default());
            rows.push(p.batch.portion(next(rows.len()), grams)?);
        }
        for f in self.foods {
            let (Some(calories), Some(protein)) = (f.calories, f.protein) else {
                anyhow::bail!("Couldn't estimate that meal. Try giving amounts.");
            };
            rows.push(Entry {
                name: f.name,
                calories,
                protein,
                grams: f.grams,
                ..next(rows.len())
            });
        }
        ensure!(
            self.batch.is_some() || !rows.is_empty(),
            "No food or recipe found."
        );
        Ok(Commit {
            rows,
            batch: self.batch,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn rollover_and_explicit_stamp() {
        for (time, expected) in [
            ("2026-03-08T03:59:59-04:00", "2026-03-07"),
            ("2026-11-01T04:00:00-05:00", "2026-11-01"),
        ] {
            assert_eq!(
                diary_day(DateTime::parse_from_rfc3339(time).unwrap()).to_string(),
                expected
            );
        }
        let mut row = Entry::new(today(), &[]);
        row.diary_day = Some(today() - Days::new(5));
        assert_eq!(row.day(), today() - Days::new(5));
    }

    #[test]
    fn edits_replace_only_the_selected_day() {
        let day = today();
        let past = day - Days::new(1);
        let mut diary = Diary::default();
        let mut row = Entry::new(day, &[]);
        row.calories = 50.;
        diary.push(row.clone());
        diary.push(Entry::new(past, &[]));
        row.calories = 100.;
        let id = row.id;
        diary.apply(day, vec![row], None);
        assert_eq!(diary.on(day).len(), 1);
        assert_eq!(diary.totals[&day].calories, 100.);
        diary.apply(day, vec![], Some(id));
        assert!(diary.on(day).is_empty());
        assert!(!diary.totals.contains_key(&day));
        assert_eq!(diary.on(past).len(), 1);
    }

    #[test]
    fn chart_uses_only_complete_past_days() {
        let end = today();
        let mut days = BTreeMap::new();
        for (offset, calories) in [(0, 3000.), (1, 100.), (3, 1500.)] {
            days.insert(
                end - Days::new(offset),
                Total {
                    calories,
                    protein: 90.,
                },
            );
        }
        let bars = chart(&days, end, 7);
        assert_eq!(bars.len(), 3);
        assert!(!bars[0].1 && bars[1].1 && bars[2].1);
        assert_eq!(bars[2].0.calories, 1800.);
        assert_eq!(bars[2].0.protein, 90.);
    }

    #[test]
    fn recipe_only_and_mixed_meal_use_finished_weight() {
        let batch = json!({"id":Uuid::new_v4(),"name":"Soup","variant":"","weight_g":800,
            "ingredients":[{"name":"beans","grams":500,"basis_g":50,"calories":90,"protein_g":5.25}]});
        let review = |portions, foods| {
            serde_json::from_value::<Meal>(json!({"batch":batch,"portions":portions,"foods":foods}))
                .unwrap()
                .review(Entry::new(today(), &[]))
        };
        let saved = review(json!([]), json!([])).unwrap();
        assert!(saved.rows.is_empty());
        let recipe = saved.batch.unwrap();
        assert_eq!(recipe.parse_weight("1/4").unwrap(), 200.);
        for bad in ["1/0", "-1", "NaN", "2/1"] {
            assert!(recipe.parse_weight(bad).is_err());
        }
        let meals = review(
            json!([{"batch":batch,"fraction":0.25}]),
            json!([{"name":"Bread","calories":120,"protein":3}]),
        )
        .unwrap();
        assert_eq!(meals.rows[0].calories, 225.);
        assert_eq!(meals.rows[0].protein, 13.1);
        assert!(meals.rows[1].datetime > meals.rows[0].datetime);
        assert!(review(json!([]), json!([{"name":"Bread"}])).is_err());
    }
}
