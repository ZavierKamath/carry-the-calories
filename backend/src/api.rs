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
mod photo;
mod recipes;
mod voice;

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
    voice::store::save(db, rows, None, vec![], vec![], None).await
}
async fn remove(State(db): State<PgPool>, Path(id): Path<Uuid>) -> Result<StatusCode, Error> {
    voice::store::remove(db, id).await
}
fn diary(db: PgPool) -> Router {
    Router::new()
        .route("/recipes", get(recipes::list).put(recipes::edit))
        .route("/check-recipe", post(recipes::check))
        .route("/interpret", post(recipes::interpret))
        .route("/commit", post(recipes::commit))
        .route("/photos", get(photo::list))
        .route(
            "/photo/{id}",
            get(photo::show)
                .post(photo::take)
                .layer(DefaultBodyLimit::max(photo::LIMIT)),
        )
        .route("/voice/apply", post(voice::store::apply))
        .layer(axum::Extension(voice::store::Reviews::default()))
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
    ); ALTER TABLE public.carry_recipes ENABLE ROW LEVEL SECURITY;
    CREATE TABLE IF NOT EXISTS public.carry_voice (singleton boolean PRIMARY KEY CHECK(singleton), data jsonb NOT NULL);
    ALTER TABLE public.carry_voice ENABLE ROW LEVEL SECURITY;
    INSERT INTO public.carry_voice VALUES (true,'{}') ON CONFLICT DO NOTHING; COMMIT;")
        .execute(&db).await?;
    sqlx::raw_sql(photo::TABLE).execute(&db).await?;
    let photos = db.clone();
    tokio::spawn(async move {
        loop {
            photo::sweep(&photos).await;
            tokio::time::sleep(Duration::from_secs(6 * 3600)).await;
        }
    });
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
                .execute(&mut *c)
                .await?;
                sqlx::query("CREATE TEMP TABLE carry_photos (LIKE public.carry_photos INCLUDING ALL)")
                    .execute(&mut *c)
                    .await?;
                sqlx::query("CREATE TEMP TABLE carry_voice (LIKE public.carry_voice INCLUDING ALL)").execute(&mut *c).await?;
                sqlx::query("INSERT INTO carry_voice VALUES (true,jsonb_build_object('revision',gen_random_uuid()))").execute(c).await?;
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
