use crate::diary::*;
use anyhow::{Context, Result, bail, ensure};
use chrono::Local;
use serde::{Deserialize, Serialize, de::DeserializeOwned};
use serde_json::json;
use std::{fs, net::Ipv4Addr, process::Command, time::Duration};
use ureq::{Agent, Body, http::Response};
use uuid::Uuid;

#[derive(Deserialize)]
struct Settings {
    host: Ipv4Addr,
}

#[derive(Serialize)]
pub struct Summary {
    day: Day,
    #[serde(flatten)]
    total: Total,
    recent: Vec<RecentLog>,
}

#[derive(Serialize)]
struct RecentLog {
    day: Day,
    name: String,
    calories: f64,
    protein: f64,
}

impl Summary {
    fn new(day: Day) -> Self {
        Self {
            day,
            total: Total::default(),
            recent: Vec::with_capacity(3),
        }
    }

    // /logs streams oldest first.
    fn push(&mut self, entry: Entry) {
        let day = entry.day();
        if day == self.day {
            self.total.add(&entry);
        }
        self.recent.truncate(2);
        self.recent.insert(
            0,
            RecentLog {
                day,
                name: entry.name,
                calories: entry.calories,
                protein: entry.protein,
            },
        );
    }
}

pub struct Api {
    agent: Agent,
    url: String,
    auth: String,
}

impl Api {
    pub fn connect() -> Result<Self> {
        #[cfg(test)]
        if let Ok(port) = std::env::var("CARRY_TEST_PORT") {
            let port = port.parse::<u16>()?;
            return Ok(Self::new(format!("http://127.0.0.1:{port}"), "fixture"));
        }
        let path = std::env::home_dir()
            .context("Missing home directory.")?
            .join(".local/state/carry-gcp/iphone.json");
        let settings: Settings = serde_json::from_slice(
            &fs::read(path).context("Set up ~/.local/state/carry-gcp/iphone.json first.")?,
        )
        .context("Check the host in iphone.json.")?;
        let [a, b, ..] = settings.host.octets();
        ensure!(
            a == 100 && (64..128).contains(&b),
            "Use a Tailscale IPv4 address in iphone.json."
        );
        let output = Command::new("timeout")
            .args([
                "10",
                "secret-tool",
                "lookup",
                "service",
                "carry-the-calories",
                "account",
                "phone",
            ])
            .output()
            .context("Install libsecret to read Carry's key.")?;
        let key = String::from_utf8_lossy(&output.stdout);
        let token = key.trim();
        ensure!(
            output.status.success() && token.len() == 64,
            "Unlock the keyring and check Carry's phone key."
        );
        Ok(Self::new(format!("http://{}:3107", settings.host), token))
    }

    fn new(url: String, token: &str) -> Self {
        let agent = Agent::config_builder()
            .proxy(None)
            .max_redirects(0)
            .timeout_connect(Some(Duration::from_secs(5)))
            .timeout_global(Some(Duration::from_secs(20)))
            .http_status_as_error(false)
            .build()
            .into();
        Self {
            agent,
            url,
            auth: format!("Bearer {token}"),
        }
    }

    fn checked(response: Result<Response<Body>, ureq::Error>) -> Result<Body> {
        let r = response.context("Can't reach Carry. Check Tailscale and try again.")?;
        match r.status().as_u16() {
            200..=299 => Ok(r.into_body()),
            401 => bail!("Carry rejected the phone key. Check your keyring."),
            400 | 409 | 422 => {
                let message = r
                    .into_body()
                    .into_with_config()
                    .limit(512)
                    .read_to_string()
                    .unwrap_or_default();
                bail!("Carry: {message}")
            }
            code => bail!("Carry returned {code}. Try again."),
        }
    }

    fn fetch(&self, path: &str) -> Result<Body> {
        let response = self
            .agent
            .get(format!("{}{path}", self.url))
            .header("Authorization", &self.auth)
            .call();
        Self::checked(response)
    }

    fn get<T: DeserializeOwned>(&self, path: &str) -> Result<T> {
        self.fetch(path)?
            .into_with_config()
            .limit(32 * 1024 * 1024)
            .read_json()
            .context("Couldn't read Carry's data.")
    }

    // Don't buffer the full JSON response alongside the decoded diary.
    fn read_logs(&self, visit: impl FnMut(Entry)) -> Result<()> {
        let reader = self
            .fetch("/logs")?
            .into_with_config()
            .limit(32 * 1024 * 1024)
            .reader();
        let mut json = serde_json::Deserializer::from_reader(std::io::BufReader::new(reader));
        serde::Deserializer::deserialize_seq(&mut json, ReadLogs(visit))?;
        json.end()?;
        Ok(())
    }

    pub fn summary(&self) -> Result<Summary> {
        let mut summary = Summary::new(today());
        self.read_logs(|entry| summary.push(entry))?;
        for log in &mut summary.recent {
            log.name = log.name.chars().take(120).collect();
        }
        Ok(summary)
    }

    pub fn logs(&self) -> Result<Diary> {
        let mut diary = Diary::default();
        self.read_logs(|entry| diary.push(entry))?;
        Ok(diary)
    }
    pub fn recipes(&self) -> Result<Vec<Recipe>> {
        self.get("/recipes")
    }

    pub fn interpret(&self, text: &str, recipe: bool, first: Entry) -> Result<Review> {
        let request = if recipe {
            json!({"text": text, "recipe": true})
        } else {
            let now = Local::now();
            let timezone = iana_time_zone::get_timezone()
                .ok()
                .filter(|name| !name.is_empty())
                .unwrap_or_else(|| now.format("%:z").to_string());
            json!({"text": text, "recipe": false, "voice": true,
                   "today": diary_day(now), "day": first.day(), "timezone": timezone})
        };
        let response = self
            .agent
            .post(format!("{}/interpret", self.url))
            .header("Authorization", &self.auth)
            .config()
            .timeout_global(Some(Duration::from_secs(65)))
            .build()
            .send_json(request);
        let mut data: serde_json::Value = Self::checked(response)?
            .into_with_config()
            .limit(2 * 1024 * 1024)
            .read_json()
            .context("Couldn't read the estimate.")?;
        // Never fall back to logging a meal if the server sent a broken voice plan.
        if !data["voice"].is_null() {
            let plan = serde_json::from_value(data["voice"].take())
                .context("Couldn't read the proposed changes.")?;
            return Ok(Review::Voice(plan));
        }
        let meal: Meal = serde_json::from_value(data).context("Couldn't read the estimate.")?;
        Ok(Review::Meal(meal.review(first)?))
    }

    pub fn apply_voice(&self, id: Uuid) -> Result<()> {
        Self::checked(
            self.agent
                .post(format!("{}/voice/apply", self.url))
                .header("Authorization", &self.auth)
                .send_json(json!({"id": id})),
        )?;
        Ok(())
    }

    pub fn save(&self, commit: &Commit) -> Result<()> {
        #[derive(Serialize)]
        struct Payload<'a> {
            #[serde(flatten)]
            commit: &'a Commit,
            #[serde(skip_serializing_if = "Vec::is_empty")]
            links: Vec<serde_json::Value>,
        }
        let links = commit
            .rows
            .iter()
            .filter_map(|row| Some(json!({"id": row.id, "batch_id": row.batch_id?})))
            .collect();
        Self::checked(
            self.agent
                .post(format!("{}/commit", self.url))
                .header("Authorization", &self.auth)
                .send_json(Payload { commit, links }),
        )?;
        Ok(())
    }

    pub fn delete(&self, id: Uuid) -> Result<()> {
        Self::checked(
            self.agent
                .delete(format!("{}/logs/{id}", self.url))
                .header("Authorization", &self.auth)
                .call(),
        )?;
        Ok(())
    }
}

struct ReadLogs<F>(F);
impl<'de, F: FnMut(Entry)> serde::de::Visitor<'de> for ReadLogs<F> {
    type Value = ();
    fn expecting(&self, f: &mut std::fmt::Formatter) -> std::fmt::Result {
        f.write_str("diary entries")
    }
    fn visit_seq<A: serde::de::SeqAccess<'de>>(mut self, mut rows: A) -> Result<(), A::Error> {
        while let Some(entry) = rows.next_element::<Entry>()? {
            (self.0)(entry);
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::{
        io::{BufRead, BufReader, Read, Write},
        net::TcpListener,
    };

    fn fixture() -> (Api, TcpListener) {
        let server = TcpListener::bind("127.0.0.1:0").unwrap();
        let api = Api::new(
            format!("http://{}", server.local_addr().unwrap()),
            "fixture",
        );
        (api, server)
    }

    fn post(
        server: &TcpListener,
        path: &str,
        response: Option<serde_json::Value>,
    ) -> serde_json::Value {
        let (mut stream, _) = server.accept().unwrap();
        let mut reader = BufReader::new(&stream);
        let headers: Vec<_> = reader
            .by_ref()
            .lines()
            .map(Result::unwrap)
            .take_while(|l| !l.is_empty())
            .collect();
        assert_eq!(headers[0], format!("POST {path} HTTP/1.1"));
        assert!(
            headers
                .iter()
                .any(|h| h.eq_ignore_ascii_case("authorization: Bearer fixture"))
        );
        let len = headers
            .iter()
            .find_map(|h| {
                h.to_lowercase()
                    .strip_prefix("content-length: ")?
                    .parse()
                    .ok()
            })
            .unwrap();
        let mut body = vec![0; len];
        reader.read_exact(&mut body).unwrap();
        let (status, response) = match response {
            Some(data) => ("200 OK", data.to_string()),
            None => ("204 No Content", String::new()),
        };
        write!(
            stream,
            "HTTP/1.1 {status}\r\nConnection: close\r\nContent-Length: {}\r\n\r\n{response}",
            response.len()
        )
        .unwrap();
        serde_json::from_slice(&body).unwrap()
    }

    #[test]
    fn summary_keeps_three_newest_logs_but_only_totals_today() {
        let day = today();
        let mut summary = Summary::new(day);
        for (i, name) in ["Tea", "<b>Rice</b>", "Beans", "Apple"].iter().enumerate() {
            let mut entry = Entry::new(if i < 2 { day.pred_opt().unwrap() } else { day }, &[]);
            entry.name = name.to_string();
            entry.calories = 50.;
            entry.protein = 2.;
            summary.push(entry);
        }
        let data = json!(summary);
        assert_eq!(data["calories"], 100.);
        assert_eq!(data["protein"], 4.);
        assert_eq!(data["recent"].as_array().unwrap().len(), 3);
        assert_eq!(data["recent"][0]["name"], "Apple");
        assert_eq!(data["recent"][2]["name"], "<b>Rice</b>");
        assert_eq!(data["recent"][2]["day"], json!(day.pred_opt().unwrap()));

        for _ in 0..2 {
            summary.push(Entry::new(day, &[]));
        }
        assert_eq!(summary.total.calories, 100.);
        assert_eq!(summary.recent[2].name, "Apple");
    }

    #[test]
    fn voice_uses_selected_day_and_ignores_meal() {
        let (api, server) = fixture();
        let day = today() - chrono::Days::new(3);
        let id = Uuid::new_v4();
        let mock = std::thread::spawn(move || {
            let response = json!({"foods":[{"name":"Soup"}], "portions":[],
                "voice":{"lines":["Remove soup"], "destructive":true, "id":id}});
            let input = post(&server, "/interpret", Some(response));
            assert_eq!(input["text"], "Remove soup");
            assert_eq!(input["recipe"], false);
            assert_eq!(input["voice"], true);
            assert_eq!(input["today"], today().to_string());
            assert_eq!(input["day"], day.to_string());
            assert!(!input["timezone"].as_str().unwrap().is_empty());
            assert_eq!(post(&server, "/voice/apply", None), json!({"id":id}));
        });
        let Review::Voice(plan) = api
            .interpret("Remove soup", false, Entry::new(day, &[]))
            .unwrap()
        else {
            panic!("expected a voice plan");
        };
        assert!(plan.destructive);
        api.apply_voice(plan.id.unwrap()).unwrap();
        mock.join().unwrap();
    }

    #[test]
    fn authenticated_recipe_review_and_commit() {
        let (api, server) = fixture();
        let mock = std::thread::spawn(move || {
            let batch = json!({"id": Uuid::new_v4(), "name":"Soup", "variant":"",
                "ingredients":[{"name":"peas","grams":200,"basis_g":100,"calories":80,"protein_g":5}]});
            let response = json!({"batch":batch,"portions":[{"batch":batch, "fraction":0.5}],
                "foods":[{"name":"Bread", "calories":70, "protein":3}]});
            let input = post(&server, "/interpret", Some(response));
            assert_eq!(input, json!({"text":"Soup", "recipe":true}));
            let commit = post(&server, "/commit", None);
            assert_eq!(commit["rows"].as_array().unwrap().len(), 2);
            assert_eq!(commit["batch"]["id"], batch["id"]);
            assert_eq!(
                commit["links"],
                json!([{"id":commit["rows"][0]["id"], "batch_id":batch["id"]}])
            );
            assert!(commit["rows"][0].get("batch_id").is_none());
        });
        let Review::Meal(commit) = api
            .interpret("Soup", true, Entry::new(today(), &[]))
            .unwrap()
        else {
            panic!("expected recipe");
        };
        api.save(&commit).unwrap();
        mock.join().unwrap();
    }
}
