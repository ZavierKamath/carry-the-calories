use crate::diary::*;
use anyhow::{Context, Result, bail, ensure};
use serde::{Deserialize, de::DeserializeOwned};
use serde_json::json;
use std::{fs, net::Ipv4Addr, process::Command, time::Duration};
use ureq::{Agent, Body, http::Response};
use uuid::Uuid;

#[derive(Deserialize)]
struct Settings {
    host: Ipv4Addr,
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

    pub fn summary(&self) -> Result<Total> {
        let day = today();
        let mut total = Total::default();
        self.read_logs(|entry| {
            if entry.day() == day {
                total.add(&entry);
            }
        })?;
        Ok(total)
    }

    pub fn logs(&self) -> Result<Diary> {
        let mut diary = Diary::default();
        self.read_logs(|entry| diary.push(entry))?;
        Ok(diary)
    }
    pub fn recipes(&self) -> Result<Vec<Recipe>> {
        self.get("/recipes")
    }

    pub fn interpret(&self, text: &str, recipe: bool) -> Result<Meal> {
        let response = self
            .agent
            .post(format!("{}/interpret", self.url))
            .header("Authorization", &self.auth)
            .config()
            .timeout_global(Some(Duration::from_secs(65)))
            .build()
            .send_json(json!({"text":text, "recipe":recipe}));
        Self::checked(response)?
            .into_with_config()
            .limit(2 * 1024 * 1024)
            .read_json()
            .context("Couldn't read the estimate.")
    }

    pub fn save(&self, commit: &Commit) -> Result<()> {
        Self::checked(
            self.agent
                .post(format!("{}/commit", self.url))
                .header("Authorization", &self.auth)
                .send_json(commit),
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

    #[test]
    fn authenticated_recipe_review_and_commit() {
        let server = TcpListener::bind("127.0.0.1:0").unwrap();
        let api = Api::new(
            format!("http://{}", server.local_addr().unwrap()),
            "fixture",
        );
        let mock = std::thread::spawn(move || {
            for path in ["/interpret", "/commit"] {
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
                let input: serde_json::Value = serde_json::from_slice(&body).unwrap();
                let response = if path == "/interpret" {
                    assert_eq!(input, json!({"text":"Soup", "recipe":true}));
                    json!({"batch":{"id": Uuid::new_v4(), "name":"Soup", "variant":"", "ingredients":[{"name":"peas","grams":200,"basis_g":100,"calories":80,"protein_g":5}]},"portions":[],"foods":[]}).to_string()
                } else {
                    assert_eq!(input["rows"], json!([]));
                    assert_eq!(input["batch"]["name"], "Soup");
                    String::new()
                };
                write!(
                    stream,
                    "HTTP/1.1 200 OK\r\nConnection: close\r\nContent-Length: {}\r\n\r\n{response}",
                    response.len()
                )
                .unwrap();
            }
        });
        let meal = api.interpret("Soup", true).unwrap();
        api.save(&meal.review(Entry::new(today(), &[])).unwrap())
            .unwrap();
        mock.join().unwrap();
    }
}
