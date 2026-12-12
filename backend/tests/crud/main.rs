use chrono::Utc;
use reqwest::StatusCode;
use serde_json::{Value, json};
use uuid::Uuid;

#[tokio::test]
#[ignore = "requires a running Carry API and its token"]
async fn private_diary() -> Result<(), Box<dyn std::error::Error>> {
    let client = reqwest::Client::new();
    let url = format!("http://{}/demo/logs", std::env::var("CTC_BIND")?);
    let token = std::env::var("CTC_TOKEN")?;
    assert_eq!(
        client.get(&url).send().await?.status(),
        StatusCode::UNAUTHORIZED
    );
    let id = Uuid::new_v4();
    let mut entry = json!({"id":id,"datetime":Utc::now(),"name":"Test","calories":120,"protein":3});
    for calories in [120, 300] {
        entry["calories"] = json!(calories);
        client
            .put(&url)
            .bearer_auth(&token)
            .json(&[&entry])
            .send()
            .await?
            .error_for_status()?;
        let rows: Vec<Value> = client
            .get(&url)
            .bearer_auth(&token)
            .send()
            .await?
            .error_for_status()?
            .json()
            .await?;
        assert_eq!(rows.iter().filter(|v| v["id"] == entry["id"]).count(), 1);
        assert_eq!(
            rows.iter().find(|v| v["id"] == entry["id"]).unwrap()["calories"].as_f64(),
            Some(calories as f64)
        );
    }
    client
        .delete(format!("{url}/{id}"))
        .bearer_auth(&token)
        .send()
        .await?
        .error_for_status()?;
    let rows: Vec<Value> = client
        .get(url)
        .bearer_auth(token)
        .send()
        .await?
        .error_for_status()?
        .json()
        .await?;
    assert!(rows.iter().all(|v| v["id"] != entry["id"]));
    Ok(())
}
