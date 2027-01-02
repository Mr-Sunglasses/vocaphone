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

/// With less than this for all the candidates together, the speech is most
/// likely in none of them and the detector's answer is not used at all. Asking
/// for half already cost nine of 160 two-second clips that were in one of them.
const LAST_RESORT: f32 = 0.4;

/// How likely each candidate is the language of some audio.
#[derive(Clone, Debug, PartialEq)]
pub struct Heard {
    /// By place among the candidates. What is missing to 1 is other languages'.
    pub shares: Vec<f32>,
}

impl Heard {
    /// The likeliest, and the first of two as likely.
    pub fn best(&self) -> usize {
        (0..self.shares.len())
            .rev()
            .max_by(|&a, &b| self.shares[a].total_cmp(&self.shares[b]))
            .unwrap_or(0)
    }

    /// The likeliest, when it is likely enough after `samples` of speech.
    pub fn sure(&self, samples: usize) -> Option<usize> {
        let best = self.best();
        (self.shares.get(best)? >= &sure_enough(samples)).then_some(best)
    }

    /// The likeliest, when it is likely enough against `current` alone. Croatian
    /// is often half Serbian to the detector: too close to be sure of either,
    /// and no reason to stay in Bulgarian.
    fn instead_of(&self, current: usize, samples: usize) -> Option<usize> {
        let best = self.best();
        let (new, old) = (self.shares.get(best)?, self.shares.get(current)?);
        (self.in_one_of_them() && new / (new + old) >= sure_enough(samples)).then_some(best)
    }

    fn in_one_of_them(&self) -> bool {
        self.shares.iter().sum::<f32>() >= LAST_RESORT
    }
}

/// Speech between two pauses: samples `start..end` of the recording.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Stretch {
    pub start: usize,
    pub end: usize,
    /// How many of them are speech, with the 200 ms the detector pads each run
    /// by on both sides. It hears nothing else, so it is this that says how far
    /// to trust it, not how long the stretch lasts. `SHORTEST` and `sure_enough`
    /// were measured against this padded length.
    pub speech: usize,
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
/// them, each with enough speech to hear a language in. A short one at the very
/// end joins the one before it.
pub fn stretches(speech: &[(usize, usize)]) -> Vec<Stretch> {
    let mut out: Vec<Stretch> = Vec::new();
    for &(start, end) in speech {
        match out.last_mut() {
            Some(last) if start < last.end + PAUSE || last.speech < SHORTEST => {
                last.end = end;
                last.speech += end - start;
            }
            _ => out.push(Stretch {
                start,
                end,
                speech: end - start,
            }),
        }
    }
    if let [.., before, last] = out.as_mut_slice()
        && last.speech < SHORTEST
    {
        before.end = last.end;
        before.speech += last.speech;
        out.pop();
    }
    out
}

/// The language of each stretch, joined where neighbours agree, covering the
/// whole of `length` samples: cuts fall in the middle of the pauses.
///
/// `hear` answers for a stretch of the recording. A stretch stays in the language
/// of the one before it unless the detector is sure it is in another rather than
/// that one. Before any is sure, that is `previous` (what the last dictation was
/// in), then the best guess for the whole recording, then the first candidate.
pub fn parts(
    length: usize,
    speech: &[(usize, usize)],
    previous: Option<usize>,
    mut hear: impl FnMut(&Stretch) -> Option<Heard>,
) -> Vec<Part> {
    let stretches = stretches(speech);
    let answers: Vec<Option<Heard>> = stretches.iter().map(&mut hear).collect();
    let sure = |k: usize| {
        answers[k]
            .as_ref()
            .and_then(|heard| heard.sure(stretches[k].speech))
    };

    // What an unsure opening is taken to be in. The first sure stretch comes
    // before any guess: someone who pauses after one word and then speaks
    // Spanish for a minute most likely said that word in Spanish.
    let opening = (0..stretches.len())
        .find_map(sure)
        .or(previous)
        .unwrap_or_else(|| {
            let whole = match answers.as_slice() {
                // Nothing the detector takes for speech: it would say the same
                // of the whole recording.
                [] => None,
                [only] => only.clone(),
                _ => hear(&Stretch {
                    start: 0,
                    end: length,
                    speech: stretches.iter().map(|stretch| stretch.speech).sum(),
                }),
            };
            whole
                .filter(Heard::in_one_of_them)
                .map_or(0, |heard| heard.best())
        });

    let mut parts: Vec<Part> = Vec::new();
    let mut language = opening;
    for (k, &Stretch { start, end, speech }) in stretches.iter().enumerate() {
        language = answers[k]
            .as_ref()
            .and_then(|heard| heard.instead_of(language, speech))
            .unwrap_or(language);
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

    /// `language` at `probability`, and the rest spread over the other two.
    fn heard(language: usize, probability: f32) -> Option<Heard> {
        let mut shares = vec![(1.0 - probability) / 2.0; 3];
        shares[language] = probability;
        Some(Heard { shares })
    }

    fn whole(samples: usize, language: usize) -> [Part; 1] {
        [Part {
            start: 0,
            end: samples,
            language,
        }]
    }

    #[test]
    fn two_close_languages_do_not_keep_a_third() {
        let speech = [(0, 6 * S)];
        let torn = |shares: [f32; 3]| {
            parts(6 * S, &speech, Some(2), |_| {
                Some(Heard {
                    shares: shares.to_vec(),
                })
            })
        };
        // Croatian or Serbian, but not the Bulgarian of the last dictation.
        assert_eq!(torn([0.48, 0.45, 0.02]), whole(6 * S, 0));
        // The last dictation's language is one of the two: nothing says it changed.
        assert_eq!(torn([0.48, 0.02, 0.45]), whole(6 * S, 2));
        // None of the three.
        assert_eq!(torn([0.2, 0.05, 0.01]), whole(6 * S, 2));
    }

    #[test]
    fn needs_more_certainty_from_less_speech() {
        assert_eq!(sure_enough(S / 2), 0.85);
        assert!((sure_enough(S * 3 / 2) - 0.80).abs() < 1e-5);
        assert!((sure_enough(2 * S) - 0.75).abs() < 1e-5);
        assert!((sure_enough(4 * S) - 0.65).abs() < 1e-5);
        assert_eq!(sure_enough(30 * S), 0.6);
    }

    /// Each stretch as (start, end, speech).
    fn joined(speech: &[(usize, usize)]) -> Vec<(usize, usize, usize)> {
        stretches(speech)
            .into_iter()
            .map(|stretch| (stretch.start, stretch.end, stretch.speech))
            .collect()
    }

    #[test]
    fn a_short_gap_is_not_a_pause() {
        assert_eq!(
            joined(&[(0, 2 * S), (2 * S + PAUSE - 1, 4 * S)]),
            [(0, 4 * S, 4 * S - PAUSE + 1)]
        );
        assert_eq!(
            joined(&[(0, 2 * S), (2 * S + PAUSE, 4 * S)]),
            [(0, 2 * S, 2 * S), (2 * S + PAUSE, 4 * S, 2 * S - PAUSE)]
        );
    }

    #[test]
    fn a_short_stretch_joins_its_neighbour() {
        assert_eq!(joined(&[(0, S), (3 * S, 6 * S)]), [(0, 6 * S, 4 * S)]);
        assert_eq!(joined(&[(0, 3 * S), (5 * S, 6 * S)]), [(0, 6 * S, 4 * S)]);
        assert_eq!(joined(&[(0, S / 2)]), [(0, S / 2, S / 2)]);
        assert!(stretches(&[]).is_empty());
    }

    #[test]
    fn silence_between_short_phrases_adds_no_certainty() {
        // Two seconds of speech around five of quiet: 0.7 is enough for seven
        // seconds of speech, not for two.
        let speech = [(0, S), (6 * S, 7 * S), (8 * S, 12 * S)];
        let language = |probability| {
            parts(12 * S, &speech, None, |stretch| {
                let second = if stretch.start == 0 { probability } else { 0.1 };
                Some(Heard {
                    shares: vec![1.0 - second, second],
                })
            })[0]
                .language
        };
        assert_eq!(language(0.7), 0);
        assert_eq!(language(0.8), 1);
    }

    #[test]
    fn one_language_is_decoded_whole() {
        let parts = parts(10 * S, &[(S, 4 * S), (6 * S, 9 * S)], None, |_| {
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
        let parts = parts(10 * S, &[(S, 4 * S), (6 * S, 9 * S)], None, |stretch| {
            heard(if stretch.start < 5 * S { 0 } else { 1 }, 0.99)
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
        let parts = parts(10 * S, &speech, None, |stretch| {
            if stretch.start == 4 * S {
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
        let parts = parts(10 * S, &[(0, 2 * S), (4 * S, 10 * S)], Some(0), |stretch| {
            if stretch.start == 0 {
                heard(0, 0.5)
            } else {
                heard(2, 0.95)
            }
        });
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
        let whole = |language| whole(2 * S, language);
        assert_eq!(parts(2 * S, &speech, Some(2), |_| heard(1, 0.6)), whole(2));
        assert_eq!(parts(2 * S, &speech, None, |_| heard(1, 0.7)), whole(1));
        let none_of_them = Heard {
            shares: vec![0.0, 0.3, 0.0],
        };
        assert_eq!(
            parts(2 * S, &speech, None, |_| Some(none_of_them.clone())),
            whole(0)
        );
        assert_eq!(parts(2 * S, &[], None, |_| None), whole(0));
    }
}
