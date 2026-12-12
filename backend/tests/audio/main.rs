use serde_json::{Value, json};

#[tokio::test]
#[ignore = "sends a synthetic transcript to OpenRouter via the running API"]
async fn revised_meal() -> Result<(), Box<dyn std::error::Error>> {
    let url = format!("http://{}/extract", std::env::var("CTC_BIND")?);
    let response:Vec<Value>=reqwest::Client::new().post(url)
        .bearer_auth(std::env::var("CTC_TOKEN")?)
        .json(&json!({"text":"A banana and two eggs. Actually three eggs. Scratch the banana.","mode":"final"}))
        .send().await?.error_for_status()?.json().await?;
    assert_eq!(response.len(), 1);
    assert!(
        response[0]["name"]
            .as_str()
            .unwrap()
            .to_lowercase()
            .contains("egg")
    );
    assert!((170.0..300.0).contains(&response[0]["calories"].as_f64().unwrap()));
    Ok(())
}
