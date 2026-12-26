//! Photos taken while dictating. The bytes stay in the private diary database, and never in logs.
use crate::{Error, ai::Client, db_error};
use axum::{
    Extension, Json,
    body::Bytes,
    extract::{Path, State},
    http::{StatusCode, header},
    response::IntoResponse,
};
use base64::{Engine, prelude::BASE64_STANDARD};
use serde::Serialize;
use sqlx::{FromRow, PgPool, Postgres, Transaction};
use std::time::{Duration, Instant};
use uuid::Uuid;

pub const LIMIT: usize = 3 * 1024 * 1024;
pub const MOST: usize = 8;
pub const TABLE: &str = "CREATE TABLE IF NOT EXISTS public.carry_photos (
    id uuid PRIMARY KEY, saved_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    logs uuid[] NOT NULL DEFAULT '{}', jpeg bytea NOT NULL
  ); ALTER TABLE public.carry_photos ENABLE ROW LEVEL SECURITY;";

const MISSING: Error = (
    StatusCode::CONFLICT,
    "A photo didn't arrive. Check again to resend it.",
);

#[derive(Serialize)]
pub struct Look {
    // Opaque to the phone, which sends it back with the live transcript.
    notes: String,
}

fn jpeg(bytes: &[u8]) -> bool {
    bytes.len() <= LIMIT && bytes.starts_with(&[0xff, 0xd8, 0xff])
}

/// Keep the photo and describe it for the live draft. Safe to retry with the same ID.
pub async fn take(
    State(db): State<PgPool>,
    Extension(client): Extension<Client>,
    Path(id): Path<Uuid>,
    bytes: Bytes,
) -> Result<Json<Look>, Error> {
    if !jpeg(&bytes) {
        return Err((StatusCode::UNSUPPORTED_MEDIA_TYPE, "Expected a JPEG photo."));
    }
    let store = async {
        sqlx::query("INSERT INTO carry_photos (id,jpeg) VALUES ($1,$2) ON CONFLICT DO NOTHING")
            .bind(id)
            .bind(bytes.as_ref())
            .execute(&db)
            .await
            .map_err(db_error)
    };
    // A failed look only costs the live preview. Finish reads the photo itself.
    let image = [url(&bytes)];
    let (stored, notes) = tokio::join!(store, client.look(&image));
    stored?;
    Ok(Json(Look {
        notes: notes.unwrap_or_default(),
    }))
}

/// Cancelled dictations and deleted meals leave photos that nothing points to.
pub async fn sweep(db: &PgPool) {
    let result = sqlx::query(
        "DELETE FROM carry_photos p WHERE saved_at < now() - interval '1 day'
         AND NOT EXISTS (SELECT 1 FROM logs WHERE id = ANY(p.logs))",
    )
    .execute(db)
    .await;
    if let Err(e) = result {
        db_error(e);
    }
}

fn url(bytes: &[u8]) -> String {
    format!("data:image/jpeg;base64,{}", BASE64_STANDARD.encode(bytes))
}

/// Data URLs in the order the phone numbered them.
pub async fn load(db: &PgPool, ids: &[Uuid]) -> Result<Vec<String>, Error> {
    if ids.is_empty() {
        return Ok(vec![]);
    }
    if ids.len() > MOST {
        return Err((StatusCode::BAD_REQUEST, "Use fewer photos for one meal."));
    }
    // The last photo may still be on its way when Finish is tapped.
    let deadline = Instant::now() + Duration::from_secs(6);
    let rows: Vec<(Uuid, Vec<u8>)> = loop {
        let arrived: i64 = sqlx::query_scalar("SELECT count(*) FROM carry_photos WHERE id=ANY($1)")
            .bind(ids)
            .fetch_one(db)
            .await
            .map_err(db_error)?;
        if arrived as usize == ids.len() {
            break sqlx::query_as("SELECT id,jpeg FROM carry_photos WHERE id=ANY($1)")
                .bind(ids)
                .fetch_all(db)
                .await
                .map_err(db_error)?;
        }
        if Instant::now() > deadline {
            return Err(MISSING);
        }
        tokio::time::sleep(Duration::from_millis(200)).await;
    };
    ids.iter()
        .map(|id| {
            rows.iter()
                .find(|r| r.0 == *id)
                .map(|r| url(&r.1))
                .ok_or(MISSING)
        })
        .collect()
}

pub async fn attach(
    tx: &mut Transaction<'_, Postgres>,
    photos: &[Uuid],
    logs: &[Uuid],
) -> Result<(), Error> {
    if photos.is_empty() || logs.is_empty() {
        return Ok(());
    }
    sqlx::query("UPDATE carry_photos SET logs=$2 WHERE id=ANY($1)")
        .bind(photos)
        .bind(logs)
        .execute(&mut **tx)
        .await
        .map_err(db_error)?;
    Ok(())
}

#[derive(Serialize, FromRow)]
pub struct Print {
    id: Uuid,
    logs: Vec<Uuid>,
}

pub async fn list(State(db): State<PgPool>) -> Result<Json<Vec<Print>>, Error> {
    sqlx::query_as("SELECT id,logs FROM carry_photos WHERE logs<>'{}' ORDER BY saved_at,id")
        .fetch_all(&db)
        .await
        .map(Json)
        .map_err(db_error)
}

pub async fn show(
    State(db): State<PgPool>,
    Path(id): Path<Uuid>,
) -> Result<impl IntoResponse, Error> {
    let jpeg: Option<Vec<u8>> = sqlx::query_scalar("SELECT jpeg FROM carry_photos WHERE id=$1")
        .bind(id)
        .fetch_optional(&db)
        .await
        .map_err(db_error)?;
    let jpeg = jpeg.ok_or((StatusCode::NOT_FOUND, "That photo is gone."))?;
    Ok(([(header::CONTENT_TYPE, "image/jpeg")], jpeg))
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn only_jpegs_within_the_limit() {
        assert!(jpeg(&[0xff, 0xd8, 0xff, 0xe0]));
        assert!(!jpeg(b"\x89PNG") && !jpeg(b""));
        let mut big = vec![0; LIMIT + 1];
        big[..3].copy_from_slice(&[0xff, 0xd8, 0xff]);
        assert!(!jpeg(&big));
        assert_eq!(url(&[0xff, 0xd8, 0xff]), "data:image/jpeg;base64,/9j/");
    }
}
