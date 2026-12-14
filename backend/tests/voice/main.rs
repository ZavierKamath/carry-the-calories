//! End to end against an isolated /demo session. No access to real logs.
use reqwest::StatusCode;
use serde_json::{Value, json};
use uuid::Uuid;

#[tokio::test]
#[ignore = "requires a fresh demo API and makes billed OpenRouter calls"]
async fn review_apply_retry_conflict_undo() -> Result<(), Box<dyn std::error::Error>> {
    let base = format!("http://{}/demo", std::env::var("CTC_BIND")?);
    let client = reqwest::Client::new();
    let token = std::env::var("CTC_TOKEN")?;
    let post = |path: &str, data: Value| {
        client
            .post(format!("{base}/{path}"))
            .bearer_auth(&token)
            .json(&data)
            .send()
    };
    let voice = |text: &str| {
        post(
            "interpret",
            json!({"text":text,"voice":true,"today":"2026-12-13","day":"2026-12-13","timezone":"America/Chicago"}),
        )
    };
    let read = || {
        client
            .get(format!("{base}/logs"))
            .bearer_auth(&token)
            .send()
    };
    let batch = Uuid::new_v4();
    let entry = Uuid::new_v4();
    let seed = json!({"rows":[{"id":entry,"name":"Buffalo chicken · 300 g","grams":300,"datetime":"2026-12-12T23:00:00Z","diary_day":"2026-12-12","calories":495,"protein":93}],
        "batch":{"id":batch,"name":"Buffalo chicken","variant":"Test","weight_g":750,"ingredients":[{"name":"Chicken","basis_g":100,"grams":750,"calories":165,"protein_g":31}]},
        "links":[{"id":entry,"batch_id":batch}]});
    post("commit", seed).await?.error_for_status()?;
    let before: Vec<Value> = read().await?.json().await?;
    let res:Value=voice("Yesterday's buffalo chicken was actually 200 grams, not 300. I gave my brother 100 grams and I finished the rest today.").await?.error_for_status()?.json().await?;
    assert_eq!(res["voice"]["destructive"], true);
    let id = res["voice"]["id"].as_str().expect("a review ticket");
    let stale: Value = voice("I finished the rest of that buffalo chicken.")
        .await?
        .error_for_status()?
        .json()
        .await?;
    assert!(stale["voice"]["id"].is_string());
    assert_eq!(read().await?.json::<Vec<Value>>().await?, before);
    for _ in 0..2 {
        assert_eq!(
            post("voice/apply", json!({"id":id})).await?.status(),
            StatusCode::NO_CONTENT
        );
    }
    assert_eq!(
        post("voice/apply", json!({"id":stale["voice"]["id"]}))
            .await?
            .status(),
        StatusCode::CONFLICT
    );
    let after: Vec<Value> = read().await?.json().await?;
    assert_eq!(after.len(), before.len() + 1);
    assert!(after.iter().any(|r| r["id"] == json!(entry)
        && r["grams"] == 200.0
        && r["calories"] == 330.0
        && r["diary_day"] == "2026-12-12"));
    assert!(
        after.iter().any(|r| r["grams"] == 450.0
            && r["protein"] == 139.5
            && r["diary_day"] == "2026-12-13")
    );
    let query: Value = voice("How many calories did I log today?")
        .await?
        .error_for_status()?
        .json()
        .await?;
    assert!(query["voice"]["id"].is_null() && query["voice"]["answer"].is_string());
    let undo: Value = voice("Undo my last save")
        .await?
        .error_for_status()?
        .json()
        .await?;
    assert_eq!(undo["voice"]["destructive"], true);
    post("voice/apply", json!({"id":undo["voice"]["id"]}))
        .await?
        .error_for_status()?;
    assert_eq!(read().await?.json::<Vec<Value>>().await?, before);
    assert_eq!(
        post("voice/apply", json!({"id":id})).await?.status(),
        StatusCode::CONFLICT
    );
    Ok(())
}
