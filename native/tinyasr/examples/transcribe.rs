//! Transcribes WAV files with the engine the apps use, for measuring a model:
//!
//!     cargo run --release --example transcribe -- <model dir> <languages> <list>
//!
//! The model directory holds one `.tzf`, `silero_vad.onnx` and, for a model with
//! several languages, `tinylid.bin`. `languages` is comma-separated ("-" for all
//! of the model's) and `list` a text file naming one WAV per line: mono, 16 kHz,
//! 16-bit or float. Prints the languages heard, a tab and the text, per file.

use std::path::{Path, PathBuf};
use std::time::Instant;

use vocaphone_tinyasr::Engine;

fn main() {
    let arguments: Vec<String> = std::env::args().skip(1).collect();
    let [directory, languages, list] = arguments.as_slice() else {
        eprintln!("usage: transcribe <model dir> <languages, or -> <list of WAV files>");
        std::process::exit(2);
    };
    let directory = Path::new(directory);
    let model = std::fs::read_dir(directory)
        .expect("model directory")
        .filter_map(|entry| Some(entry.ok()?.path()))
        .find(|path| path.extension().is_some_and(|extension| extension == "tzf"))
        .expect("a .tzf file in the model directory");
    let detector: Option<PathBuf> =
        Some(directory.join("tinylid.bin")).filter(|path| path.is_file());
    // Threads only change the speed, and on a busy machine for the worse.
    let threads = std::env::var("THREADS").map_or(1, |count| count.parse().expect("THREADS"));
    let engine = Engine::load(
        &model,
        &directory.join("silero_vad.onnx"),
        detector.as_deref(),
        threads,
    )
    .unwrap();
    let languages: Vec<&str> = languages
        .split(',')
        .filter(|code| !code.is_empty() && *code != "-")
        .collect();

    let (mut spent, mut spoken) = (0.0, 0.0);
    for file in std::fs::read_to_string(list)
        .expect("list of files")
        .lines()
    {
        let audio = samples(Path::new(file));
        let started = Instant::now();
        let decoded = engine.decode(&audio, &languages).unwrap();
        spent += started.elapsed().as_secs_f64();
        spoken += audio.len() as f64 / 16_000.0;
        println!("{}\t{}", decoded.languages.join("+"), decoded.text);
    }
    eprintln!(
        "{spent:.1} s for {spoken:.1} s of audio ({:.3}x)",
        spent / spoken
    );
}

/// The samples of a mono 16 kHz WAV, 16-bit or 32-bit float.
fn samples(path: &Path) -> Vec<f32> {
    let bytes = std::fs::read(path).unwrap_or_else(|error| panic!("{}: {error}", path.display()));
    let word = |at: usize| u16::from_le_bytes([bytes[at], bytes[at + 1]]);
    let long = |at: usize| u32::from_le_bytes(bytes[at..at + 4].try_into().unwrap()) as usize;
    let (mut at, mut format) = (12, (0, 0));
    while at + 8 <= bytes.len() {
        let (body, size) = (at + 8, long(at + 4));
        match &bytes[at..at + 4] {
            b"fmt " => {
                assert_eq!(
                    (word(body + 2), long(body + 4)),
                    (1, 16_000),
                    "{}",
                    path.display()
                );
                format = (word(body), word(body + 14));
            }
            b"data" => {
                let data = &bytes[body..(body + size).min(bytes.len())];
                return match format {
                    (1, 16) => data
                        .as_chunks()
                        .0
                        .iter()
                        .map(|sample| f32::from(i16::from_le_bytes(*sample)) / 32_768.0)
                        .collect(),
                    (3, 32) => data
                        .as_chunks()
                        .0
                        .iter()
                        .map(|sample| f32::from_le_bytes(*sample))
                        .collect(),
                    other => panic!("{}: unsupported WAV format {other:?}", path.display()),
                };
            }
            _ => {}
        }
        at = body + size + (size & 1);
    }
    panic!("{}: no audio", path.display());
}
