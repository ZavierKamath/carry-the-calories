use serde_json::json;
use uuid::Uuid;

#[tokio::test]
#[ignore = "checks private Supabase diagnostics through the running API"]
async fn private_trace() -> Result<(), Box<dyn std::error::Error>> {
    let db = sqlx::PgPool::connect(&std::env::var("DATABASE_URL")?).await?;
    let client = reqwest::Client::new();
    let root = format!("http://{}", std::env::var("CTC_BIND")?);
    let token = std::env::var("CTC_TOKEN")?;
    let id = Uuid::new_v4();
    let request = |path: &str| {
        client
            .post(format!("{root}/{path}"))
            .header("x-carry-session", id.to_string())
    };
    let clip = std::fs::read("../iphone/Sample.m4a")?;
    assert_eq!(
        request("debug/audio")
            .body(clip.clone())
            .send()
            .await?
            .status(),
        401
    );
    assert!(
        !request("debug/audio")
            .bearer_auth(&token)
            .body(clip.clone())
            .send()
            .await?
            .status()
            .is_success()
    );
    request("debug/audio")
        .bearer_auth(&token)
        .header("x-carry-debug", "audio")
        .body(clip.clone())
        .send()
        .await?
        .error_for_status()?;
    request("interpret")
        .bearer_auth(&token)
        .header("x-carry-debug", "text")
        .json(&json!({"text":"two apples"}))
        .send()
        .await?
        .error_for_status()?;
    request("demo/commit")
        .bearer_auth(&token)
        .header("x-carry-debug", "text")
        .json(&json!({"rows":[]}))
        .send()
        .await?;
    tokio::time::sleep(std::time::Duration::from_secs(2)).await;
    let rows: Vec<(String, serde_json::Value, Option<Vec<u8>>)> = sqlx::query_as(
        "DELETE FROM carry_debug.events WHERE session_id=$1 RETURNING event,details,audio",
    )
    .bind(id)
    .fetch_all(&db)
    .await?;
    assert_eq!(rows.len(), 2);
    assert!(rows.iter().any(|r| r.2.as_ref() == Some(&clip)));
    let details = &rows.iter().find(|r| r.0 == "/interpret").unwrap().1;
    assert_eq!(details["input"]["text"], "two apples");
    assert!(details["output"]["foods"].as_array().unwrap().len() == 1);
    assert!(!details["models"].as_array().unwrap().is_empty());
    assert!(!details.to_string().contains(&token));
    assert!(sqlx::query_scalar::<_,bool>("select not has_schema_privilege('anon','carry_debug','USAGE') and not has_schema_privilege('authenticated','carry_debug','USAGE')").fetch_one(&db).await?);
    Ok(())
}
