//! A loaded model, its detector, and one decode.

use std::path::Path;
use std::sync::{Mutex, MutexGuard};

use tinyasr::{Models, Transcription, lid};

use crate::plan::{self, Heard, Part, Stretch};

/// Beam width of the decode: TinyASR's own default, the one its accuracy (and
/// ours, in docs/local-model-review.md) was measured at.
const BEAM: usize = 4;

/// The apps hand every model one thread per fast core, up to four. TinyASR's
/// steps are too small for that: one core does a second of speech in under a
/// tenth of one, and its threads wait for each other by spinning.
const MOST_THREADS: usize = 2;

/// What was said, and in which of the languages asked for.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Decoded {
    pub text: String,
    /// The code of the language most of the text is in, as the caller named it.
    /// Empty when nothing was said.
    pub language: String,
    /// Every language heard, in order, for diagnostics and tests.
    pub languages: Vec<String>,
}

impl From<Vec<(&str, String)>> for Decoded {
    /// From each part's language and text, in order.
    fn from(parts: Vec<(&str, String)>) -> Decoded {
        let letters = |language: &str| -> usize {
            parts
                .iter()
                .filter(|(other, _)| *other == language)
                .map(|(_, text)| text.chars().count())
                .sum()
        };
        // Of two languages with as much text, the first spoken.
        let most = parts
            .iter()
            .rev()
            .max_by_key(|(language, _)| letters(language));
        Decoded {
            language: most.map_or(String::new(), |(language, _)| language.to_string()),
            languages: parts
                .iter()
                .map(|(language, _)| language.to_string())
                .collect(),
            text: parts
                .iter()
                .map(|(_, text)| text.as_str())
                .collect::<Vec<_>>()
                .join(" "),
        }
    }
}

pub struct Engine {
    models: Models,
    /// Missing for a model with one language, which needs no detector.
    detector: Option<lid::Model>,
    /// The model's code for the language last heard, for a dictation too short to
    /// tell.
    previous: Mutex<Option<String>>,
}

/// One language the caller allows: its own name for it, and the model's.
struct Candidate<'a> {
    asked: &'a str,
    code: String,
}

impl Engine {
    /// Loads a model (`.tzf`), Silero VAD as TinyASR reads it, and, for a model
    /// with more than one language, tinylid.
    pub fn load(
        model: &Path,
        vad: &Path,
        detector: Option<&Path>,
        threads: usize,
    ) -> Result<Engine, String> {
        let threads = threads.clamp(1, MOST_THREADS);
        let mut models = Models::load_file(model, vad)?;
        models.set_threads(threads);
        let detector = match detector {
            None => None,
            Some(path) => {
                let mut detector = lid::Model::from_file(path)?;
                let vad = std::fs::read(vad).map_err(|error| error.to_string())?;
                detector.set_vad(&vad)?;
                detector.set_threads(threads);
                Some(detector)
            }
        };
        Ok(Engine {
            models,
            detector,
            previous: Mutex::new(None),
        })
    }

    /// The codes of the model's languages, as its file names them.
    pub fn languages(&self) -> Vec<String> {
        self.models.langs().into_iter().map(String::from).collect()
    }

    /// Recognizes mono 16 kHz audio in whichever of `languages` it is spoken in,
    /// listening again after every pause. One language is not detected, only
    /// used; an empty list, or one without any of the model's, allows them all.
    pub fn decode(&self, audio: &[f32], languages: &[&str]) -> Result<Decoded, String> {
        let codes = self.languages();
        let candidates = candidates(&codes, languages);
        let before = self
            .previous()
            .as_ref()
            .and_then(|code| candidates.iter().position(|known| known.code == *code));
        let (parts, certain) = self.parts(audio, &candidates, before);
        let mut last = None;
        let several = parts.len() > 1;

        let mut spoken: Vec<(&str, String)> = Vec::new();
        for part in &parts {
            let candidate = &candidates[part.language];
            let audio = &audio[part.start..part.end];
            let mut said = (candidate.asked, self.recognize(audio, &candidate.code)?);
            // Speech with no words in it is most likely in another language: one
            // of those around it, or else any the user speaks. Nobody else would
            // notice: the rest of the transcript has text, so the app sees
            // nothing missing. It does when this is all there is.
            let mut language = part.language;
            let around = parts.iter().map(|other| other.language);
            let mut tried = vec![part.language];
            for other in around.chain(0..candidates.len()) {
                if !several || !said.1.is_empty() {
                    break;
                }
                if tried.contains(&other) {
                    continue;
                }
                tried.push(other);
                let candidate = &candidates[other];
                language = other;
                said = (candidate.asked, self.recognize(audio, &candidate.code)?);
            }
            // Without words, what the detector heard is all there is to go by.
            last = if said.1.is_empty() {
                Some((part.language, false))
            } else {
                spoken.push(said);
                Some((language, true))
            };
        }
        // The apps hand over a long dictation in windows, so this is also what
        // the next one continues in, and what a retry of an empty one starts in.
        // A mere guess is not worth remembering.
        if let Some((last, written)) = last
            && match written {
                true => certain.of_any || before.is_some_and(|before| before != last),
                false => certain.of_the_last,
            }
        {
            *self.previous() = Some(candidates[last].code.clone());
        }
        Ok(Decoded::from(spoken))
    }

    fn previous(&self) -> MutexGuard<'_, Option<String>> {
        self.previous
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
    }

    /// The parts to decode, and what the detector was certain of.
    fn parts(
        &self,
        audio: &[f32],
        candidates: &[Candidate],
        before: Option<usize>,
    ) -> (Vec<Part>, Certain) {
        let whole = || {
            let part = Part {
                start: 0,
                end: audio.len(),
                language: 0,
            };
            (vec![part], Certain::default())
        };
        let Some(detector) = self.detector.as_ref().filter(|_| candidates.len() > 1) else {
            return whole();
        };
        let Some(speech) = detector.speech_ranges(audio) else {
            return whole();
        };

        let codes: Vec<&str> = candidates
            .iter()
            .map(|candidate| candidate.code.as_str())
            .collect();
        let mut certain = Certain::default();
        let parts = plan::parts(audio.len(), &speech, before, |stretch: &Stretch| {
            let heard = hear(detector, &audio[stretch.start..stretch.end], &codes)?;
            certain.of_the_last = heard.sure(stretch.speech).is_some();
            certain.of_any |= certain.of_the_last;
            Some(heard)
        });
        (parts, certain)
    }

    fn recognize(&self, audio: &[f32], code: &str) -> Result<String, String> {
        let mut recognition = Transcription::new(&self.models, code, BEAM)?;
        recognition.push(audio);
        recognition.finish();
        let mut text = String::new();
        // A sentence at a time, or as much as was said between two pauses.
        for words in &mut recognition {
            for word in words {
                if !word.join && !text.is_empty() {
                    text.push(' ');
                }
                text.push_str(&word.text);
            }
            if matches!(code, "ta" | "te" | "kn" | "ml") {
                text = closing_with_a_stop(text);
            }
        }
        Ok(composing_sara_am(text.trim()))
    }
}

/// Which stretches of a recording the detector was sure of by themselves.
#[derive(Default)]
struct Certain {
    of_any: bool,
    of_the_last: bool,
}

/// How likely each of `codes` is the language of `audio`. What the library's own
/// `detect` does, which only tells the likeliest.
fn hear(detector: &lid::Model, audio: &[f32], codes: &[&str]) -> Option<Heard> {
    let speech = detector.speech(audio).filter(|speech| !speech.is_empty())?;
    let all = detector.predict_parallel(&speech, lid::Mode::Fast);
    let allowed = detector.restrict(&all, codes);
    let base = |code: &str| code.split(['-', '_']).next().map(str::to_lowercase);
    let shares = codes
        .iter()
        .map(|code| {
            detector
                .languages()
                .iter()
                .zip(&allowed)
                .filter(|(known, _)| base(known) == base(code))
                .map(|(_, share)| share)
                .sum()
        })
        .collect();
    Some(Heard { shares })
}

/// Thai's sara am (U+0E33) as the one character a keyboard types. TinyASR writes
/// its two halves, with or without a tone mark between them: they look the same,
/// but no search or dictionary matches them, and Unicode's NFC does not join them.
fn composing_sara_am(text: &str) -> String {
    const NIKHAHIT: char = '\u{0E4D}';
    const SARA_AA: char = '\u{0E32}';
    const SARA_AM: char = '\u{0E33}';
    let mut out = String::with_capacity(text.len());
    let mut rest = text.chars();
    while let Some(letter) = rest.next() {
        if letter == NIKHAHIT {
            let mut after = rest.clone();
            let mut next = after.next();
            let tone = next.filter(|mark| ('\u{0E48}'..='\u{0E4B}').contains(mark));
            if tone.is_some() {
                next = after.next();
            }
            if next == Some(SARA_AA) {
                out.extend(tone);
                out.push(SARA_AM);
                rest = after;
                continue;
            }
        }
        out.push(letter);
    }
    out
}

/// The model for Tamil, Telugu, Kannada and Malayalam ends nearly everything with
/// an apostrophe where the full stop belongs. None of them ends a word with one.
fn closing_with_a_stop(mut text: String) -> String {
    let said = text.trim_end_matches(['\'', '.']).len();
    if text[said..].contains('\'') {
        text.truncate(said);
        if !text.is_empty() && !text.ends_with(['?', '!']) {
            text.push('.');
        }
    }
    text
}

/// Those of `languages` the model has, in the caller's order, or all of the
/// model's when that leaves none. The app says "no" and "zh" where a model file
/// says "no-Bokmål" and "zh-Hans": a code without a subtag takes the first it
/// fits, and no model language is listed twice.
fn candidates<'a>(codes: &'a [String], languages: &[&'a str]) -> Vec<Candidate<'a>> {
    let mut out: Vec<Candidate> = Vec::new();
    for &asked in languages {
        let exact = codes.iter().find(|code| code.eq_ignore_ascii_case(asked));
        let fits = |code: &&String| {
            code.split(['-', '_'])
                .next()
                .is_some_and(|base| base.eq_ignore_ascii_case(asked))
        };
        if let Some(code) = exact.or_else(|| codes.iter().find(fits))
            && !out.iter().any(|candidate| candidate.code == *code)
        {
            out.push(Candidate {
                asked,
                code: code.clone(),
            });
        }
    }
    if out.is_empty() {
        out.extend(codes.iter().map(|code| Candidate {
            asked: code,
            code: code.clone(),
        }));
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    fn resolved(codes: &[&str], languages: &[&str]) -> Vec<(String, String)> {
        let codes: Vec<String> = codes.iter().map(|code| code.to_string()).collect();
        candidates(&codes, languages)
            .into_iter()
            .map(|candidate| (candidate.asked.to_string(), candidate.code))
            .collect()
    }

    fn pairs(expected: &[(&str, &str)]) -> Vec<(String, String)> {
        expected
            .iter()
            .map(|(asked, code)| (asked.to_string(), code.to_string()))
            .collect()
    }

    #[test]
    fn names_the_language_most_of_the_text_is_in() {
        let decoded = Decoded::from(vec![
            ("es", "Hola, buenos días.".to_string()),
            ("en", "Good morning everyone.".to_string()),
            ("es", "Empezamos ahora.".to_string()),
        ]);
        assert_eq!(decoded.language, "es");
        assert_eq!(decoded.languages, ["es", "en", "es"]);
        assert_eq!(
            decoded.text,
            "Hola, buenos días. Good morning everyone. Empezamos ahora."
        );
        assert_eq!(Decoded::from(vec![]), Decoded::default());
    }

    #[test]
    fn writes_thai_sara_am_as_one_character() {
        for (halves, whole) in [
            ("\u{0E17}\u{0E4D}\u{0E32}", "\u{0E17}\u{0E33}"),
            (
                "\u{0E19}\u{0E4D}\u{0E49}\u{0E32}",
                "\u{0E19}\u{0E49}\u{0E33}",
            ),
            // A nikhahit of its own stays.
            ("\u{0E4D}\u{0E49}", "\u{0E4D}\u{0E49}"),
            ("NASA", "NASA"),
        ] {
            assert_eq!(composing_sara_am(halves), whole);
        }
    }

    #[test]
    fn closes_with_a_stop_for_an_apostrophe() {
        for (written, meant) in [
            ("ధన్యవాదాలు'", "ధన్యవాదాలు."),
            ("நன்றி.'.", "நன்றி."),
            ("ನಿಜವೇ?'", "ನಿಜವೇ?"),
            ("നന്ദി.", "നന്ദി."),
            ("നന്ദി", "നന്ദി"),
            ("'", ""),
        ] {
            assert_eq!(closing_with_a_stop(written.to_string()), meant);
        }
    }

    #[test]
    fn keeps_the_callers_languages_and_order() {
        let codes = ["en", "es", "it", "pt"];
        assert_eq!(
            resolved(&codes, &["pt", "de", "en"]),
            pairs(&[("pt", "pt"), ("en", "en")])
        );
        assert_eq!(resolved(&codes, &["es"]), pairs(&[("es", "es")]));
    }

    #[test]
    fn allows_every_language_when_none_fits() {
        let all = pairs(&[("lt", "lt"), ("lv", "lv")]);
        assert_eq!(resolved(&["lt", "lv"], &[]), all);
        assert_eq!(resolved(&["lt", "lv"], &["en"]), all);
    }

    #[test]
    fn a_plain_code_takes_the_first_variant() {
        let codes = ["nl", "no-Bokmål", "no-Nynorsk"];
        assert_eq!(
            resolved(&codes, &["no", "nl"]),
            pairs(&[("no", "no-Bokmål"), ("nl", "nl")])
        );
        assert_eq!(
            resolved(&["zh-Hans", "zh-Hant"], &["zh"]),
            pairs(&[("zh", "zh-Hans")])
        );
        assert_eq!(
            resolved(&codes, &["no-Nynorsk"]),
            pairs(&[("no-Nynorsk", "no-Nynorsk")])
        );
    }
}
