//! History-aware interpretation runs only after Finish, and never writes a meal.
mod resolve;
pub mod store;
#[cfg(test)]
mod tests;

use crate::{
    Error,
    ai::{self, Client, TERRA},
    db_error,
    recipes::{self, Recipe},
};
use axum::http::StatusCode;
use backend::models::Log;
use chrono::{DateTime, Duration, FixedOffset, NaiveDate, Offset, TimeZone, Utc};
use chrono_tz::Tz;
use serde::{Deserialize, Serialize};
use serde_json::json;
use sqlx::{PgPool, types::Json as DbJson};
use std::collections::{BTreeMap, BTreeSet};
use store::{Change, Journal, Memory, Reviews};
use uuid::Uuid;

const INVALID: Error = (
    StatusCode::UNPROCESSABLE_ENTITY,
    "I couldn't safely apply that. Check the date, food and amount.",
);
#[derive(Deserialize)]
pub struct CalendarInput {
    pub today: Option<NaiveDate>,
    pub day: Option<NaiveDate>,
    timezone: Option<String>,
}
struct Calendar {
    today: NaiveDate,
    selected: NaiveDate,
    zone: Option<Tz>,
    fallback: FixedOffset,
}
impl Calendar {
    fn new(input: CalendarInput) -> Result<Self, Error> {
        let today = input.today.ok_or(INVALID)?;
        let zone = input.timezone.as_deref().unwrap_or("UTC");
        let tz = zone.parse::<Tz>().ok();
        let fallback = if tz.is_some() {
            Utc.fix()
        } else {
            zone.parse().map_err(|_| INVALID)?
        };
        Ok(Self {
            today,
            selected: input.day.unwrap_or(today),
            zone: tz,
            fallback,
        })
    }
    fn local(&self, at: DateTime<Utc>) -> DateTime<FixedOffset> {
        if let Some(tz) = self.zone {
            at.with_timezone(&tz).fixed_offset()
        } else {
            at.with_timezone(&self.fallback)
        }
    }
    fn day(&self, r: &Log) -> NaiveDate {
        r.diary_day
            .unwrap_or_else(|| (self.local(r.datetime).naive_local() - Duration::hours(4)).date())
    }
    fn date(
        &self,
        day: NaiveDate,
        original: Option<DateTime<Utc>>,
    ) -> Result<DateTime<Utc>, Error> {
        let now = Utc::now();
        if original.is_none() && day == self.today {
            return Ok(now);
        }
        let time = original
            .map(|at| self.local(at).time())
            .unwrap_or(chrono::NaiveTime::from_hms_opt(12, 0, 0).unwrap());
        let mut local = day.and_time(time);
        if time < chrono::NaiveTime::from_hms_opt(4, 0, 0).unwrap() {
            local = local.checked_add_signed(Duration::days(1)).ok_or(INVALID)?;
        }
        if let Some(tz) = self.zone {
            tz.from_local_datetime(&local)
                .earliest()
                .map(|t| t.to_utc())
                .ok_or(INVALID)
        } else {
            self.fallback
                .from_local_datetime(&local)
                .single()
                .map(|t| t.to_utc())
                .ok_or(INVALID)
        }
    }
}

#[derive(Default, Serialize)]
pub struct Review {
    #[serde(skip_serializing_if = "Option::is_none")]
    additions: Option<Vec<Log>>,
    lines: Vec<String>,
    answer: Option<String>,
    question: Option<String>,
    destructive: bool,
    id: Option<Uuid>,
}
impl Review {
    pub fn ask(question: impl Into<String>) -> Self {
        Self {
            question: Some(question.into()),
            ..Default::default()
        }
    }
}

struct Diary {
    calendar: Calendar,
    rows: Vec<Log>,
    book: Vec<Recipe>,
    journal: Journal,
}
impl Diary {
    async fn snapshot(db: &PgPool, calendar: Calendar) -> Result<Self, Error> {
        let (mut tx, journal) = store::lock(db).await?;
        let rows = sqlx::query_as(
            "SELECT id,datetime,diary_day,name,calories,protein,grams FROM logs ORDER BY datetime DESC,id",
        ).fetch_all(&mut *tx).await.map_err(db_error)?;
        let batches: Vec<(DbJson<Recipe>, DateTime<Utc>)> =
            sqlx::query_as("SELECT batch,saved_at FROM carry_recipes ORDER BY saved_at DESC,id")
                .fetch_all(&mut *tx)
                .await
                .map_err(db_error)?;
        tx.commit().await.map_err(db_error)?;
        let book = batches
            .into_iter()
            .map(|(DbJson(mut b), t)| {
                b.saved_at = Some(t.date_naive().to_string());
                b
            })
            .collect();
        Ok(Self {
            calendar,
            rows,
            book,
            journal,
        })
    }
    // Keep the prompt small even when the diary spans years. IDs only address these displayed rows.
    fn candidates(&self, dates: &[NaiveDate], search: Option<&str>) -> Vec<&Log> {
        let c = &self.calendar;
        let needle = search.unwrap_or("").trim().to_lowercase();
        let mut matches = 0;
        let mut ranked: Vec<_> = self
            .rows
            .iter()
            .filter_map(|r| {
                let day = c.day(r);
                let rank = if self.journal.memory.last.contains(&r.id) {
                    0
                } else if dates.contains(&day) || day == c.selected || day == c.today {
                    1
                } else if Some(day) == c.today.pred_opt() {
                    2
                } else if matches < 12
                    && needle.len() >= 3
                    && r.name.to_lowercase().contains(&needle)
                {
                    matches += 1;
                    3
                } else {
                    return None;
                };
                Some((rank, r))
            })
            .collect();
        ranked.sort_by_key(|(rank, _)| *rank);
        ranked.truncate(96);
        let mut result: Vec<_> = ranked.into_iter().map(|(_, r)| r).collect();
        result.sort_by_key(|r| r.datetime);
        result
    }
    fn context(&self, logs: &[&Log], text: &str) -> serde_json::Value {
        let c = &self.calendar;
        let m = &self.journal.memory;
        let mut last = vec![];
        let rows: Vec<_> = logs
            .iter()
            .enumerate()
            .map(|(i, r)| {
                if m.last.contains(&r.id) {
                    last.push(i + 1);
                }
                let batch = m
                    .links
                    .get(&r.id)
                    .and_then(|id| self.book.iter().position(|b| b.id == *id))
                    .map(|i| i + 1);
                json!([
                    i + 1,
                    c.day(r),
                    c.local(r.datetime).format("%H:%M:%S").to_string(),
                    r.name,
                    r.grams,
                    r.calories,
                    r.protein,
                    batch
                ])
            })
            .collect();
        let usuals: BTreeMap<_, _> = m
            .usuals
            .iter()
            .map(|(name, items)| (name, items.iter().map(|r| &r.name).collect::<Vec<_>>()))
            .collect();
        let batches: Vec<_> = self
            .book
            .iter()
            .enumerate()
            .map(|(i, b)| {
                json!([
                    i + 1,
                    b.name,
                    b.variant,
                    b.saved_at,
                    b.weight(),
                    remaining(b, m, self.rows.iter())
                ])
            })
            .collect();
        json!({"today":c.today,"selected_day":c.selected,"logs":rows,"last_saved":last,"usuals":usuals,"batches":batches,"transcript":text})
    }
}

fn remaining<'a>(batch: &Recipe, m: &Memory, rows: impl Iterator<Item = &'a Log>) -> Option<f64> {
    let mut grams = batch.weight() - m.shared.get(&batch.id)?;
    for r in rows.filter(|r| m.links.get(&r.id) == Some(&batch.id)) {
        grams -= r.grams?;
    }
    Some(grams)
}

pub async fn plan(
    db: &PgPool,
    client: &Client,
    reviews: &Reviews,
    input: CalendarInput,
    text: &str,
    dates: &[NaiveDate],
    search: Option<&str>,
) -> Result<Review, Error> {
    let diary = Diary::snapshot(db, Calendar::new(input)?).await?;
    let logs = diary.candidates(dates, search);
    let steps: Vec<resolve::Step> = client
        .ask(
            TERRA,
            "low",
            include_str!("plan.txt"),
            &diary.context(&logs, text).to_string(),
        )
        .await?;
    resolve::resolve(&diary, &logs, steps, client, reviews, text).await
}
