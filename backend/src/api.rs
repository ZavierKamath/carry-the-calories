use axum::{
    Json, Router,
    extract::{DefaultBodyLimit, Path, Request, State},
    http::StatusCode,
    middleware::{self, Next},
    response::Response,
    routing::{delete, get, post},
};
use backend::models::Log;
use sqlx::{PgPool, postgres::PgPoolOptions};
use std::{env, time::Duration};
use uuid::Uuid;
mod ai;
mod debug;
mod recipes;

type Error = (StatusCode, &'static str);
fn db_error(err: sqlx::Error) -> Error {
    eprintln!(
        "database error: {}",
        match err {
            sqlx::Error::Database(e) => e.code().unwrap_or_default().into_owned(),
            _ => "unavailable".into(),
        }
    );
    (
        StatusCode::SERVICE_UNAVAILABLE,
        "Could not reach the diary. Try again.",
    )
}
async fn list(State(db): State<PgPool>) -> Result<Json<Vec<Log>>, Error> {
    sqlx::query_as(
        "SELECT id, datetime, diary_day, name, calories, protein, grams FROM logs ORDER BY datetime, id",
    )
    .fetch_all(&db)
    .await
    .map(Json)
    .map_err(db_error)
}
async fn save(State(db): State<PgPool>, Json(rows): Json<Vec<Log>>) -> Result<StatusCode, Error> {
    save_all(db, rows, None).await
}
async fn save_all(
    db: PgPool,
    rows: Vec<Log>,
    batch: Option<recipes::Recipe>,
) -> Result<StatusCode, Error> {
    if (batch.is_none() && rows.is_empty())
        || rows.len() > 64
        || rows.iter().any(|r| {
            r.name.trim().is_empty()
                || r.name.len() > 512
                || !(0.0..=100000.).contains(&r.calories)
                || !(0.0..=10000.).contains(&r.protein)
                || r.grams.is_some_and(|g| !(0.0..=100000.).contains(&g))
        })
    {
        return Err((StatusCode::BAD_REQUEST, "Check the names and amounts."));
    }
    let mut tx = db.begin().await.map_err(db_error)?;
    if let Some(batch) = batch {
        batch.save(&mut tx).await?;
    }
    for row in rows {
        sqlx::query("INSERT INTO logs (id,datetime,name,calories,protein,grams,diary_day) VALUES ($1,$2,$3,$4,$5,$6,$7)
            ON CONFLICT (id) DO UPDATE SET name=excluded.name, calories=excluded.calories, protein=excluded.protein, grams=excluded.grams")
            .bind(row.id).bind(row.datetime).bind(row.name.trim()).bind(row.calories).bind(row.protein).bind(row.grams).bind(row.diary_day)
            .execute(&mut *tx).await.map_err(db_error)?;
    }
    tx.commit().await.map_err(db_error)?;
    Ok(StatusCode::NO_CONTENT)
}
async fn remove(State(db): State<PgPool>, Path(id): Path<Uuid>) -> Result<StatusCode, Error> {
    sqlx::query("DELETE FROM logs WHERE id=$1")
        .bind(id)
        .execute(&db)
        .await
        .map_err(db_error)?;
    Ok(StatusCode::NO_CONTENT)
}
fn diary(db: PgPool) -> Router {
    Router::new()
        .route("/recipes", get(recipes::list).put(recipes::edit))
        .route("/check-recipe", post(recipes::check))
        .route("/interpret", post(recipes::interpret))
        .route("/commit", post(recipes::commit))
        .route("/logs", get(list).put(save))
        .route("/logs/{id}", delete(remove))
        .with_state(db)
}
#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let url = env::var("DATABASE_URL")?;
    let token = env::var("CTC_TOKEN")?;
    assert!(token.len() >= 32);
    let auth = format!("Bearer {token}");
    let db = PgPoolOptions::new()
        .max_connections(4)
        .acquire_timeout(Duration::from_secs(8))
        .connect(&url)
        .await?;
    sqlx::raw_sql("BEGIN; CREATE TABLE IF NOT EXISTS public.carry_recipes (
      id uuid PRIMARY KEY, saved_at timestamptz NOT NULL DEFAULT clock_timestamp(), batch jsonb NOT NULL
    ); ALTER TABLE public.carry_recipes ENABLE ROW LEVEL SECURITY; COMMIT;")
        .execute(&db).await?;
    // Session-local shadow table. The recording exercises real SQL without changing the user's diary.
    let demo = PgPoolOptions::new()
        .max_connections(1)
        .idle_timeout(None)
        .max_lifetime(None)
        .after_connect(|c, _| {
            Box::pin(async move {
                sqlx::query("CREATE TEMP TABLE logs (LIKE public.logs INCLUDING ALL)")
                    .execute(&mut *c)
                    .await?;
                sqlx::query(
                    "CREATE TEMP TABLE carry_recipes (LIKE public.carry_recipes INCLUDING ALL)",
                )
                .execute(c)
                .await?;
                Ok(())
            })
        })
        .connect_lazy(&url)?;
    let client = ai::Client::new()?;
    let recorder = debug::start(&url)?;
    let app = Router::new()
        .route("/debug", delete(debug::clear))
        .with_state(recorder.clone())
        .route("/extract", post(ai::extract))
        .with_state(client.clone())
        .merge(diary(db))
        .nest("/demo", diary(demo))
        .layer(axum::Extension(client))
        .layer(DefaultBodyLimit::max(128 * 1024))
        .layer(middleware::from_fn(move |request: Request, next: Next| {
            let recorder = recorder.clone();
            let allowed = request
                .headers()
                .get("authorization")
                .is_some_and(|v| v == auth.as_str());
            async move {
                if !allowed {
                    return Err(StatusCode::UNAUTHORIZED);
                }
                let path = request
                    .uri()
                    .path()
                    .split('/')
                    .take(3)
                    .collect::<Vec<_>>()
                    .join("/");
                let response: Response = recorder.handle(request, next).await;
                eprintln!("{path} {}", response.status());
                Ok(response)
            }
        }));
    let listener = tokio::net::TcpListener::bind(env::var("CTC_BIND")?).await?;
    axum::serve(listener, app).await?;
    Ok(())
}
