//! vocaphone's layer over Telegram's TinyASR, shared by the Android and iOS
//! apps so that both decide the same language for the same recording.
//!
//! TinyASR recognizes in exactly one language per recognition, and a model file
//! holds one to a few. What this adds is the choice: [`plan`] splits a stretch
//! of audio at its pauses, hears the language of each part with tinylid, and
//! [`Engine::decode`] recognizes each run of one language as a whole. Speech in
//! a single language is therefore decoded exactly as TinyASR would decode it
//! alone; only a change of language makes a cut.

pub mod engine;
mod ffi;
pub mod plan;

pub use engine::{Decoded, Engine};
