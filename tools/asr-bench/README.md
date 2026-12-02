# ASR accuracy benchmark

Word error rate (WER) for the pinned on-device models on real speech, through
each app's own decode path. `just ios model-test` and `just android model-test`
decode synthesized speech and catch a broken decoder. This measures whether a
change made dictation more or less accurate.

```bash
just ios accuracy parakeet-tdt-ctc-110m-en                  # every set, both paths
just ios accuracy openai_whisper-small_216MB mytag "librispeech-long" "file" 10
just android accuracy small-q8_0 crop-off "librispeech-clean librispeech-other" off

# Names and jargon, decoded with the custom vocabulary a user would have entered
just ios accuracy qwen3-asr-0.6b vocab "vocab-en"
just android accuracy small-q8_0 vocab "vocab-en"

# Full stops and capitals at thinking pauses, and on LibriSpeech-PC
just ios accuracy parakeet-unified-0.6b-en punct "pauses-en librispeech-clean"
just android accuracy small-q8_0 punct "pauses-en librispeech-clean"

# Ordinary speech from a user with a long vocabulary: every LibriSpeech clip
# decoded with all 56 vocab-en terms (the last argument; iOS only)
just ios accuracy parakeet-unified-0.6b-en all56 "librispeech-clean librispeech-other" "file streamed" "" balanced vocab-en

# The same sentences with no vocabulary, then with the text around the cursor
just ios accuracy qwen3-asr-0.6b ctx-none "vocab-en" "file streamed" "" fast "" "" none
just ios accuracy qwen3-asr-0.6b ctx-context "vocab-en" "file streamed" "" fast "" "" context
just android accuracy small-q8_0 ctx-context "vocab-en" model fast "" "" context

# Score again, compare two runs, or read the worst clips
uv run --with-requirements tools/asr-bench/requirements.txt python tools/asr-bench/score.py --tag baseline --compare mytag
uv run --with-requirements tools/asr-bench/requirements.txt python tools/asr-bench/score.py --tag baseline \
    --worst parakeet-tdt-ctc-110m-en librispeech-long file
```

Not a CI gate. A run takes minutes for Parakeet 110M and longer for Whisper in
the simulator. The simulator and the host JVM run on the Mac's CPU, so the
real-time factor (RTF) column says nothing about a phone. WER does carry over.

## Sets

`prepare.py` downloads the public test sets into `~/.cache/vocaphone/asr-bench`
(override with `VOCA_ASR_BENCH_DIR`), checks each archive's SHA-256, and writes
an evenly spread, deterministic subset as the 16 kHz mono float WAV the apps
capture. The recipes run it when a set is missing. Nothing is checked in:
AGENTS.md keeps recordings and transcripts out of the repository.

| Set | Clips | Source | Measures |
| --- | --- | --- | --- |
| `librispeech-clean` | 200 | LibriSpeech test-clean (CC BY 4.0) | Read English, quiet |
| `librispeech-other` | 200 | LibriSpeech test-other | Read English, harder speakers |
| `librispeech-long` | 24, 45–90 s | Consecutive utterances of one chapter, half clean, half other | Windowing and chunk seams |
| `fleurs-hi` | 200 | FLEURS Hindi test (CC BY 4.0) | Hindi in Devanagari |
| `fleurs-de`, `fleurs-es`, `fleurs-fr`, `fleurs-ru` | 200 each | FLEURS German, Latin American Spanish, French and Russian test | The languages the multilingual Parakeet, Canary and GigaAM cover. Not in the recipes' default sets: name them, e.g. `just ios accuracy parakeet-tdt-0.6b-ultra mytag "fleurs-de fleurs-es fleurs-fr fleurs-ru"` |
| `vocab-en` | 50, 3.5–6 s | [`vocab_en.json`](vocab_en.json), spoken by macOS `say` | Names, product names, code identifiers and jargon, with a custom vocabulary |
| `pauses-en` | 40, 4–9 s | [`pauses_en.json`](pauses_en.json), spoken by macOS `say` with silences | Full stops and capitals written where a speaker paused to think |

The three LibriSpeech sets also carry a punctuated reference, `punctuated`,
from [LibriSpeech-PC](https://openslr.org/145) (OpenSLR 145, CC BY 4.0;
manifests only, no audio), so punctuation can be scored on them. It covers
185 of the 200 clean clips, 193 of the 200 other clips and 17 of the 24 long
ones: LibriSpeech-PC dropped about one utterance in twelve, and a long clip
needs all of its own. `text` is unchanged, so WER is too. Sets built before
this existed get it without rebuilding any audio:

```bash
python3 tools/asr-bench/prepare.py --sets librispeech-pc
```

Read speech has few thinking pauses, so LibriSpeech-PC guards against a
punctuation change making ordinary text worse more than it shows a gain.
`pauses-en` is the set for that: 40 dictation-style passages ("Can you check
the … logs from last night before the meeting?") with 60 silences of 0.8 to
2.0 s, written into the speech with `say`'s `[[slnc]]` command so the voice
keeps the sentence's own intonation across the gap. Thirty fall in the middle
of a clause, sixteen after a comma and fourteen between sentences, and each
clip lists them (`pauses`: the word each follows, its length and kind). The
reference is the passage as the speaker meant it, so a full stop at a
mid-clause pause is a false stop. It is pinned and rebuilt like `vocab-en`
(below), with its own digest and `sets/pauses-en/source.json`. Synthetic speech
pauses more cleanly than a person; read it for the difference a change makes.

`vocab-en` is the one set that exercises custom vocabulary: LibriSpeech and
FLEURS have almost no names or jargon, so they cannot show a vocabulary change
helping. They can show one hurting: the iOS recipe's last argument,
`background`, set to `vocab-en`, decodes every clip that has no vocabulary of
its own with all 56 terms, which is what a user with a long list meets when
they dictate something unrelated to it. Results record it, so a run cannot be
resumed under the other setting. Each sentence ("Ask Siddharth to rotate the PostgreSQL
password and update Tailscale") is spoken by one of six stock English voices
(US, UK, Australian, Irish, Indian, South African), the way a person would say
it: "postgres Q L", "cube control" for `kubectl`. Each clip carries the
vocabulary a user would have entered: the terms it uses and four others from
the same 56-term list, in an order fixed by the clip id. The runners pass that
list to the app as its custom vocabulary, so it reaches the decoder (Whisper's
prompt, Qwen3-ASR's and Parakeet Unified's hotwords) and the finishing funnel
exactly as Settings would. Synthetic speech is cleaner than a person; read the set for the
difference a change makes, not as a phone's accuracy on names.

The last argument of each recipe, `hints`, says what a clip is decoded with:
`vocabulary` (the default) as above; `none`, nothing; or `context`, no
vocabulary but the terms `ContextTerms` takes from a text before the cursor, as
a keyboard dictation would (see [Text around the cursor](../../docs/architecture.md#text-around-the-cursor)).
That text is [`vocab_en_context.json`](vocab_en_context.json): for each
`vocab-en` sentence, an earlier message in the same thread, written the way a
person would (so some terms start a sentence, and `kubectl` and `npm` are not
there at all); for every other set, one unrelated message full of names, which
checks that a busy field costs nothing on speech that uses none of them. The
file is read by the runners directly, so editing it needs no new audio.

`prepare.py` checks `vocab_en.json` (and `pauses_en.json`) against a pinned SHA-256 and records the
macOS version and each clip's audio digest in `sets/vocab-en/source.json`:
`say` voices change between macOS releases, so compare two runs only on the
same audio. After editing a script, update its digest and delete its set.

LibriSpeech is read audiobook speech with no fillers or false starts. It
penalises the speech-repair stage for every correct word it deletes and never
credits it for a real stutter removed. Read the raw and finished columns with
that in mind.

## Paths

| Path | iOS | Android |
| --- | --- | --- |
| `file` | A finished recording: levelled, then Whisper's VAD windows or sherpa's silence chunks | whisper.cpp on the levelled recording |
| `streamed` | A dictation fed 100 ms at a time to the incremental session, then finished as `RecordingCoordinator` does | — |

Android models appear as `android-<id>` in the tables.

## Scoring

`score.py` scores `raw` (the model's text) and `finished` (what the keyboard
types after repair, digits and styling). English uses the Whisper English
normaliser, as the Open ASR Leaderboard does, so casing, punctuation and
spelled-out numbers are not errors. Hindi keeps its vowel signs, which
Whisper's basic normaliser strips, and also reports character error rate
(CER).

Each record also carries `unsure`: the words the engine decoded below 0.6
probability every time it heard them, which finishing uses to decide whether
ordinary words may be a misheard custom word, or `null` for an engine that
reports no confidence (see `RecognitionConfidence`).

To check that custom-word correction leaves ordinary speech alone, give a run
a control vocabulary. Clips without a vocabulary of their own are then also
finished with it, as `finishedVocabulary`, from the same decode, and `score.py`
prints the WER with and without it and how many clips it changed:

```bash
python3 -c 'import json; print("\n".join(t["term"] for t in json.load(open("tools/asr-bench/vocab_en.json"))["terms"]))' \
    > ~/.cache/vocaphone/asr-bench/vocab-en-terms.txt
just ios accuracy parakeet-unified-0.6b-en control "librispeech-clean librispeech-other" file 50 \
    balanced ~/.cache/vocaphone/asr-bench/vocab-en-terms.txt
just android accuracy small-q8_0 control "librispeech-clean librispeech-other" model balanced 50 \
    ~/.cache/vocaphone/asr-bench/vocab-en-terms.txt
```

Clips with a punctuated reference (`pauses-en`, `vocab-en`, and the
LibriSpeech clips LibriSpeech-PC covers) get a second table, **punctuation and
capitals**, each cell raw / finished, from [`formatting.py`](formatting.py), a
port of VocaMac's `TranscriptScoring.formatting`. Both texts are split into
words with the mark after each, aligned by minimum edit distance, and only the
words both share are scored, so a misheard word is not also a punctuation
error:

| Column | Counts |
| --- | --- |
| Words | Words the hypothesis shares with the reference: what every other column is out of |
| Mark P / R / F1 | The mark after each word (`. , ? ! : ;`); a mark agrees only when it is the same mark |
| Capital F1 | A capital first letter |
| False stops | A `.` where the reference has no mark or a comma: a pause written as a sentence end ("call her. But") |
| Missed stops | A `.` in the reference written as nothing or a comma: two sentences run together |
| Wrong capitals | A capital on a word the reference writes in lowercase |
| Missed capitals | A lowercase word the reference capitalizes: a sentence start, a name or "I" |

`pauses-en` adds a third table, **sentence ends written at a pause**: of
the mid-clause and the after-comma pauses whose word came through, how many
the text ended with `.`, `?` or `!`. A pause between sentences already ends
one, so it is not counted.

The runners finish text in the Casual style, which leaves off a dictation's
last full stop, so finished missed stops include one for nearly every clip
that ends in a stop, by design. Compare finished with finished. `--compare`
adds a finished-text punctuation table on the shared clips. WER is still
scored against `text` with the normaliser, so these columns never move it.

`vocab-en` adds **term accuracy**: of every use of a vocabulary term in the
reference, the share the text spells exactly, case and all. "Postgres QL",
"postgresql" and "Tail scale" are misses. WER barely moves when one word in
twelve is a name, and its normaliser forgives the casing that makes "GitHub"
right, so term accuracy is the column to read for vocabulary work. `--worst`
lists the terms each clip missed.

| File | What it is |
| --- | --- |
| `prepare.py` | Downloads and builds the sets. Standard library and `ffmpeg`; `say` for `vocab-en` and `pauses-en` |
| `vocab_en.json` | The `vocab-en` sentences and the 56-term vocabulary |
| `pauses_en.json` | The `pauses-en` passages, `{seconds}` marking each silence |
| `vocab_en_context.json` | The text around the cursor for `hints=context` |
| `vocab.py` | Term matching shared by `prepare.py` and `score.py` |
| `score.py` | WER / CER / term accuracy tables, punctuation and capitals, run comparison, worst clips |
| `formatting.py` | Punctuation and capital scores (standard library) |
| `test_*.py` | Offline unit tests: `python3 -m unittest discover -s tools/asr-bench -p 'test_*.py'` |
| `requirements.txt` | `jiwer` and `whisper-normalizer`, pinned |
| `ios/VocaPhoneTests/AccuracyBenchmarkTests.swift` | Decodes on iOS; skipped unless `just ios accuracy` sets it up |
| `android/.../local/WhisperAccuracyBenchmarkTest.kt` | Decodes on Android; skipped unless `just android accuracy` sets it up |

Baseline numbers live in [docs/local-model-review.md](../../docs/local-model-review.md).
