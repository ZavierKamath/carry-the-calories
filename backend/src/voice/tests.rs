use super::*;
use serde_json::Value;

fn fixture() -> Diary {
    let calendar = Calendar::new(
        serde_json::from_value(
            json!({"today":"2026-03-08","day":"2026-03-08","timezone":"America/Chicago"}),
        )
        .unwrap(),
    )
    .unwrap();
    let row = Log {
        id: Uuid::new_v4(),
        diary_day: None,
        datetime: "2026-03-08T08:45:00Z".parse().unwrap(),
        name: "Chicken · 300 g".into(),
        calories: 495.,
        protein: 93.,
        grams: Some(300.),
    };
    let batch: Recipe=serde_json::from_value(json!({"id":Uuid::new_v4(),"name":"Chicken","variant":"","weight_g":750,"ingredients":[{"name":"chicken","grams":750,"basis_g":100,"calories":165,"protein_g":31}]})).unwrap();
    let mut journal = Journal::default();
    journal.memory.shared.insert(batch.id, 0.);
    journal.memory.links.insert(row.id, batch.id);
    journal.memory.last.push(row.id);
    Diary {
        calendar,
        rows: vec![row],
        book: vec![batch],
        journal,
    }
}
async fn review(diary: &Diary, steps: Value) -> Result<Review, Error> {
    let logs = diary.candidates(&[], None);
    resolve::resolve(
        diary,
        &logs,
        serde_json::from_value(steps).unwrap(),
        &Client::offline(),
        &Reviews::default(),
        "",
    )
    .await
}

#[test]
fn early_hours_survive_dst_and_explicit_stamps_win() {
    let d = fixture();
    let mut row = d.rows[0].clone();
    assert_eq!(d.calendar.day(&row).to_string(), "2026-03-07");
    row.datetime = d
        .calendar
        .date(d.calendar.today, Some(row.datetime))
        .unwrap();
    assert_eq!(d.calendar.day(&row), d.calendar.today);
    assert_eq!(
        d.calendar.local(row.datetime).format("%H:%M").to_string(),
        "03:45"
    );
    row.diary_day = d.calendar.today.pred_opt();
    assert_eq!(d.calendar.day(&row).to_string(), "2026-03-07");
}

#[tokio::test]
async fn leftovers_apply_changes_in_order_without_writing() {
    let d = fixture();
    let r=review(&d,json!([{"kind":"edit","id":1,"grams":200},{"kind":"share","index":1,"grams":100},{"kind":"remaining","index":1}])).await.unwrap();
    assert!(r.id.is_some() && r.destructive);
    assert!(
        r.lines
            .iter()
            .any(|s| s.contains("450 g") && s.contains("139.5 g protein"))
    );
    assert!(r.lines.iter().any(|s| s.contains("2026-03-07: 330 kcal")));
    assert_eq!(d.rows[0].grams, Some(300.));
}

#[tokio::test]
async fn incomplete_history_never_assumes_full_batch() {
    let mut d = fixture();
    d.journal.memory.shared.clear();
    let r = review(
        &d,
        json!([{"kind":"delete","id":1},{"kind":"remaining","index":1}]),
    )
    .await
    .unwrap();
    assert!(r.id.is_none() && r.question.is_some() && r.lines.is_empty());
    let r=review(&d,json!([{"kind":"balance","index":1,"grams":100},{"kind":"remaining","index":1,"factor":0.5}])).await.unwrap();
    assert!(r.id.is_some() && r.lines.iter().any(|s| s.contains("50 g · 83 kcal")));
}

#[tokio::test]
async fn only_pure_additions_to_the_selected_day_are_editable() {
    let d = fixture();
    let r = review(
        &d,
        json!([{"kind":"copy","id":1},{"kind":"food","name":"tea","calories":0,"protein":0}]),
    )
    .await
    .unwrap();
    assert!(!r.destructive && r.id.is_some());
    let rows = r.additions.unwrap();
    assert_eq!(rows.len(), 2);
    assert_ne!(rows[0].id, d.rows[0].id);
    assert_eq!(rows[0].diary_day, Some(d.calendar.selected));
    for steps in [
        json!([{"kind":"copy","id":1,"day":"2026-03-07"}]),
        json!([{"kind":"edit","id":1,"grams":150},{"kind":"copy","id":1}]),
        json!([{"kind":"copy","id":1},{"kind":"query"}]),
        json!([{"kind":"copy","id":1},{"kind":"remember","name":"snack","ids":[]}]),
        json!([{"kind":"share","index":1,"grams":10},{"kind":"remaining","index":1}]),
    ] {
        assert!(review(&d, steps).await.unwrap().additions.is_none());
    }
}

#[tokio::test]
async fn only_real_changes_can_be_applied() {
    let d = fixture();
    for plan in [
        json!([]),
        json!([{"kind":"query"}]),
        json!([{"kind":"copy","id":1,"project":true}]),
        json!([{"kind":"delete","id":1},{"kind":"clarify","question":"Which?"}]),
        json!([{"kind":"undo"}]),
    ] {
        assert!(review(&d, plan).await.unwrap().id.is_none());
    }
    for plan in [
        json!([{"kind":"delete","id":0}]),
        json!([{"kind":"delete","id":2}]),
        json!([{"kind":"delete","id":1},{"kind":"edit","id":1,"grams":25}]),
        json!([{"kind":"copy","id":1,"factor":-1}]),
        json!([{"kind":"split","id":1,"day":"2026-03-08","fraction":1.5}]),
    ] {
        assert!(review(&d, plan).await.is_err());
    }
}

#[tokio::test]
async fn usual_scales_without_changing_original() {
    let mut d = fixture();
    d.journal
        .memory
        .usuals
        .insert("lunch".into(), d.rows.clone());
    let r = review(&d, json!([{"kind":"usual","name":"Lunch","factor":0.5}]))
        .await
        .unwrap();
    assert!(
        r.lines
            .iter()
            .any(|s| s.contains("150 g · 248 kcal, 46.5 g protein"))
    );
    assert_eq!(d.journal.memory.usuals["lunch"][0].grams, Some(300.));
}
