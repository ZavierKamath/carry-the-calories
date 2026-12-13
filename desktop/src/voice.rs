use anyhow::{Context, Result, ensure};
use std::{
    io::Write,
    process::{Child, Command, Stdio},
    time::{Duration, Instant},
};
use tempfile::NamedTempFile;

pub struct Recording {
    file: NamedTempFile,
    recorder: Child,
}

impl Recording {
    pub fn start() -> Result<Self> {
        let file = tempfile::Builder::new().suffix(".wav").tempfile()?;
        let recorder = Command::new("ffmpeg")
            .args([
                "-nostats",
                "-loglevel",
                "error",
                "-y",
                "-f",
                "pulse",
                "-i",
                "default",
                "-t",
                "180",
                "-ar",
                "16000",
                "-ac",
                "1",
            ])
            .arg(file.path())
            .stdin(Stdio::piped())
            .stderr(Stdio::null())
            .spawn()
            .context("Install ffmpeg to record, or type below.")?;
        Ok(Self { file, recorder })
    }

    pub fn transcribe(mut self) -> Result<String> {
        if let Some(mut stdin) = self.recorder.stdin.take() {
            let _ = stdin.write_all(b"q\n");
        }
        ensure!(
            self.recorder.wait()?.success() && self.file.as_file().metadata()?.len() > 80,
            "No audio recorded. Check your microphone or type instead."
        );
        // File mode doesn't paste into whichever window happens to have focus.
        let output = Command::new("timeout")
            .args(["90", "superwhisper", "transcribe"])
            .arg(self.file.path())
            .output()?;
        ensure!(
            output.status.success(),
            "Transcription failed. Check Superwhisper or type instead."
        );
        let start: serde_json::Value = serde_json::from_slice(&output.stdout)?;
        let id = start["session_id"]
            .as_u64()
            .context("Superwhisper couldn't start. Check your dictation settings.")?;
        // The CLI acknowledges the job before the service reads the WAV. Keep the
        // file alive and never submit another application's last dictation.
        let deadline = Instant::now() + Duration::from_secs(90);
        while Instant::now() < deadline {
            std::thread::sleep(Duration::from_millis(350));
            let read = Command::new("timeout")
                .args(["5", "superwhisper", "read"])
                .output()?;
            ensure!(
                read.status.success(),
                "Couldn't read the Superwhisper result."
            );
            let response = serde_json::from_slice(&read.stdout)?;
            if let Some(text) = transcript(id, &response)? {
                return Ok(text);
            }
        }
        anyhow::bail!("Superwhisper timed out. Type your description instead.")
    }
}

impl Drop for Recording {
    fn drop(&mut self) {
        let _ = self.recorder.kill();
        let _ = self.recorder.wait();
    }
}

fn transcript(id: u64, response: &serde_json::Value) -> Result<Option<String>> {
    let Some(session) = response["session_id"].as_u64() else {
        return Ok(None);
    };
    if session < id {
        return Ok(None);
    }
    ensure!(
        session == id,
        "Another dictation finished first. Please try again."
    );
    ensure!(
        response["error"].is_null(),
        "Transcription failed. Check Superwhisper or type instead."
    );
    let text = response["text"]
        .as_str()
        .context("Superwhisper didn't return a transcript.")?
        .trim();
    ensure!(
        !text.is_empty(),
        "Couldn't hear anything. Try again or type below."
    );
    Ok(Some(text.to_owned()))
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn reads_only_a_transcript() {
        use serde_json::json;
        let result = json!({"session_id":2,"text":" Eggs "});
        assert_eq!(transcript(2, &result).unwrap().as_deref(), Some("Eggs"));
        assert!(transcript(3, &result).unwrap().is_none());
        assert!(transcript(1, &result).is_err());
        assert!(transcript(2, &json!({"session_id":2,"error":"No audio"})).is_err());
    }
}
