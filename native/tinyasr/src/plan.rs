//! Which language each part of a recording is in.

/// Samples per second of everything here.
pub const SAMPLE_RATE: usize = 16_000;

/// Quiet between two padded stretches of speech that makes a pause worth
/// listening for a new language after. tinylid pads each stretch by 200 ms on
/// both sides, so this is 0.6 s of silence in the recording.
const PAUSE: usize = SAMPLE_RATE / 5;

/// A stretch shorter than this is heard together with what follows it: under
/// 1.5 s the detector is right nine times in ten, and sure far less often.
const SHORTEST: usize = SAMPLE_RATE * 3 / 2;

/// Under this probability the detector's answer is not used at all.
const LAST_RESORT: f32 = 0.4;

/// A language heard in some audio, and how sure the detector is of it among the
/// candidates.
#[derive(Clone, Debug, PartialEq)]
pub struct Heard {
    /// Place among the candidates.
    pub language: usize,
    pub probability: f32,
}

/// One run of speech in one language: samples `start..end` of the recording.
#[derive(Clone, Debug, PartialEq)]
pub struct Part {
    pub start: usize,
    pub end: usize,
    /// Place among the candidates.
    pub language: usize,
}

/// How sure the detector has to be after `samples` of speech, from TinyASR's
/// own integration guide: 0.85 at one second, 0.75 at two, 0.6 from five on.
pub fn sure_enough(samples: usize) -> f32 {
    let seconds = samples as f32 / SAMPLE_RATE as f32;
    match seconds {
        s if s <= 1.0 => 0.85,
        s if s <= 2.0 => 0.85 - 0.10 * (s - 1.0),
        s if s < 5.0 => 0.75 - 0.05 * (s - 2.0),
        _ => 0.6,
    }
}

/// Joins `speech` (sample ranges, in order) into stretches with a pause between
/// them, each long enough to hear a language in. A short one at the very end
/// joins the one before it.
pub fn stretches(speech: &[(usize, usize)]) -> Vec<(usize, usize)> {
    let mut out: Vec<(usize, usize)> = Vec::new();
    for &(start, end) in speech {
        match out.last_mut() {
            Some(last) if start < last.1 + PAUSE || last.1 - last.0 < SHORTEST => last.1 = end,
            _ => out.push((start, end)),
        }
    }
    if out.len() > 1 && out.last().is_some_and(|last| last.1 - last.0 < SHORTEST) {
        let end = out.pop().map_or(0, |last| last.1);
        if let Some(last) = out.last_mut() {
            last.1 = end;
        }
    }
    out
}

/// The language of each stretch, joined where neighbours agree, covering the
/// whole of `length` samples: cuts fall in the middle of the pauses.
///
/// `hear` answers for a range of samples. A stretch the detector is not sure of
/// takes the language of the one before it; before any is sure, that is
/// `previous` (what the last dictation was in), then the best guess for the
/// whole recording, then the first candidate.
pub fn parts(
    length: usize,
    speech: &[(usize, usize)],
    previous: Option<usize>,
    mut hear: impl FnMut(usize, usize) -> Option<Heard>,
) -> Vec<Part> {
    let stretches = stretches(speech);
    let answers: Vec<Option<Heard>> = stretches.iter().map(|&(s, e)| hear(s, e)).collect();
    let sure = |k: usize| {
        let (start, end) = stretches[k];
        answers[k]
            .as_ref()
            .filter(|heard| heard.probability >= sure_enough(end - start))
            .map(|heard| heard.language)
    };

    // What an unsure opening is taken to be in. The first sure stretch comes
    // before any guess: someone who pauses after one word and then speaks
    // Spanish for a minute most likely said that word in Spanish.
    let opening = (0..stretches.len())
        .find_map(sure)
        .or(previous)
        .unwrap_or_else(|| {
            let whole = match answers.as_slice() {
                [only] => only.clone(),
                _ => hear(0, length),
            };
            whole
                .filter(|heard| heard.probability >= LAST_RESORT)
                .map_or(0, |heard| heard.language)
        });

    let mut parts: Vec<Part> = Vec::new();
    let mut language = opening;
    for (k, &(start, end)) in stretches.iter().enumerate() {
        language = sure(k).unwrap_or(language);
        match parts.last_mut() {
            Some(last) if last.language == language => last.end = end,
            _ => parts.push(Part {
                start,
                end,
                language,
            }),
        }
    }
    if parts.is_empty() {
        parts.push(Part {
            start: 0,
            end: length,
            language: opening,
        });
    }

    // The quiet around the speech belongs to the decode too: its first and last
    // sounds are softer than the detector hears.
    for k in 1..parts.len() {
        let cut = (parts[k - 1].end + parts[k].start) / 2;
        parts[k - 1].end = cut;
        parts[k].start = cut;
    }
    if let Some(first) = parts.first_mut() {
        first.start = 0;
    }
    if let Some(last) = parts.last_mut() {
        last.end = length;
    }
    parts
}

#[cfg(test)]
mod tests {
    use super::*;

    const S: usize = SAMPLE_RATE;

    fn heard(language: usize, probability: f32) -> Option<Heard> {
        Some(Heard {
            language,
            probability,
        })
    }

    #[test]
    fn needs_more_certainty_from_less_speech() {
        assert_eq!(sure_enough(S / 2), 0.85);
        assert!((sure_enough(S * 3 / 2) - 0.80).abs() < 1e-5);
        assert!((sure_enough(2 * S) - 0.75).abs() < 1e-5);
        assert!((sure_enough(4 * S) - 0.65).abs() < 1e-5);
        assert_eq!(sure_enough(30 * S), 0.6);
    }

    #[test]
    fn a_short_gap_is_not_a_pause() {
        assert_eq!(
            stretches(&[(0, 2 * S), (2 * S + PAUSE - 1, 4 * S)]),
            [(0, 4 * S)]
        );
        assert_eq!(
            stretches(&[(0, 2 * S), (2 * S + PAUSE, 4 * S)]),
            [(0, 2 * S), (2 * S + PAUSE, 4 * S)]
        );
    }

    #[test]
    fn a_short_stretch_joins_its_neighbour() {
        assert_eq!(stretches(&[(0, S), (3 * S, 6 * S)]), [(0, 6 * S)]);
        assert_eq!(stretches(&[(0, 3 * S), (5 * S, 6 * S)]), [(0, 6 * S)]);
        assert_eq!(stretches(&[(0, S / 2)]), [(0, S / 2)]);
        assert!(stretches(&[]).is_empty());
    }

    #[test]
    fn one_language_is_decoded_whole() {
        let parts = parts(10 * S, &[(S, 4 * S), (6 * S, 9 * S)], None, |_, _| {
            heard(1, 0.99)
        });
        assert_eq!(
            parts,
            [Part {
                start: 0,
                end: 10 * S,
                language: 1
            }]
        );
    }

    #[test]
    fn a_change_of_language_cuts_in_the_pause() {
        let parts = parts(10 * S, &[(S, 4 * S), (6 * S, 9 * S)], None, |start, _| {
            heard(if start < 5 * S { 0 } else { 1 }, 0.99)
        });
        assert_eq!(
            parts,
            [
                Part {
                    start: 0,
                    end: 5 * S,
                    language: 0
                },
                Part {
                    start: 5 * S,
                    end: 10 * S,
                    language: 1
                }
            ]
        );
    }

    #[test]
    fn an_unsure_stretch_keeps_the_language_before_it() {
        let speech = [(0, 3 * S), (4 * S, 6 * S), (7 * S, 10 * S)];
        let parts = parts(10 * S, &speech, None, |start, _| {
            if start == 4 * S {
                heard(0, 0.5)
            } else {
                heard(1, 0.9)
            }
        });
        assert_eq!(
            parts,
            [Part {
                start: 0,
                end: 10 * S,
                language: 1
            }]
        );
    }

    #[test]
    fn an_unsure_opening_takes_the_first_sure_language() {
        let parts = parts(
            10 * S,
            &[(0, 2 * S), (4 * S, 10 * S)],
            Some(0),
            |start, _| {
                if start == 0 {
                    heard(0, 0.5)
                } else {
                    heard(2, 0.95)
                }
            },
        );
        assert_eq!(
            parts,
            [Part {
                start: 0,
                end: 10 * S,
                language: 2
            }]
        );
    }

    #[test]
    fn nothing_sure_falls_back_to_the_last_dictation_then_the_best_guess() {
        let speech = [(0, S)];
        let whole = |language| {
            [Part {
                start: 0,
                end: 2 * S,
                language,
            }]
        };
        assert_eq!(
            parts(2 * S, &speech, Some(2), |_, _| heard(1, 0.7)),
            whole(2)
        );
        assert_eq!(parts(2 * S, &speech, None, |_, _| heard(1, 0.7)), whole(1));
        assert_eq!(parts(2 * S, &speech, None, |_, _| heard(1, 0.3)), whole(0));
        assert_eq!(parts(2 * S, &[], None, |_, _| None), whole(0));
    }
}
