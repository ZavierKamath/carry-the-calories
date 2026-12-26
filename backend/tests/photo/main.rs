use serde_json::{Value, json};
use std::time::Instant;
use uuid::Uuid;

type Result<T = ()> = std::result::Result<T, Box<dyn std::error::Error>>;

/// CTC_PHOTO is any JPEG of a plate with vegetables on it.
#[tokio::test]
#[ignore = "runs against the isolated demo API with live OpenRouter"]
async fn talk_and_shoot() -> Result {
    let host = format!("http://{}", std::env::var("CTC_BIND")?);
    let root = format!("{host}/demo");
    let token = std::env::var("CTC_TOKEN")?;
    let jpeg = std::fs::read(std::env::var("CTC_PHOTO")?)?;
    let client = reqwest::Client::new();
    let post = |url: String, body: &Value| client.post(url).bearer_auth(&token).json(body).send();
    let get = |path: String| {
        client
            .get(format!("{root}{path}"))
            .bearer_auth(&token)
            .send()
    };
    let id = Uuid::new_v4();
    let shoot = |bytes: Vec<u8>| {
        client
            .post(format!("{root}/photo/{id}"))
            .bearer_auth(&token)
            .body(bytes)
            .send()
    };
    assert_eq!(shoot(b"not a photo".to_vec()).await?.status(), 415);

    let meal = |text: &str, photos: Value| {
        json!({"text":text,"voice":true,"today":"2026-12-25",
        "day":"2026-12-25","timezone":"America/Denver","photos":photos})
    };
    let text = "I had this plate [photo 1] with 170 grams of steak and I only ate half the veggies";
    // Finish waits a few seconds for a photo in flight, then asks for it again.
    let early = post(format!("{root}/interpret"), &meal(text, json!([id]))).await?;
    assert_eq!(early.status(), 409);

    let start = Instant::now();
    let look: Value = shoot(jpeg.clone())
        .await?
        .error_for_status()?
        .json()
        .await?;
    println!("look {:?} {look}", start.elapsed());
    shoot(jpeg.clone()).await?.error_for_status()?;
    let live = json!({"text":"I had this plate [photo 1] with 170 grams of steak","mode":"live","photos":[look["notes"]]});
    let rows: Vec<Value> = post(format!("{host}/extract"), &live)
        .await?
        .error_for_status()?
        .json()
        .await?;
    println!("live {rows:?}");
    assert!(rows.iter().any(|r| r["seen"] == true));
    let steak = |r: &Value| r["name"].as_str().unwrap().to_lowercase().contains("steak");
    assert!(rows.iter().any(|r| steak(r) && r.get("seen").is_none()));
    assert!(rows.iter().filter(|r| r["seen"] == true).all(|r| {
        // Live photo rows never show a weight that Finish may change.
        !r["name"].as_str().unwrap().contains(" · ")
    }));

    let start = Instant::now();
    let draft: Value = post(format!("{root}/interpret"), &meal(text, json!([id])))
        .await?
        .error_for_status()?
        .json()
        .await?;
    println!("finish {:?} {}", start.elapsed(), draft["foods"]);
    let foods = draft["foods"].as_array().unwrap();
    assert!(foods.iter().any(|f| steak(f) && f["grams"] == 170.0));
    assert!(foods.iter().filter(|f| f["seen"] == true).count() > 0);
    for f in foods.iter().filter(|f| f["seen"] == true) {
        assert!(f["name"].as_str().unwrap().contains(" · ~"));
    }

    let log = Uuid::new_v4();
    let row = json!({"id":log,"datetime":"2026-12-25T19:00:00Z","diary_day":"2026-12-25","name":"Steak · 170 g","calories":420,"protein":50,"grams":170});
    let commit = json!({"rows":[row],"photos":[id]});
    for _ in 0..2 {
        post(format!("{root}/commit"), &commit)
            .await?
            .error_for_status()?;
    }
    let prints: Vec<Value> = get("/photos".into()).await?.json().await?;
    let print = prints.iter().find(|p| p["id"] == json!(id)).unwrap();
    assert_eq!(print["logs"], json!([log]));
    let kept = get(format!("/photo/{id}")).await?.error_for_status()?;
    assert_eq!(kept.headers()["content-type"], "image/jpeg");
    assert_eq!(kept.bytes().await?.to_vec(), jpeg);
    assert_eq!(
        get(format!("/photo/{}", Uuid::new_v4())).await?.status(),
        404
    );
    Ok(())
}
