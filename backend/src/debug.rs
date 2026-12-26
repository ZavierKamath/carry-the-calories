//! Authenticated, opt-in diagnostics. Never log headers, secrets, or the whole diary on refresh.
use axum::{
    body::{Body, Bytes, to_bytes},
    extract::{Request, State},
    http::StatusCode,
    middleware::Next,
    response::{IntoResponse, Response},
};
use serde_json::{Value, json};
use sqlx::postgres::PgPoolOptions;
use std::{
    sync::{Arc, Mutex},
    time::{Duration, Instant},
};
use tokio::sync::{mpsc, oneshot};
use uuid::Uuid;

pub const AUDIO_LIMIT: usize = 1024 * 1024;
type Models = Arc<Mutex<Vec<Value>>>;
tokio::task_local! { static MODELS: Models; }

pub fn model(info: Value) {
    let _ = MODELS.try_with(|calls| calls.lock().unwrap().push(info));
}
pub fn child<F: std::future::Future>(f: F) -> impl std::future::Future<Output = F::Output> {
    MODELS.scope(MODELS.try_with(Clone::clone).unwrap_or_default(), f)
}

enum Write {
    Event(Uuid, String, Value, Option<Bytes>),
    Clear(oneshot::Sender<bool>),
}
#[derive(Clone)]
pub struct Recorder(mpsc::Sender<Write>);

pub fn start(url: &str) -> Result<Recorder, sqlx::Error> {
    // A slow diagnostic write must not block the diary or accumulate unlimited clips.
    let db = PgPoolOptions::new()
        .max_connections(1)
        .acquire_timeout(Duration::from_secs(5))
        .connect_lazy(url)?;
    let (tx, mut rx) = mpsc::channel(32);
    tokio::spawn(async move {
        while let Some(job) = rx.recv().await {
            match job {
                Write::Event(session, path, details, clip) => {
                    let size =
                        details.to_string().len() + clip.as_ref().map_or(0, Bytes::len) + 512;
                    let result=sqlx::query("WITH stale AS (
                      SELECT id, sum(payload_bytes) OVER (ORDER BY id DESC) AS total FROM carry_debug.events
                    ), removed AS (
                      DELETE FROM carry_debug.events WHERE id IN (SELECT id FROM stale WHERE total > 67108864 - $5)
                    ) INSERT INTO carry_debug.events (session_id,event,details,audio,payload_bytes)
                    SELECT $1,$2,$3,$4,$5 WHERE pg_database_size(current_database()) < 367001600")
                    .bind(session).bind(path).bind(details).bind(clip.as_deref()).bind(size as i32).execute(&db).await;
                    if !matches!(result,Ok(r) if r.rows_affected()==1) {
                        eprintln!("Skipped private diagnostic write");
                    }
                }
                Write::Clear(reply) => {
                    let _ = reply.send(
                        sqlx::query("DELETE FROM carry_debug.events")
                            .execute(&db)
                            .await
                            .is_ok(),
                    );
                }
            }
        }
    });
    Ok(Recorder(tx))
}

pub async fn clear(State(recorder): State<Recorder>) -> StatusCode {
    let (tx, rx) = oneshot::channel();
    if recorder.0.try_send(Write::Clear(tx)).is_ok() && rx.await.unwrap_or(false) {
        StatusCode::NO_CONTENT
    } else {
        StatusCode::SERVICE_UNAVAILABLE
    }
}

impl Recorder {
    pub async fn handle(&self, request: Request, next: Next) -> Response {
        let path = request.uri().path().to_owned();
        let headers = request.headers();
        let header = |key: &str| headers.get(key).and_then(|v| v.to_str().ok());
        let session = header("x-carry-session").and_then(|s| Uuid::parse_str(s).ok());
        let mode = header("x-carry-debug");
        let audio = path == "/debug/audio";
        let custom = audio || path == "/debug/event";
        let enabled = matches!(mode, Some("audio" | "text"))
            && session.is_some()
            && (!audio || mode == Some("audio"));
        if custom && !enabled {
            return StatusCode::FORBIDDEN.into_response();
        }
        if !enabled || path.starts_with("/demo/") || path == "/debug" {
            return next.run(request).await;
        }
        let start = Instant::now();
        let method = request.method().clone();
        let mut details = json!({"method":method.as_str(),"origin":header("x-carry-origin"),"build":header("x-carry-build")});
        let (parts, body) = request.into_parts();
        let photo = path.contains("/photo/");
        let limit = if photo {
            super::photo::LIMIT
        } else if audio {
            AUDIO_LIMIT
        } else {
            128 * 1024
        };
        let Ok(bytes) = to_bytes(body, limit).await else {
            return StatusCode::PAYLOAD_TOO_LARGE.into_response();
        };
        if audio {
            if bytes.get(4..8) != Some(b"ftyp") {
                return StatusCode::UNSUPPORTED_MEDIA_TYPE.into_response();
            }
            details["bytes"] = json!(bytes.len());
        } else if photo {
            details["bytes"] = json!(bytes.len());
        } else if !bytes.is_empty() {
            details["input"] = serde_json::from_slice(&bytes).unwrap_or(Value::Null);
        }
        let calls = Models::default();
        let mut response = if custom {
            StatusCode::ACCEPTED.into_response()
        } else {
            MODELS
                .scope(
                    calls.clone(),
                    next.run(Request::from_parts(parts, Body::from(bytes.clone()))),
                )
                .await
        };
        details["status"] = json!(response.status().as_u16());
        details["ms"] = json!(start.elapsed().as_millis());
        details["models"] = json!(*calls.lock().unwrap());
        if matches!(path.as_str(), "/interpret" | "/extract" | "/check-recipe") {
            let (parts, body) = response.into_parts();
            // Reconstitute the response without imposing a diagnostic payload limit on the app.
            let Ok(output) = to_bytes(body, usize::MAX).await else {
                return StatusCode::INTERNAL_SERVER_ERROR.into_response();
            };
            if output.len() <= 256 * 1024 {
                details["output"] = serde_json::from_slice(&output).unwrap_or(Value::Null);
            }
            response = Response::from_parts(parts, Body::from(output));
        }
        if self
            .0
            .try_send(Write::Event(
                session.unwrap(),
                path,
                details,
                audio.then_some(bytes),
            ))
            .is_err()
        {
            eprintln!("Diagnostic queue full");
            if custom {
                return StatusCode::SERVICE_UNAVAILABLE.into_response();
            }
        }
        response
    }
}
