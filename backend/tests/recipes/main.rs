use serde_json::{Value, json};
use uuid::Uuid;

#[tokio::test]
#[ignore = "uses the running demo API"]
async fn edit_without_remaking() -> Result<(), Box<dyn std::error::Error>> {
    let root = format!("http://{}/demo", std::env::var("CTC_BIND")?);
    let client = reqwest::Client::new();
    let token = std::env::var("CTC_TOKEN")?;
    let id = Uuid::new_v4();
    let original = json!({"id":id,"name":"Yogurt","variant":"Test","ingredients":[
        {"name":"Greek yogurt","grams":170,"basis_g":170,"calories":90,"protein_g":18,"source":"Your label"}
    ]});
    client
        .post(format!("{root}/commit"))
        .bearer_auth(&token)
        .json(&json!({"batch":original,"rows":[]}))
        .send()
        .await?
        .error_for_status()?;
    let list = || {
        client
            .get(format!("{root}/recipes"))
            .bearer_auth(&token)
            .send()
    };
    let before: Vec<Value> = list().await?.json().await?;
    let mut revised = original.clone();
    revised["ingredients"][0]["calories"] = json!(100);
    let put = |batch: &Value| {
        client
            .put(format!("{root}/recipes"))
            .bearer_auth(&token)
            .json(&json!({"before":original,"after":batch}))
            .send()
    };
    put(&revised).await?.error_for_status()?;
    put(&revised).await?.error_for_status()?;
    assert_eq!(put(&original).await?.status(), 409);
    let after: Vec<Value> = list().await?.json().await?;
    let find = |rows: Vec<Value>| rows.into_iter().find(|v| v["id"] == json!(id)).unwrap();
    let saved = find(after);
    assert_eq!(saved["saved_at"], find(before)["saved_at"]);
    assert_eq!(saved["ingredients"][0]["calories"], 100.0);
    Ok(())
}

#[tokio::test]
#[ignore = "uses one live OpenRouter web search, no writes"]
async fn label_lookup() -> Result<(), Box<dyn std::error::Error>> {
    let batch = json!({"id":Uuid::new_v4(),"name":"Yogurt","variant":"Test","ingredients":[
        {"name":"FAGE Total 0% plain Greek yogurt","grams":190,"basis_g":100,"calories":59,"protein_g":10.3},
        {"name":"Peanut butter","grams":20,"basis_g":32,"calories":185,"protein_g":7,"source":"Your label"}
    ]});
    let result: Value = reqwest::Client::new()
        .post(format!(
            "http://{}/demo/check-recipe",
            std::env::var("CTC_BIND")?
        ))
        .bearer_auth(std::env::var("CTC_TOKEN")?)
        .json(&batch)
        .send()
        .await?
        .error_for_status()?
        .json()
        .await?;
    let food = &result["ingredients"][0];
    assert!(food["source"].as_str().unwrap().starts_with("https://"));
    assert_eq!(food["grams"], 190.0);
    assert!(
        (0.09..0.12)
            .contains(&(food["protein_g"].as_f64().unwrap() / food["basis_g"].as_f64().unwrap()))
    );
    assert_eq!(result["ingredients"][1]["calories"], 185.0);
    assert_eq!(result["ingredients"][1]["source"], "Your label");
    Ok(())
}

#[tokio::test]
#[ignore = "runs against the isolated demo API with live OpenRouter"]
async fn weekly_batch() -> Result<(), Box<dyn std::error::Error>> {
    let root = format!("http://{}/demo", std::env::var("CTC_BIND")?);
    let client = reqwest::Client::new();
    let token = std::env::var("CTC_TOKEN")?;
    let post = |path: &str, data: Value| {
        client
            .post(format!("{root}/{path}"))
            .bearer_auth(&token)
            .json(&data)
            .send()
    };
    let original = json!({"id":Uuid::new_v4(),"name":"Buffalo chicken","variant":"Light cream cheese","ingredients":[
        {"name":"Chicken breast, cooked","grams":600,"basis_g":100,"calories":165,"protein_g":31,"source":"Label"},
        {"name":"Reduced fat cream cheese","grams":120,"basis_g":28,"calories":70,"protein_g":2},
        {"name":"Buffalo sauce","grams":80,"basis_g":15,"calories":5,"protein_g":0}
    ]});
    let save = |batch: Value| post("commit", json!({"batch":batch,"rows":[]}));
    save(original.clone()).await?.error_for_status()?;
    let change:Value=post("interpret",json!({"text":"hey I made that buffalo chicken recipe again but instead I used full fat cream cheese this time"})).await?.error_for_status()?.json().await?;
    assert_eq!(change["foods"], json!([]));
    assert_eq!(change["portions"], json!([]));
    let new = &change["batch"];
    assert_ne!(new["id"], original["id"]);
    assert_eq!(new["ingredients"][0]["source"], "Label");
    assert_eq!(new["ingredients"][2]["grams"], 80.0);
    assert_eq!(new["ingredients"][1]["grams"], 120.0);
    let cheese = &new["ingredients"][1];
    assert!(cheese["calories"].as_f64().unwrap() / cheese["basis_g"].as_f64().unwrap() > 2.6);
    save(new.clone()).await?.error_for_status()?;
    save(new.clone()).await?.error_for_status()?;
    let meal: Value = post(
        "interpret",
        json!({"text":"I had 275 of that new buffalo chicken and a banana"}),
    )
    .await?
    .error_for_status()?
    .json()
    .await?;
    assert_eq!(meal["portions"][0]["batch"]["id"], new["id"]);
    assert_eq!(meal["portions"][0]["grams"], 275.0);
    assert_eq!(meal["foods"].as_array().unwrap().len(), 1);
    let old: Value = post(
        "interpret",
        json!({"text":"a quarter of my earlier light cream cheese buffalo chicken batch"}),
    )
    .await?
    .error_for_status()?
    .json()
    .await?;
    assert_eq!(old["portions"][0]["batch"]["id"], original["id"]);
    assert_eq!(old["portions"][0]["fraction"], 0.25);
    let made:Value=post("interpret",json!({"recipe":true,"text":"My cocoa oats: 60 grams rolled oats, 10 grams cocoa, 150 grams of milk. Final weight 200 grams. I ate a third of it."})).await?.error_for_status()?.json().await?;
    assert_eq!(made["batch"]["weight_g"], 200.0);
    assert_eq!(made["batch"]["ingredients"].as_array().unwrap().len(), 3);
    assert_eq!(made["portions"][0]["batch"]["id"], made["batch"]["id"]);
    assert!(made["foods"].as_array().unwrap().is_empty());
    Ok(())
}
