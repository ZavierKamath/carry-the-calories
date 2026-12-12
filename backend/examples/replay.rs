use backend::utils::{build_model, transcribe};

// Replay mono 16 kHz signed little-endian PCM, without a microphone or database.
fn main() {
    let mut model = build_model();
    for path in std::env::args().skip(1) {
        let audio = std::fs::read(&path).unwrap();
        let seconds: usize = std::env::var("CHUNK_SECONDS")
            .ok()
            .and_then(|s| s.parse().ok())
            .unwrap_or(0);
        let size = if seconds == 0 {
            audio.len()
        } else {
            seconds * 32000
        };
        for (i, chunk) in audio.chunks(size).enumerate() {
            println!(
                "{path}\t{}\t{}",
                i * seconds,
                transcribe(&mut model, chunk).unwrap()
            );
        }
    }
}
