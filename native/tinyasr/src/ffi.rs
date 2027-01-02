//! The C interface both apps call; see `include/vocaphone_tinyasr.h`.

use std::ffi::{CStr, c_char};
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::path::Path;
use std::ptr;

use crate::Engine;

/// What a decode gave back, owning the strings its accessors point into.
pub struct Transcript {
    text: Vec<u8>,
    language: Vec<u8>,
}

/// Runs `body`, turning a panic inside the library into an error: it must not
/// unwind into C.
fn guarded<T>(body: impl FnOnce() -> Result<T, String>) -> Result<T, String> {
    catch_unwind(AssertUnwindSafe(body)).unwrap_or_else(|_| Err("TinyASR panicked".into()))
}

/// Copies `message` into a caller's buffer, cut to fit and ended with a NUL.
///
/// # Safety
/// `buffer` is NULL or has room for `length` bytes.
unsafe fn report(message: &str, buffer: *mut c_char, length: usize) {
    if buffer.is_null() || length == 0 {
        return;
    }
    let mut end = message.len().min(length - 1);
    while !message.is_char_boundary(end) {
        end -= 1;
    }
    unsafe {
        ptr::copy_nonoverlapping(message.as_ptr(), buffer.cast::<u8>(), end);
        *buffer.add(end) = 0;
    }
}

/// # Safety
/// `text` is NULL or a NUL-terminated string that outlives the result.
unsafe fn string<'a>(text: *const c_char) -> Option<&'a str> {
    if text.is_null() {
        return None;
    }
    unsafe { CStr::from_ptr(text) }
        .to_str()
        .ok()
        .filter(|text| !text.is_empty())
}

fn terminated(text: String) -> Vec<u8> {
    let mut bytes: Vec<u8> = text
        .into_bytes()
        .into_iter()
        .filter(|byte| *byte != 0)
        .collect();
    bytes.push(0);
    bytes
}

/// # Safety
/// The strings are NULL or NUL-terminated; `error` is NULL or has room for
/// `error_length` bytes.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn vocaphone_tinyasr_create(
    model: *const c_char,
    vad: *const c_char,
    detector: *const c_char,
    threads: i32,
    error: *mut c_char,
    error_length: usize,
) -> *mut Engine {
    let (model, vad, detector) = unsafe { (string(model), string(vad), string(detector)) };
    let loaded = guarded(|| {
        let (Some(model), Some(vad)) = (model, vad) else {
            return Err("no model path given".into());
        };
        let threads = usize::try_from(threads).unwrap_or(1).max(1);
        Engine::load(
            Path::new(model),
            Path::new(vad),
            detector.map(Path::new),
            threads,
        )
    });
    match loaded {
        Ok(engine) => Box::into_raw(Box::new(engine)),
        Err(message) => {
            unsafe { report(&message, error, error_length) };
            ptr::null_mut()
        }
    }
}

/// # Safety
/// `engine` came from [`vocaphone_tinyasr_create`] and is not used afterwards.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn vocaphone_tinyasr_destroy(engine: *mut Engine) {
    if !engine.is_null() {
        drop(unsafe { Box::from_raw(engine) });
    }
}

/// # Safety
/// `engine` is a live engine, `samples` has `count` floats, `languages` is NULL
/// or NUL-terminated, and `error` is NULL or has room for `error_length` bytes.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn vocaphone_tinyasr_decode(
    engine: *const Engine,
    samples: *const f32,
    count: usize,
    languages: *const c_char,
    error: *mut c_char,
    error_length: usize,
) -> *mut Transcript {
    let decoded = unsafe {
        match (engine.as_ref(), samples.is_null() || count == 0) {
            (Some(engine), false) => {
                let audio = std::slice::from_raw_parts(samples, count);
                let languages: Vec<&str> = string(languages)
                    .unwrap_or_default()
                    .split(',')
                    .map(str::trim)
                    .filter(|code| !code.is_empty())
                    .collect();
                guarded(|| engine.decode(audio, &languages))
            }
            _ => Err("no audio, or no engine".into()),
        }
    };
    match decoded {
        Ok(decoded) => Box::into_raw(Box::new(Transcript {
            text: terminated(decoded.text),
            language: terminated(decoded.language),
        })),
        Err(message) => {
            unsafe { report(&message, error, error_length) };
            ptr::null_mut()
        }
    }
}

/// # Safety
/// `transcript` is a live transcript.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn vocaphone_tinyasr_text(transcript: *const Transcript) -> *const c_char {
    unsafe { transcript.as_ref() }.map_or(c"".as_ptr(), |found| found.text.as_ptr().cast())
}

/// # Safety
/// `transcript` is a live transcript.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn vocaphone_tinyasr_language(
    transcript: *const Transcript,
) -> *const c_char {
    unsafe { transcript.as_ref() }.map_or(c"".as_ptr(), |found| found.language.as_ptr().cast())
}

/// # Safety
/// `transcript` came from [`vocaphone_tinyasr_decode`] and is not used
/// afterwards.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn vocaphone_tinyasr_transcript_free(transcript: *mut Transcript) {
    if !transcript.is_null() {
        drop(unsafe { Box::from_raw(transcript) });
    }
}
