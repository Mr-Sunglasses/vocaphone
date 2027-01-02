# Local model review

Reviewed for PR #229 on 2026-09-19. Catalog size is a product trade-off, not an
accuracy leaderboard: published WER, an export's correctness, phone latency,
working memory, language coverage, and download size are separate evidence.

## Retained and retired models

| Choice | Assessment |
| --- | --- |
| Moonshine v2 Tiny and Base English | Remove both: retired onto Parakeet TDT-CTC 110M English, now the English starter and small English pick. Both Moonshine builds return empty transcripts for inputs of 9.4 s or more under the pinned runtime; the app windows up to 14 s. Even on shorter clips Base is less accurate. |
| Parakeet v2 English and v3 multilingual | Both retired on 2026-12-02: v2 onto Parakeet Unified, v3 onto Parakeet Ultra. See "Model refresh (2026-12-02)". |
| Canary 180M Flash | Keep: compact English/German/Spanish/French recognition plus translation involving English. Published WER does not establish that it beats every regional model. |
| SenseVoice and small Paraformer | Keep: SenseVoice covers five East Asian/English languages; Paraformer remains a smaller Chinese download. The previous export comparison supports the SenseVoice repin, but was not repeated on a phone in this review. |
| Dolphin Small instead of Base as a starter | Reasonable quality-first choice for supported Indic/Asian languages. An aggregate evaluation is not a guaranteed improvement for every language or accent. |
| Parakeet TDT-CTC Japanese and Qwen3-ASR 0.6B | Retired on 2026-12-21: Japanese onto Kanaria, Qwen3-ASR onto Rumble-2-Flash. See "Model wave (2026-12-21)". |
| GigaAM v3 Russian | Retired on 2026-12-02 onto GigaAM v4, the same punctuated RNN-T layout. See "Model refresh (2026-12-02)". |
| Multilingual Whisper rungs | Keep for broad language coverage and custom vocabulary. The 626 MB iOS large-v3-v20240930 export is Turbo despite the directory lacking `turbo`. Android uses whisper.cpp Q8; iOS uses Core ML compressed weights, so Android quantization conclusions do not apply to iOS. |
| Duplicate quantizations, older large variants, English Distil rows | Retirement simplifies choice and reclaims obsolete downloads. Distil's English-only coverage was mislabeled. Its published short-form comparison against full Large v3 is not a benchmark against the retained compressed Turbo export. |
| Android Q5 removal | Q8 has support in the pinned ARM repack implementation that Q5 lacks. This is a reason to retain Q8, not proof of a universal 2.5–2.8× phone speedup. Q5's smaller weights can matter under memory pressure; no matched phone WER/latency/peak-memory experiment was performed here. |

Primary sources: [Sherpa Moonshine exports](https://k2-fsa.github.io/sherpa/onnx/moonshine/index.html),
[NVIDIA Parakeet v3](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3),
[NVIDIA Canary 180M](https://huggingface.co/nvidia/canary-180m-flash),
[Dolphin](https://github.com/DataoceanAI/Dolphin),
[GigaAM v3](https://huggingface.co/ai-sage/GigaAM-v3),
[Distil-Whisper](https://huggingface.co/distil-whisper/distil-large-v3), and the
vendored `android/third_party/whisper.cpp/ggml/src/ggml-cpu/arch/arm/repack.cpp`.

## Real-speech baseline

Measured 2026-10-29 with [`tools/asr-bench`](../tools/asr-bench/README.md)
(`just ios accuracy`, `just android accuracy`) on `main` at `98a7859d`. Word
error rate (WER) in percent, Open ASR Leaderboard English normaliser, on the
text the keyboard types (after repair, digits and styling). iOS models ran in
the simulator, Android whisper.cpp on the Mac through the app's JNI glue. Both
are the Mac's CPU, so no timing is reported. `file` is a finished recording;
`streamed` is a dictation decoded while recording.

| Model | Path | LibriSpeech clean | LibriSpeech other | 45–90 s long-form |
| --- | --- | --- | --- | --- |
| Parakeet 110M (iOS) | file | 3.13 | 6.28 | 4.01 |
| Parakeet 110M (iOS) | streamed | 3.20 | 5.94 | 3.56 |
| Parakeet 0.6B v2 (iOS) | file | 1.79 | 4.20 | 2.15 |
| Parakeet 0.6B v2 (iOS) | streamed | 1.79 | 3.85 | 2.08 |
| Whisper Small (iOS) | file | 3.06 | 7.73 | 3.71 |
| Whisper Small Q8 (Android) | file | 3.73 | 10.63 | — |

200 clips per short set and 24 long clips, except Whisper: 50 clips per short
set and 12 long on iOS, 100 per short set on Android. The long-form column was
measured on a set that came out entirely test-clean: the first version of
`prepare.py` drew from both corpora at once and filled up on test-clean's
chapters. It now takes half from each, so re-measure before comparing a new
long-form number with this column. FLEURS Hindi (50 clips):
Whisper Small 67.3 WER / 36.5 CER on iOS and 85.1 / 66.5 on Android.

What it showed:

- Parakeet 0.6B v2 makes about 45% fewer errors than 110M at every length.
- Streamed and whole-file decodes differ by up to half a point. The 110M int8
  model changes words with small changes in input level ("Nature" and
  "NatTure" at gains 1.5 and 3, no clipping), so this is input sensitivity,
  not a chunking defect.
- The finishing stage deleted words the model heard right: a phrase said
  twice on purpose, and "a hundred and twenty six" typed as "a hundred and 26".
- Android's cropped encoder window costs Whisper Small about a quarter more
  errors on English and most of its Hindi.
- iOS Whisper loses the end of long Hindi windows: 224 tokens run out, and
  WhisperKit 1.1.0 skips the rest of the window.
- Android Whisper Hindi text is decoded per segment, and a character split
  between segments comes out as mojibake.

## Model refresh (2026-12-02)

Three retirements and one addition, chosen by measuring each candidate against
the model it would replace. Every number below is from the exact int8 files the
catalog now pins, decoded with sherpa-onnx 2.0.3 (the version both apps ship)
through its Python wheel on the Mac: greedy search, 14 s windows, the
[`tools/asr-bench`](../tools/asr-bench/README.md) sets and normaliser. That is
not the apps' decode path (no VAD seams, no finishing), so treat the numbers as
a like-for-like comparison between models rather than as in-app WER.

| Model | Set | Clips | WER | CER |
| --- | --- | --- | --- | --- |
| **Parakeet Ultra** | LibriSpeech clean | 200 | **2.12** | 0.78 |
| Parakeet v3 | LibriSpeech clean | 200 | 3.22 | 1.96 |
| **Parakeet Ultra** | LibriSpeech other | 200 | **4.85** | 2.04 |
| Parakeet v3 | LibriSpeech other | 200 | 5.77 | 2.53 |
| **Parakeet Ultra** | 45–90 s long-form | 24 | **10.31** | 8.16 |
| Parakeet v3 | 45–90 s long-form | 24 | 21.13 | 18.77 |
| **Parakeet Ultra** | FLEURS German | 200 | **7.34** | 2.70 |
| Parakeet v3 | FLEURS German | 200 | 10.63 | 4.62 |
| **Parakeet Ultra** | FLEURS Spanish | 200 | **3.37** | 1.37 |
| Parakeet v3 | FLEURS Spanish | 200 | 4.37 | 2.24 |
| **Parakeet Ultra** | FLEURS French | 200 | **6.59** | 2.61 |
| Parakeet v3 | FLEURS French | 200 | 8.30 | 3.80 |
| **Parakeet Ultra** | FLEURS Russian | 200 | **8.05** | 2.37 |
| Parakeet v3 | FLEURS Russian | 200 | 9.03 | 2.83 |
| **GigaAM v4** | FLEURS Russian | 200 | **4.71** | 1.78 |
| GigaAM v3 | FLEURS Russian | 200 | 5.26 | 1.51 |
| **IndicConformer Hindi** | FLEURS Hindi | 200 | **15.46** | 6.29 |
| Omnilingual 300M | FLEURS Hindi | 200 | 36.44 | 16.49 |

Decisions:

- **Parakeet v3 → Parakeet Ultra** (`parakeet-tdt-0.6b-ultra`). Moondream's
  post-training of v3: the same architecture, tokenizer (`tokens.txt` is byte
  for byte v3's), 25 languages, 670 MB and CC-BY-4.0. Fewer errors on all seven
  sets, and half the errors on long-form, where both models lose words at the
  14 s window cuts this harness makes (the apps cut at silences instead).
  Still greedy: v3's beam search dropped clauses with a long hotword list, and
  Ultra has not been measured with one.
- **GigaAM v3 → GigaAM v4** (`giga-am-v4-ru`). The same punctuated RNN-T layout
  and memory, MIT, 15 MB larger. Fewer word errors on FLEURS Russian (4.71
  against 5.26) and on Sber's own nine-set average (5.99 against 9.51), with a
  slightly higher CER here. v4 was also trained on English, so English words
  inside Russian dictation come out in Latin script; it is still listed as
  Russian only.
- **Parakeet v2 → Parakeet Unified.** Already beaten on every in-app set at the
  same size and memory (see "Added: Parakeet Unified" below); it had stayed
  listed for people who had it. Its hotword vocabulary goes with it.
- **Added: IndicConformer Hindi** (`indic-conformer-hi`). AI4Bharat's
  IndicConformer 600M (MIT), the CTC branch with the Hindi vocabulary baked
  into its head so it loads as a plain NeMo CTC model, 676 MB. It is now the
  Hindi pick on both platforms, ahead of Whisper Large v3 Turbo, which was
  never measured on Hindi here; Whisper Small scored 67.3 (iOS) and 85.1
  (Android) on 50 of these clips. Caveats: AI4Bharat may have trained on
  FLEURS, and the model writes no punctuation (the styler restores what it can,
  as for Omnilingual). The int8 export is a community one
  (`Sporer/sherpa-onnx-indic-conformer-600m-ctc-hi-int8`), pinned by revision;
  mirror it under VocaHQ if it ever has to move.

Each retired id moves to its successor on launch, through `RetiredModels.kt`
and `RetiredLocalModels.swift`, and users are asked to download it before they
dictate again (see "Retirement migration" below). The three successors need the
same memory as what they replace.

Considered and not added this time:

- **Arabic** (NVIDIA FastConformer, CC-BY-4.0): only an fp32 export of 458 MB
  exists; it needs a VocaHQ-hosted int8 build first, like Parakeet 110M.
- **Haas-ja v1.0** (Japanese, Apache-2.0, ships a hotword vocabulary): needs a
  sherpa-onnx release after 2.0.3.
- **Nemotron 3.5 ASR Streaming** (Hindi, Arabic, Turkish and more, punctuated):
  needs an online-recognizer path neither app has.
- **FireRedASR2** (Mandarin): 1.23 GB, no punctuation, a new recognizer family.
- **Cohere Transcribe**: best open English WER published, but 2.89 GB int8.
- **Parakeet Redux**: its sherpa export is as large as Ultra and much worse in
  int8.

## Model wave (2026-12-21)

Four models from the December research pass, added on their publishers'
numbers **without** a run through `tools/asr-bench` or a phone. Every figure
below is the model card's, not ours; measure before ranking any of them first.
The runtimes moved first: sherpa-onnx 2.0.4 on both apps, WhisperKit 1.2.0,
whisper.cpp 1.9.6.

| Model | Change | Card evidence | Size |
| --- | --- | --- | --- |
| Kanaria v1.0 (Parakeet Inc, Apache-2.0) | Replaces Parakeet TDT-CTC Japanese (retired onto it); the Japanese starter in place of SenseVoice | asr-ja-bench strict CER 6.19 vs 7.23; CPU RTF 0.016 vs 0.028 on sherpa-onnx | 287 MB vs 656 MB |
| Haas-ja v1.5 (Third Intelligence, Apache-2.0) | New; first in the Japanese accuracy ranking | asr-ja-bench strict CER 5.11; punctuation F1 81.2 vs v1.0's 44.8 | 908 MB |
| Rumble-2-Flash (Reson8, Apache-2.0) | Replaces Qwen3-ASR 0.6B (retired onto it); same family and hotwords path | Open ASR English 6.60 vs 7.07; 45 languages, a superset of Qwen3's | 651 MB vs 987 MB |
| TheWhisper Large v3 Turbo (TheStage AI, CC-BY-4.0) | New row beside stock Turbo on both apps | Open ASR English 5.65 vs 8.75; FLEURS Hindi 8.69 vs 40.79 | 874 MB (Android Q8_0), 661 MB (iOS Core ML) |

Notes:

- **Kanaria** loads as a Zipformer-style transducer: its decoder carries
  sherpa-onnx's `context_size` and `vocab_size` metadata. Its encoder carries no
  `model_type`, so the apps name the type; left empty, sherpa-onnx ends the
  process, and the app with it, as it did in Android 0.2.12 and iOS builds 47
  and 48. Its features (80
  bins, povey window, no dither) are sherpa's defaults. Its card limits a single
  utterance to about 60 s; the apps window long recordings well below that.
- **Haas-ja v1.5** is a community int8 export (`sakurasui/...`; int8 encoder,
  FP32 decoder and joiner). Mirror it under VocaHQ if it moves.
- **Rumble-2-Flash** needs sherpa-onnx 2.0.4: #4395 encodes its control tokens,
  without which automatic language detection answers "language Auto".
- **TheWhisper** comes from community conversions: whisper.cpp Q8_0 by `cstr`
  (unmodified weights, quantized), Core ML for WhisperKit by `enconvo` (6-bit
  encoder, 8-bit decoder, via Argmax's whisperkittools). Its card covers 39
  languages and says nothing about the rest, so stock Turbo stays.
  `local_model_pins.json` entries can now name their own repository and
  revision for this.

Not added, with reasons: the Parakeet Ultra int8 re-export (the pinned file
predates sherpa-onnx #4179's fix; needs a VocaHQ-hosted rebuild), Cohere
Transcribe 2.0 Nano (needs a sherpa-onnx release after 2.0.4), Nemotron
streaming (needs an online recognizer), TranscribePsy and Fluid Speech Pro
(no vetted sherpa export).

Owed: `just ios accuracy` / `just android accuracy` on each (FLEURS Japanese is
not yet a set), the retirement screens, and phone latency and peak memory.

## Added: Parakeet Unified 0.6B English, the English pick in place of v2

Reviewed 2026-11-03.
[nvidia/parakeet-unified-en-0.6b](https://huggingface.co/nvidia/parakeet-unified-en-0.6b)
is NVIDIA's newest English Parakeet: a FastConformer RNN-T (not TDT) trained
for offline and streaming use in one model. The catalog pins the sherpa-onnx
int8 export
(`csukuangfj2/sherpa-onnx-nemo-parakeet-unified-en-0.6b-int8-non-streaming@8c3a10fb`,
663 MB), which carries only the offline half. It runs on the pinned sherpa-onnx
1.13.8 through the existing NeMo transducer path, with no runtime change.

Word error rate, Open ASR Leaderboard English normaliser, on the model's own
text and on what the keyboard types:

| Model | Set | Path | WER raw | WER finished | RTF (simulator) |
| --- | --- | --- | --- | --- | --- |
| v2 | LibriSpeech clean | file | 1.74 | 1.79 | 0.064 |
| **Unified** | LibriSpeech clean | file | **1.46** | **1.48** | 0.050 |
| v2 | LibriSpeech clean | streamed | 1.74 | 1.79 | 0.087 |
| **Unified** | LibriSpeech clean | streamed | **1.53** | **1.55** | 0.071 |
| v2 | LibriSpeech other | file | 4.11 | 4.20 | 0.119 |
| **Unified** | LibriSpeech other | file | **3.54** | **3.68** | 0.047 |
| v2 | LibriSpeech other | streamed | 3.77 | 3.85 | 0.068 |
| **Unified** | LibriSpeech other | streamed | **3.54** | **3.68** | 0.071 |
| v2 | 45–90 s long-form | file | 2.12 | 2.15 | 0.067 |
| **Unified** | 45–90 s long-form | file | **1.98** | **2.02** | 0.067 |
| v2 | 45–90 s long-form | streamed | 2.00 | 2.08 | 0.126 |
| **Unified** | 45–90 s long-form | streamed | **1.97** | **2.04** | 0.106 |

`just ios accuracy` (iOS simulator, the same 200 / 200 / 24 clips as the
baseline above). v2 is the `baseline` run; RTF is the Mac's CPU on different
days and says nothing about a phone. A paired check with the sherpa-onnx 1.13.8
Python wheel, both models decoding the same 549 test-clean and 490 test-other
utterances in alternation (greedy, four threads, whole utterances): test-clean
1.43 against 1.64, test-other 2.70 against 3.18. Unified had fewer errors on 40
test-clean clips and v2 on 21; on test-other, 60 against 31. Real-time factors
were within noise of each other (0.098 / 0.095 and 0.094 / 0.113), and peak RSS
decoding a 14 s window on macOS arm64 was 0.70 GB against v2's 0.69 GB, so the
4 GB floor stays.

The model writes its own punctuation and capitals, and in conversational speech
numbers as digits ("Revenue rose 35.3% to $1,200.", "555-0123", "6 p.m.").
LibriSpeech is read audiobook text: Unified wrote no digit in any of these clips,
and errors involving a digit after normalising were at most 0.14 points, the
same reference words as v2's. The digits do not inflate these numbers.

Two finishing defects it exposed, both shared with v2 and fixed on both
platforms:

- sherpa-onnx 1.13.8 deletes the space before every ASCII punctuation mark when
  it joins tokens, opening ones included, so "to $1,200" arrived as "to$1,200".
  The NeMo transducers now rebuild their text from the tokens and close up only
  before `, . ! ? ; : % ) ] }`. Over the 2,078 paired decodes above this changed
  two transcripts, both a space the model put before an apostrophe
  ("little 'Lisbeth"). The other two NeMo transducers were checked the same way
  on 286 Parakeet v3 decodes (English, French, German, Spanish, Italian,
  Portuguese, Dutch, Polish, Russian) and 11 GigaAM Russian ones: French
  elisions, "?", "!" and ":" came out unchanged, and the only differences were
  "$" and `<unk>` regaining their space, v3's Russian "Москва - столица" where
  sherpa-onnx typed "Москва- столица", and GigaAM's `сказал: "Бэк` where it
  typed `сказал:"Бэк`.
- A sentence ending in a dotted abbreviation got a second full stop:
  "closes at 6 p.m.." The styler now counts a masked span that ends in a stop
  as the sentence's terminator.

Not fixed: on "Johnson and Johnson" spoken by one macOS voice, Unified wrote
"Johnson ??  Johnson" — the "&" it meant comes out as two question-mark tokens
(v2 wrote `<unk>`). Seen on that synthetic sentence only.

v2 stays in the catalog, unchanged, for anyone who has it. It is out of the
English preference and accuracy ranking rather than behind Unified: it needs
exactly the memory Unified does, so it could never be the fallback, and ranking
both would spend two of the three first-run cards on 660 MB English models.

License: NVIDIA Open Model License, where v2 and v3 are CC-BY-4.0. The model card
states it is ready for commercial and non-commercial use; like every model here
it is downloaded separately and not bundled.

## Names and jargon: custom vocabulary while decoding (2026-11-03)

Measured with the `vocab-en` set of [`tools/asr-bench`](../tools/asr-bench/README.md):
50 dictation sentences dense in names and jargon, spoken by six macOS voices,
each decoded with the custom vocabulary a user would have entered (its own
terms and four others). Term accuracy is the share of term uses the finished
text spells exactly. `before` is `main` (vocabulary as Whisper's prompt and in
finishing only); `after` routes every engine's hints through
`RecognitionHints` and gives Qwen3-ASR the vocabulary as hotwords. iOS models in
the simulator, Android whisper.cpp on the Mac through the app's JNI glue.

| Model | Path | WER before | WER after | Terms before | Terms after |
| --- | --- | --- | --- | --- | --- |
| Whisper Small (iOS) | file | 2.94 | 2.94 | 97.5 | 97.5 |
| Whisper Small (iOS) | streamed | 2.94 | 2.94 | 97.5 | 97.5 |
| Whisper Small Q8 (Android) | file | 4.71 | 4.71 | 93.3 | 93.3 |
| Qwen3-ASR 0.6B (iOS) | file | 19.41 | 8.43 | 57.5 | 81.7 |
| Qwen3-ASR 0.6B (iOS) | streamed | 18.63 | 9.41 | 55.8 | 80.8 |
| Parakeet 0.6B v2 (iOS) | file | 14.71 | 14.31 | 68.3 | 69.2 |
| Parakeet 0.6B v2 (iOS) | streamed | 13.73 | 14.90 | 70.0 | 66.7 |

What it showed:

- Qwen3-ASR's hotwords are the change. Its raw term accuracy goes from 30.8%
  to 72.5%; the rest of the finished gain is `VocabularyCorrection` catching
  more near misses. One term was lost (`getUserById` written as "get user by
  ID", streamed) against 31 gained, and no clip typed one of its four unspoken
  terms.
- Whisper's prompt is unchanged in what it says, so the two runs are
  identical. The prompt-less retry of an empty decode never fired on this set.
- Parakeet v2 takes no hint, and its two runs differ only by its feature
  dither, which is drawn fresh on every decode. ±3 points of term accuracy is that
  noise; read anything smaller as nothing.
- The order of the terms matters about as much as their framing. On Android,
  writing the same terms reversed cost 1.7 to 3.3 points of term
  accuracy. A `Glossary: ` framing, which VocaMac uses, was no better than the
  bare list: in the user's order it spelled one term in 120 fewer on each
  platform (Android 92.5 vs 93.3, iOS 96.7 vs 97.5), and across both orders on
  Android the two tie exactly. The bare list stays.
- Whisper already spells most of these terms with today's prompt and
  finishing. What it misses are names whose sound and spelling part company:
  Niamh, and Nguyen spoken "Win", on both; Saoirse, Tadhg and Siddharth on
  Android too.

Synthetic speech from six voices is cleaner and more uniform than a person, so
the absolute numbers flatter every model; the differences are what carry over.

## Parakeet Unified hears custom words while it decodes (2026-11-04)

sherpa-onnx 1.13.8 can bias a NeMo transducer toward hotwords, but only in
`modified_beam_search`, with `modeling_unit = "bpe"` and a BPE vocabulary to
split each hotword into the model's word pieces. The pinned export ships the
token table and not the vocabulary, so the apps bundle one:
`assets/speech/parakeet-unified-0.6b-en.bpe.vocab`, 12,009 bytes, 1,024
pieces. `tools/model-pins/bpe_vocab.py` derives it from the SentencePiece
tokenizer inside `nvidia/parakeet-unified-en-0.6b@fe53cd88`'s `.nemo`
(fetching only that member, digest pinned) and refuses to write it unless it
rebuilds the pinned `tokens.txt` byte for byte; `check_catalogs.py` repeats
that check offline in CI. It carries the model's license, the NVIDIA Open
Model License.

Only Parakeet Unified, an RNN-T. Parakeet v2 and v3 are TDT models, whose
beam search on 1.13.8 can drop whole sentences (sherpa-onnx #3267, fixed by
#4084 in 2.0.2); they stayed greedy until the runtime moved (v2 since
2026-12-01, below).

**Tuning.** The sherpa-onnx 1.13.8 Python wheel, the same C++ path, on the 50
`vocab-en` clips (120 term uses) with each clip's own vocabulary as per-stream
hotwords, the same dither noise for every configuration. Raw term accuracy;
"unspoken" counts vocabulary terms typed that the speaker never said:

| Search | Score | Terms | WER | Unspoken |
| --- | --- | --- | --- | --- |
| greedy | — | 42.5 | 20.78 | 0 |
| beam 4 | none | 43.3 | 20.78 | 0 |
| beam 2 | 2.0 / 3.0 | 66.7 / 75.8 | 13.73 / 13.73 | 0 / 0 |
| beam 4 | 1.0 / 1.5 | 66.7 / 71.7 | 13.92 / 13.14 | 0 / 0 |
| **beam 4** | **2.0** | **76.7** | **11.18** | **0** |
| beam 4 | 2.5 / 3.0 | 79.2 / 83.3 | 12.55 / 17.06 | 1 / 3 |
| beam 4 | 4.0 | 90.0 | 301.18 | 835 |
| beam 8 | 1.5 / 2.0 | 77.5 / 79.2 | 11.18 / 10.78 | 0 / 0 |
| beam 8 | 2.5 / 3.0 | 83.3 / 90.8 | 12.94 / 31.18 | 2 / 36 |

From 2.5 up the boost starts to loop ("a Jira Jira Jira Jira bug", "Siddharth
Siddharth Siddharth"), and at 4.0 it runs away. Across three dither seeds (150
decodes each) beam 4 at 2.0 spelled 77.2% with no repeated word, and beam 8 at
2.0 78.6% with three ("a new CUDA CUDA toolkit"), at about twice beam 4's
decode time on the same (loaded) Mac. Beam 4, score 2.0: the most terms before the boost
starts looping, half a step below where it does, and the cheaper beam. The
NeMo beam search runs the decoder and joiner once per hypothesis per step,
unbatched, so its cost grows with the beam.

**Two failures the boost causes, and the guard.** sherpa-onnx's NeMo beam
search adds the score to a hotword's pieces and takes it back only when a
later piece leaves the hotword. A hypothesis that has typed part of a hotword
keeps the bonus by emitting nothing more, and can outscore every hypothesis
that goes on transcribing: with all 56 terms boosted, LibriSpeech's "add a
quart of strong consom and let all continue boiling" came back as "add a
quart of strong Conflue". It also loops on a finished hotword: "tell Aoife on
Slack Slack Slack". So a window whose hotword decode leaves audible speech
after its last token (at least 1 s, starting 0.5 s after the last token
began, with a frame at least a quarter as loud as the window's loudest), or
types a hotword twice in a row, is decoded again without hotwords
(`SherpaHotwordCheck`). On the Python run of 450 clips it fired once, on a
correct one-word clip.

**Results.** `just ios accuracy` in the simulator. `unified-greedy` is the
base branch (custom words in finishing only); `unified-hotwords` this branch.
LibriSpeech clips carry no vocabulary, so both decode them greedily and the
LibriSpeech rows differ only by Parakeet's per-decode dither:

| Set | Path | WER before | WER after | Terms raw before | after | Terms finished before | after |
| --- | --- | --- | --- | --- | --- | --- | --- |
| vocab-en | file | 13.53 | **8.43** | 41.7 | **76.7** | 68.3 | **82.5** |
| vocab-en | streamed | 13.73 | **8.82** | 43.3 | **77.5** | 67.5 | **81.7** |
| LibriSpeech clean | file | 1.48 | 1.50 | | | | |
| LibriSpeech clean | streamed | 1.57 | 1.50 | | | | |
| LibriSpeech other | file | 3.66 | 3.71 | | | | |
| LibriSpeech other | streamed | 3.63 | 3.80 | | | | |

No `vocab-en` clip typed one of its unspoken terms, none lost a term greedy
spelled, and none came back empty. What it still misses are names whose sound
and spelling part company (Aoife as "AoFA", Saoirse, Tadhg, Nguyen spoken
"Win", Oluwaseun), Namrata heard as "Namita", and `getUserById`.

The cost to ordinary speech is the other half. With the whole 56-term list
boosted on every LibriSpeech clip (`background=vocab-en`, what a user with a
long list meets when dictating something unrelated to it):

| Set | Path | Greedy | All 56, no guard | All 56, with guard |
| --- | --- | --- | --- | --- |
| LibriSpeech clean | file | 1.48 | 1.62 | 1.81 |
| LibriSpeech clean | streamed | 1.57 | 1.69 | 1.72 |
| LibriSpeech other | file | 3.66 | 4.40 | 4.17 |
| LibriSpeech other | streamed | 3.63 | 4.57 | 4.31 |

The guard took back about a third of the loss on the harder set (deletions 43
to 37 and 39 to 34). What remains is a handful of clips: a hotword spelled
into ordinary speech ("Sixty Siddharth Night", "Lieutenant Cross Trees"),
and a drop it cannot see, either too close to the end of the window ("thought
Hugging", with less than a second after it) or in the middle ("strong
Continue boiling"). Clean file got worse with the guard, by one 18-second
clip losing seven words mid-window; Parakeet's dither alone moves single
clips like that. Fewer terms boost fewer chances: `vocab-en` dictations with
six or so terms showed none of this.

Decode time: the beam roughly matched greedy on the short `vocab-en` clips on
a quiet run (RTF 0.071 / 0.069 against greedy's 0.081 / 0.069, on a busier
Mac); on LibriSpeech with all 56 terms, RTF 0.064 to 0.085 against greedy's
0.049 to 0.060 on the same day. The simulator's RTF says little about a phone,
and nothing here was measured on one. A user without custom words keeps
greedy search and pays nothing.

## Parakeet v2 hears custom words too; v3 does not yet (2026-12-01)

sherpa-onnx 2.0.2 fixed the TDT beam search that kept Parakeet v2 and v3
greedy (#4084: hypotheses on different frames are no longer ranked against
each other, and the hotword boost only picks candidates instead of staying in
the score). With the runtime at 2.0.3, both were wired exactly like Unified:
`tools/model-pins/bpe_vocab.py` derives each vocabulary from NVIDIA's `.nemo`
(`nvidia/parakeet-tdt-0.6b-v2@c00e3877`, tokenizer SHA-256 `5a3a82c4…`, 1,024
pieces; `nvidia/parakeet-tdt-0.6b-v3@541d1f99`, `eacec2b0…`, 8,192 pieces),
both rebuild their pinned `tokens.txt`, and the search is the same beam 4 at
score 2.0.

**Results.** `just ios accuracy` in the simulator, limit 100 per set, before
(greedy, sherpa-onnx 2.0.3) and after (beam with hotwords). `vocab-en` clips
carry their own vocabulary; every other clip is decoded with all 56 `vocab-en`
terms boosted (`background=vocab-en`), the worst case of a long list on
unrelated speech. WER on finished text; terms are raw / finished.

| Model | Set | Path | WER before | WER after | Terms before | Terms after |
| --- | --- | --- | --- | --- | --- | --- |
| v2 | vocab-en | file | 14.31 | **9.80** | 45.0 / 70.0 | **75.0 / 82.5** |
| v2 | vocab-en | streamed | 14.31 | **10.39** | 43.3 / 69.2 | **75.8 / 81.7** |
| v2 | LibriSpeech clean | file | 1.47 | 1.47 | | |
| v2 | LibriSpeech clean | streamed | 1.38 | 1.43 | | |
| v2 | LibriSpeech other | file | 4.63 | 4.57 | | |
| v2 | LibriSpeech other | streamed | 4.46 | 4.35 | | |
| v2 | LibriSpeech long | file | 2.17 | 2.12 | | |
| v2 | LibriSpeech long | streamed | 2.21 | 2.13 | | |
| v3 | vocab-en | file | 14.12 | 10.39 | 36.7 / 70.8 | 60.0 / 79.2 |
| v3 | vocab-en | streamed | 13.73 | 10.20 | 36.7 / 70.8 | 60.0 / 79.2 |
| v3 | LibriSpeech clean | file | 3.31 | 3.27 | | |
| v3 | LibriSpeech clean | streamed | 2.16 | 2.12 | | |
| v3 | LibriSpeech other | file | 7.03 | 7.32 | | |
| v3 | LibriSpeech other | streamed | 7.09 | 6.12 | | |
| v3 | LibriSpeech long | file | 9.72 | **11.51** | | |
| v3 | LibriSpeech long | streamed | 3.29 | **4.29** | | |

No `vocab-en` clip typed one of its unspoken terms and none doubled a word,
for either model. v2 with all 56 terms boosted is level with greedy on every
LibriSpeech row, long-form included, so it takes hotwords. v3 gains as much on
`vocab-en`, but with 56 terms boosted it loses whole clauses mid-window on the
long-form set (deletions 49 → 120 streamed, 376 → 504 file): "Constantine
easily believed that the heretics, who presumed to dispute his opinions," and
"turned back, and soon came in front of the little party, who had not yet done
giving" vanish from the middle of their windows. That is the failure that kept
the TDT models greedy, at a smaller rate, and `SherpaHotwordCheck` cannot see
a drop in the middle of a window. v3 stays greedy. #4084 adds a per-stream
`length_reward` against exactly this ("paths that skip the onset of a sentence
after a pause"); it is the thing to try before v3 is offered again. Its
vocabulary is not bundled.

Separately, v3's finished-recording path loses sentences on long-form with
**greedy** search as well, on both runtimes (9.3 on 1.13.8, 9.7 on 2.0.3,
against 3.3 to 3.4 streamed). That is not a hotword problem.

**The guard.** A build that logs instead of acting on `SherpaHotwordCheck` ran
the same file-path sets with all 56 terms boosted (LibriSpeech other and
long-form, plus `vocab-en` with each clip's own list). Neither check fired
once, for Parakeet v2 or for Unified, across 348 clips (long-form ones in
several windows); WER with and without the guard differs only by dither
(Unified other 3.77 / 3.83, long-form 1.97 / 1.95, `vocab-en` 10.00 / 10.00;
v2 4.57 / 4.63, 2.12 / 2.10, 9.80 / 10.39). On 1.13.8 it fired on a handful of
LibriSpeech clips. #4084 removed the bonus-holding it was written for. It
stays, as a backstop that costs one loudness scan per window, and is a
candidate for removal once phones agree.

**Unified on 2.0.3.** The same all-56 check on Parakeet Unified, file path:
LibriSpeech other 3.77 and long-form 1.97 with every term boosted, against
4.46 and 2.04 greedy on the same runtime (#486). On 1.13.8 the same boost cost
Unified half a point to nearly a point on LibriSpeech other (see the
2026-11-04 section); on 2.0.3 it costs nothing measurable.

**Score.** The Python wheel (sherpa-onnx 2.0.3, `vocab-en`, raw terms, one
dither draw each) suggests 2.0 is now on the low side for all three models:
Unified 72.5 / 75.8 / 76.7 / 80.0 at 2.0 / 2.5 / 3.0 / 3.5, v2 75.8 / 80.0 /
80.0 / 82.5, v3 65.8 / 65.8 / 67.5 / 68.3, with no unspoken term typed up to
3.0 and the first ones at 3.5 (v2, v3). Unified's term accuracy on 2.0.3 at
2.0 is a little below 1.13.8's (#486), which fits the boost no longer staying
in the score. Retuning to 2.5 needs the LibriSpeech all-56 check on iOS for
each model; not done here.

Speed: the simulator shared the Mac with several other runs, and RTF moved
between 0.06 and 0.2 for the same model and set across runs, so no speed
difference between greedy and beam can be read from it. On the quiet Unified
measurement of 2026-11-04 the beam roughly matched greedy on short clips.
Nothing here was measured on a phone.

## Names and jargon: the text around the cursor (2026-11-04)

The `vocab-en` set again, now with **no** custom vocabulary. `none` decodes
with nothing; `context` decodes with the terms `ContextTerms` takes from an
earlier message in the same thread (`tools/asr-bench/vocab_en_context.json`),
handed over as a keyboard dictation hands them: the hint list (Whisper's
prompt, Qwen3-ASR's hotwords) and the exact-match pass after the vocabulary.
Quality Fast, so two runs differ only by the context (Parakeet still has its
dither). Measured before #459 and #460 landed; with no custom words or
replacements neither changes these paths (Parakeet Unified stays on greedy
search, and context alone never switches it to beam search). The messages were written the way a person would, so 98 of the 120
term uses are reachable: names that open a sentence, `NVIDIA` and `Notion`
(both in the keyboard's word list), two-word names and `kubectl`/`npm` are not
extracted. LibriSpeech clean (50 clips) decodes every clip with one unrelated
message full of names, to see what a busy field costs speech that uses none
of them.

| Model | Path | Terms none | Terms context | WER none | WER context | LibriSpeech WER none → context |
| --- | --- | --- | --- | --- | --- | --- |
| Whisper Small (iOS) | file | 39.2 | 85.8 | 22.55 | 7.25 | 3.06 → 3.50 |
| Whisper Small (iOS) | streamed | 39.2 | 85.8 | 22.55 | 7.25 | |
| Whisper Small Q8 (Android) | file | 38.3 | 76.7 | 21.18 | 8.24 | 3.24 → 3.32 |
| Qwen3-ASR 0.6B (iOS) | file | 30.0 | 75.0 | 26.27 | 9.80 | 2.54 → 2.71 |
| Qwen3-ASR 0.6B (iOS) | streamed | 27.5 | 75.8 | 25.10 | 10.20 | |
| Parakeet 0.6B v2 (iOS) | file | 42.5 | 62.5 | 21.37 | 16.08 | 1.66 → 1.66 |
| Parakeet 0.6B v2 (iOS) | streamed | 43.3 | 62.5 | 21.18 | 16.67 | |
| Parakeet Unified 0.6B (iOS) | file | 40.8 | 61.7 | 20.78 | 15.29 | 1.66 → 1.66 |
| Parakeet Unified 0.6B (iOS) | streamed | 41.7 | 62.5 | 20.39 | 15.10 | |

What it showed:

- The models that take hints gain the most: Whisper and Qwen3-ASR spell
  roughly twice as many terms. Most of that is the hint itself; the exact
  pass adds 2.5 to 5.8 points on top (raw term accuracy with context: iOS
  Whisper 83.3, Android 71.7, Qwen3-ASR 70.8 / 70.0).
- Parakeet takes no hint, so its 20 points are the exact pass alone: the
  spacing and case of a word it already heard.
- The cost on unrelated speech is small but not zero for the prompted models:
  a prompted Whisper punctuates differently and changes a few words, in both
  directions ("our tale" fixed, "whereupon" → "We're up on" broken). On 50
  clips that is +0.44 WER on iOS, +0.09 on Android and +0.17 for Qwen3-ASR,
  about four, one and two words in a thousand. Parakeet's WER is unchanged.
- Synthetic voices and hand-written threads flatter every number; the
  differences are what carry over.

## Punctuation and capitals baseline (2026-12-01)

The first punctuation measurement, with the scorer from
[`tools/asr-bench/formatting.py`](../tools/asr-bench/formatting.py) (a port
of VocaMac's `TranscriptScoring.formatting`), on `main` at `f6f858a8`: iOS in
the simulator, Android whisper.cpp on the Mac through the app's JNI glue,
quality Balanced, no vocabulary. Two sets: `pauses-en`, 40
synthetic passages with 60 silences of 0.8 to 2.0 s (30 mid-clause, 16 after
a comma, 14 between sentences), and LibriSpeech clean scored against
LibriSpeech-PC's punctuated text (185 of the 200 clips). Each cell is raw /
finished. Finished text is the Casual style, which leaves off the last full
stop, so finished missed stops include one per clip by design. Counts are
over the words both texts share ("Words").

`pauses-en`, `file` path (`streamed` is identical for Parakeet Unified and
Whisper, within one or two counts for 110M):

| Model | Words | Mark F1 | Capital F1 | False stops | Missed stops | Wrong capitals | Missed capitals |
| --- | --- | --- | --- | --- | --- | --- | --- |
| Parakeet Unified 0.6B | 508 / 508 | 73.9 / 46.0 | 92.1 / 92.1 | 14 / 14 | 6 / 33 | 13 / 13 | 0 / 0 |
| Parakeet 110M | 500 / 500 | 41.4 / 35.7 | 84.7 / 84.1 | 15 / 15 | 28 / 34 | 27 / 27 | 0 / 1 |
| Whisper Small | 506 / 506 | 79.7 / 48.3 | 87.4 / 87.4 | 14 / 14 | 2 / 33 | 22 / 22 | 0 / 0 |
| Whisper Small Q8 (Android) | 506 / 506 | 78.9 / 46.6 | 88.4 / 87.9 | 15 / 15 | 2 / 33 | 20 / 21 | 0 / 0 |

Sentence ends (`.`, `?` or `!`) written at a pause, of the pauses whose word
came through, `file` path (raw and finished agree):

| Model | Mid-clause pauses stopped | After-comma pauses stopped |
| --- | --- | --- |
| Parakeet Unified 0.6B | 1 of 30 | 13 of 16 |
| Parakeet 110M | 8 of 27 | 11 of 16 |
| Whisper Small | 6 of 29 | 10 of 16 |
| Whisper Small Q8 (Android) | 6 of 29 | 11 of 16 |

LibriSpeech clean against LibriSpeech-PC, 185 clips (Android: 45 of a
50-clip run):

| Model | Path | Words | Mark F1 | Capital F1 | False stops | Missed stops | Wrong capitals | Missed capitals |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Parakeet Unified 0.6B | file | 3948 / 3928 | 74.0 / 61.4 | 89.4 / 92.3 | 10 / 9 | 79 / 164 | 34 / 26 | 48 / 34 |
| Parakeet Unified 0.6B | streamed | 3947 / 3927 | 74.9 / 62.2 | 89.4 / 92.8 | 8 / 7 | 81 / 165 | 30 / 20 | 51 / 35 |
| Parakeet 110M | file | 3891 / 3872 | 63.7 / 59.6 | 86.1 / 89.3 | 24 / 23 | 134 / 161 | 35 / 34 | 65 / 45 |
| Parakeet 110M | streamed | 3889 / 3870 | 64.8 / 60.4 | 85.7 / 89.4 | 18 / 17 | 131 / 160 | 41 / 33 | 63 / 45 |
| Whisper Small Q8 (Android) | file | 1014 / 1012 | 78.0 / 54.6 | 85.1 / 86.8 | 16 / 14 | 1 / 39 | 18 / 17 | 9 / 7 |

WER in the same runs, unchanged by the scorer: LibriSpeech clean finished
1.48 / 1.50 (Unified file / streamed), 3.13 / 3.20 (110M); `pauses-en`
finished 0.19 (Unified), 1.75 (110M), 0.97 (Whisper Small); Android Whisper
Small Q8 2.97 on 50 LibriSpeech clean clips and 0.58 on `pauses-en`.

What it showed:

- A pause after a comma is the main source of false stops: every model ends
  the sentence there most of the time ("this week. But not before Friday").
  A mid-clause pause is a stop for 110M and Whisper about one time in four
  ("I just need to. Add the charts"), and almost never for Unified.
- Android and iOS Whisper Small punctuate `pauses-en` almost identically, so
  one set of rules should move both by the same amount.
- On `pauses-en` the finishing funnel leaves stops and capitals as the model
  wrote them, apart from the Casual style's dropped last stop: false stops
  and wrong capitals are the same raw and finished, give or take one. Everything a false-stop repair removes will show in
  the finished column.
- On read speech the funnel's capitals help (Capital F1 up about three points
  for both Parakeet models), and false stops are rare: LibriSpeech-PC is the
  do-no-harm check, not where a gain will show.
- `pauses-en` is synthetic: `say` pauses exactly where told, and one passage
  ("almost done, I just need to") has a comma splice that a full stop arguably
  fixes. Read it for the difference a change makes.

## Added: Omnilingual ASR 300M CTC INT8

This adds a non-Whisper option for Arabic, Swahili, and the supported Indic/Asian
languages. It is an optional coverage alternative, not a claim to outperform
Dolphin or Whisper on those languages. It does not replace their starter or
high-accuracy rankings. Its 6 GB minimum is a conservative catalog policy,
not a measured peak-memory requirement.

The available November export is **365,438,543 bytes**, pinned to
`csukuangfj2/sherpa-onnx-omnilingual-asr-1600-languages-300M-ctc-int8-2025-11-12`
at `6fc542a3b0661c8278cca1230c34deb989f31202`. Both files have generated
SHA-256 pins. The February v2 INT8 repository resolves to
`63ee1457e8920763505e114a51ea14d31acdc6aa` but contains no runtime files;
the previous claim that the 292 MB v2 download was available was incorrect.

The native bridge uses `omnilingual.model`, greedy decoding, and existing
bounded Sherpa audio windows. It cannot force the recognition language,
translate, or accept vocabulary prompts. The picker exposes a checked subset
of 20 existing language choices; Automatic lets the model detect other supported
languages. The upstream family supports 1,600+ languages, which is not a
promise that VocaPhone offers 1,600 explicit language controls.

Validation on Apple M1 Pro: compiled VocaPhone's actual C bridge against pinned
Sherpa 1.13.8 and ONNX Runtime 1.28.2; verified the downloaded model SHA-256;
decoded the upstream English, German, Spanish, and French samples three times
each through one retained recognizer. All 12 decodes returned nonempty UTF-8;
English matched the upstream reference exactly. With two threads, 2.75–5.33 s
clips took 0.31–0.85 s. This is a bridge smoke test, not multilingual WER or
physical-phone performance validation. Audio and transcript fixtures stay out
of this repository.

Sources: [Meta model card](https://huggingface.co/facebook/omniASR-CTC-300M),
[Sherpa export and reference output](https://k2-fsa.github.io/sherpa/onnx/omnilingual-asr/models.html),
[upstream language inventory](https://github.com/facebookresearch/omnilingual-asr/blob/main/src/omnilingual_asr/models/wav2vec2_llama/lang_ids.py).

## Added: TinyASR for 44 more languages (2027-01-02)

Twenty-four more of Telegram's files as rows of their own, on the engine described
below. Each holds languages that are close to each other, 33 to 45 MB with the
detector and the VAD it needs. A row lists only the languages the picker offers:
the Thai file also holds Lao, and is always told Thai.

Word error rates in percent on 60 FLEURS clips per language without digits
(character error rates where marked), levelled as the apps level a recording, on a
Raspberry Pi 5, with the language named, except for Dutch, Norwegian, Slovak,
Finnish and Estonian, which were detected among their row's. English is
LibriSpeech test-clean. "Before" is the model the app led with for that language,
on the same clips. Sixty clips do not separate differences of a point, FLEURS is
clean read speech, and nothing was measured on a phone.

| Row | Language | TinyASR | Before |
| --- | --- | --- | --- |
| `tinyasr-lt-lv` (43 MB) | Lithuanian | **7.30** | Parakeet Ultra 25.35 |
|  | Latvian | **5.54** | Parakeet Ultra 25.12 |
| `tinyasr-pl-cs-sk` (38 MB) | Polish | **8.71** | Parakeet Ultra 10.11 |
|  | Czech | **6.81** | Parakeet Ultra 10.98 |
|  | Slovak | **4.92** | Parakeet Ultra 10.66 |
| `tinyasr-hu-fi-et` (44 MB) | Hungarian | **12.20** | Parakeet Ultra 20.87 |
|  | Finnish | **7.81** | Parakeet Ultra 14.48 |
|  | Estonian | **9.29** | Parakeet Ultra 15.92 |
| `tinyasr-bg-sr-hr-sl` (43 MB) | Bulgarian | **7.73** | Parakeet Ultra 11.52 |
|  | Serbian | **5.44** | Whisper Small 30.69, 15 clips where TinyASR has 6.93 |
|  | Croatian | **5.98** | Parakeet Ultra 13.19 |
|  | Slovenian | **12.09** | Parakeet Ultra 23.59 |
| `tinyasr-ro` (43 MB) | Romanian | **10.25** | Parakeet Ultra 15.06 |
| `tinyasr-el` (38 MB) | Greek | **10.22** | Parakeet Ultra 46.08 |
| `tinyasr-nl-sv-no-da` (44 MB) | Dutch | 11.89 | Parakeet Ultra **8.97** |
|  | Swedish | **13.81** | Parakeet Ultra 17.12 |
|  | Norwegian | **7.33** | Whisper Small 25.51, 15 clips where TinyASR has 7.32 |
|  | Danish | **15.40** | Parakeet Ultra 19.56 |
| `tinyasr-en-ru-uk` (39 MB) | English | 4.21 | Parakeet 110M **2.40** |
|  | Russian | 5.58 | GigaAM **3.69** |
|  | Ukrainian | **5.80** | Parakeet Ultra 7.89 |
| `tinyasr-fr-de` (38 MB) | French | 8.58 | Canary **7.82** |
|  | German | 6.40 | Canary **5.17** |
| `tinyasr-tr` (37 MB) | Turkish | **5.83** | Whisper Small 15.23, 15 clips where TinyASR has 6.58 |
| `tinyasr-ar` (33 MB) | Arabic | **9.56** | Whisper Small 31.80, 15 clips where TinyASR has 8.48 |
| `tinyasr-fa` (38 MB) | Persian | **7.63** | Whisper Small 51.67, 15 clips where TinyASR has 5.56 |
| `tinyasr-he` (40 MB) | Hebrew | **19.92** | Whisper Small 53.60, 15 clips where TinyASR has 21.22 |
| `tinyasr-hi-mr-ur` (38 MB) | Hindi | **10.30** | IndicConformer 10.77 |
|  | Marathi | 18.83 | not measured |
|  | Urdu | **14.55** | Whisper Small 36.10, 15 clips where TinyASR has 13.90 |
| `tinyasr-bn` (38 MB) | Bengali | **11.30** | Whisper Small 107.20, 15 clips where TinyASR has 9.85 |
| `tinyasr-gu-pa` (44 MB) | Gujarati | **15.62** | Whisper Small 107.88, 15 clips where TinyASR has 17.47 |
|  | Punjabi | 16.05 | not measured |
| `tinyasr-ta-te-kn-ml` (45 MB) | Tamil | 32.85 | not measured |
|  | Telugu | 19.26 | not measured |
|  | Kannada | 15.18 | not measured |
|  | Malayalam | 19.55 | not measured |
| `tinyasr-id-ms` (37 MB) | Indonesian | **4.92** | Whisper Small 15.02, 15 clips where TinyASR has 4.15 |
|  | Malay | 6.32 | not measured |
| `tinyasr-th` (39 MB) | Thai (CER) | **3.39** | Omnilingual 9.90 |
| `tinyasr-vi` (39 MB) | Vietnamese | **5.04** | Zipformer 7.45 |
| `tinyasr-ko` (40 MB) | Korean (CER) | **5.15** | SenseVoice 7.45 |
| `tinyasr-ja` (41 MB) | Japanese (CER) | 6.31 | Kanaria **4.58** |
| `tinyasr-zh` (39 MB) | Mandarin Chinese (CER) | 7.98 | SenseVoice **6.61** |
| `tinyasr-yue` (42 MB) | Cantonese (CER) | 10.67 | SenseVoice **7.53** |

Serbian and Cantonese are compared in one script: Whisper Small writes Serbian in
Latin letters, where TinyASR writes only Cyrillic (a setting converts it), and SenseVoice writes simplified
characters. Whisper Small writes Bengali in Latin letters and Gujarati in
Devanagari, which is counted as the errors it is.

**Which rows lead.** TinyASR is the first suggestion where it made at least 30%
fewer errors than the multilingual Parakeet: Bulgarian, Croatian, Czech, Estonian,
Finnish, Greek, Hungarian, Latvian, Lithuanian, Romanian, Slovak and Slovenian;
for Thai, where it made a third of Omnilingual's; and for Korean, 31% fewer than
SenseVoice, which also kept none of the 13 English words in those clips in Latin
letters where TinyASR kept four. Greek is the clearest:
Parakeet has no token for the final sigma and writes `<unk>` for it. Where no
Parakeet covers the language and the alternative is a small Whisper (Turkish,
Arabic, Persian, Hebrew, Indonesian, Malay, Serbian, Norwegian, Bengali and the
other Indic languages but Hindi), TinyASR goes first too, except that an iPhone
with the memory for Whisper Large keeps that, which was not compared. Everywhere else it
is the small download: Vietnamese and Hindi because one read-speech set is not
enough to move a specialist.

**Telling close languages apart.** With the languages of one file taking turns,
full-length clips: 39 of 45 right among Polish, Czech and Slovak, 50 of 60 among
Bulgarian, Serbian, Croatian and Slovenian. Only the languages the user speaks are
candidates, so this matters to someone who uses several of them.

**Two repairs in the shared layer.** TinyASR writes Thai's sara am as its two
halves, every time; it is joined into the one character a keyboard types. The file
for Tamil, Telugu, Kannada and Malayalam ends nearly every recording with an
apostrophe where the full stop belongs; it becomes one.

**Left out.** Assamese, which the Gujarati and Punjabi file also holds, was not
measured. TinyASR has no Catalan, Maltese, Nepali, Swahili or Filipino.

## Changed: TinyASR on Telegram's own engine, one file for four languages (2027-01-02)

The four single-language TinyASR rows below are retired onto one,
`tinyasr-en-es-it-pt`: Telegram's own file
([TelegramMessenger/TinyASR](https://huggingface.co/TelegramMessenger/TinyASR),
`en-es-it-pt.tzf`), run by Telegram's own library
([dkaraush/tinyasr](https://github.com/dkaraush/tinyasr), Rust, Apache-2.0),
which both apps build from `native/tinyasr`. Four languages are a 38 MB download
where one was 69 MB. With it come `tinylid.bin`, which hears which language is
spoken, and the library's own Silero VAD export, which it needs and the app's
bundled one cannot replace: it has no weights in the layout the library reads.

Word error rates in percent, the same 60 clips per language as below, levelled as
the apps level a recording, on a Raspberry Pi 5:

| Language | Telegram's engine, language detected | sherpa-onnx export | Current pick |
| --- | --- | --- | --- |
| English | 4.87 | 4.65 | Parakeet 110M **2.40** |
| Spanish | 4.90 | 4.71 | Canary **3.31** |
| Italian | 4.28 | 3.85 | Parakeet Ultra **2.92** |
| Portuguese | 5.34 | 4.89 | Parakeet Ultra **3.44** |

Sixty clips do not separate differences of a point, so the two engines are level.
Detection was right on all 240 clips and cost no accuracy against naming the
language. Peak memory was 100 MB against 259 MB. No phone was measured.

**How the language is chosen** (`native/tinyasr/src/plan.rs`, shared by both
apps). The recording is split at pauses of 0.6 s or more, and each stretch is
heard among the languages the user speaks: the phone's, its keyboards', and the
ones turned on in vocaphone. A language is never a candidate only because the
model has it. Short speech is hard to place: among four languages the detector
was right on 89.4% of one-second clips, 96.9% at two seconds, 98.1% at three and
100% from five. So a short stretch needs a surer answer, and an unsure one stays
in the language before it. Unsure means against that language alone: speech that
could be Spanish or Portuguese does not stay in English. Neighbouring stretches in
one language are decoded together, so speech in a single language is never cut.

With the four languages taking turns, one clip each, the right one was heard on
134 of 160 two-second clips and 151 of 160 at three and a half seconds; in runs of
ten clips of one language, 154 and 160. On ten recordings of an English sentence
followed by a Spanish one, choosing one language for the whole recording gave
29.2% WER, and choosing after each pause 5.4%, with both languages heard in all
ten. A switch inside a sentence, with no pause, still comes back in one
language.

Someone who picked a single-language build speaks that language, whatever the
phone says, so it is remembered as the first one Automatic listens for
(`RetiredModels.languageHeard`). The language setting itself is left alone: the
gateway reads it too. Only a choice the old build never listened to is dropped,
and only while on-device models are in use.

## Retired: TinyASR English, Spanish, Italian and Portuguese (added 2026-12-31)

Telegram's [TinyASR](https://huggingface.co/TelegramMessenger/TinyASR), in
k2-fsa's int8 sherpa-onnx packages (`csukuangfj/sherpa-onnx-tiny-asr-*-int8`),
69 MB and one language each. A new `tinyAsr` family in both bridges: a transducer
that writes its own capitals and punctuation and is decoded greedily.

Word error rates in percent, 60 clips per language, levelled as the apps level a
recording, on a Raspberry Pi 5 with sherpa-onnx 2.0.4 through the iOS bridge.
English is LibriSpeech test-clean, the rest FLEURS, without clips that contain
digits. Sixty clips do not separate differences of a point.

| Language | TinyASR (69 MB) | Current pick |
| --- | --- | --- |
| English | 4.65 | Parakeet 110M **2.40** |
| Spanish | 4.71 | Canary **3.31** |
| Italian | 3.85 | Parakeet Ultra **2.92** |
| Portuguese | 4.89 | Parakeet Ultra **3.44** |

So each is the small download for its language, and none leads where the current
pick fits. A phone too small for Parakeet Ultra now starts Italian and Portuguese
here; on Android it started them on Whisper Tiny.
Italian and Portuguese had no small model of their own: there it takes the place
of Whisper Small as the smaller choice. No phone timing or memory was measured.

TinyASR Italian answers English speech with nothing; that is the model, on
every engine tried.

**The other languages need a sherpa-onnx newer than 2.0.4** (k2-fsa/sherpa-onnx
#4611 and #4641). On 2.0.4 French, German and Mandarin end the process on their
first decode, and Japanese, Korean, Thai, Lithuanian and Latvian repeat
syllables. Do not add them ahead of the engine.

Licence: Telegram moved the repository from GPL-3.0 to Apache-2.0 on 2026-12-29;
the sherpa-onnx packages' own READMEs still say GPL. The models were trained
mostly on YODAS (CC BY 3.0).

## Added: Zipformer Korean and Vietnamese

Two small icefall Zipformer transducers, as a new `zipformerTransducer` family
in both bridges (three graphs like NeMo's, but sherpa-onnx's plain `transducer`
model type):

| Model | Download | Evidence | Licence |
| --- | --- | --- | --- |
| `zipformer-ko` — `k2-fsa/sherpa-onnx-zipformer-korean-2024-06-24`, all-int8 | 76 MB | KsponSpeech eval_clean CER 10.6 (greedy), upstream card | Apache-2.0 (weights) |
| `zipformer-vi` — `csukuangfj/sherpa-onnx-zipformer-vi-int8-2025-04-20` (VietASR 68M, ~70k h) | 77 MB | Level with PhoWhisper-Large (1.5B) and ahead on four of five VLSP sets, per the comparison table on `hynt/Zipformer-30M-RNNT-6000h` | Apache-2.0 |

Both were decoded with the pinned sherpa-onnx 1.13.8 (Python wheel, macOS
arm64) on their own `test_wavs`, against the exact pinned files. Two output
defects were found and fixed in the bridges rather than accepted:

- **Korean loses every word space.** sherpa-onnx's `text` joins tokens without
  the leading spaces they carry in non-Latin scripts ("지하철에서다리를벌리고…").
  The tokens themselves are right, so the family rebuilds the transcript from
  them; all four samples then match the reference transcripts.
- **Vietnamese is all capitals.** The recipe trains on upper-cased text, and the
  styler keeps 2–4 letter capitals as acronyms — most Vietnamese syllables. An
  all-capitals transcript from this family is lower-cased before styling.

`zipformer-vi` leads Vietnamese (ranking and first-run starter, above Dolphin).
`zipformer-ko` ranks after SenseVoice for Korean — no like-for-like comparison
exists — and is the smallest Korean download. No phone measurement was made.

A Q5 Large v3 Turbo for 4–5 GB Android phones was considered and left out:
the catalog is Q8-only until target-device latency, peak-memory and accuracy
evidence says otherwise (see `AGENTS.md`). Rounding reported RAM up to the
advertised size already brings 6 GB phones onto the Q8 Turbo; 4–5 GB phones
still top out at Whisper Small in the `fdroid` flavour.

## Added: Parakeet TDT-CTC 110M English (VocaHQ int8); removed: Moonshine v2

Upstream publishes Parakeet TDT-CTC 110M for sherpa-onnx only as a 458 MB FP32
graph; its int8 repository is empty. VocaHQ quantized the pinned export
(`csukuangfj/sherpa-onnx-nemo-parakeet_tdt_ctc_110m-en-36000@3af92f15`) with
ONNX Runtime's dynamic QUInt8 weight quantization — the method sherpa-onnx's
own NeMo export scripts use — and hosts it at
[`VocaHQ/sherpa-onnx-nemo-parakeet-tdt-ctc-110m-en-int8`](https://huggingface.co/VocaHQ/sherpa-onnx-nemo-parakeet-tdt-ctc-110m-en-int8)
with the reproduction script and CC-BY-4.0 attribution to NVIDIA.

LibriSpeech (sherpa-onnx 1.13.8, macOS arm64, greedy decoding, Open ASR
Leaderboard English normaliser, 2,620 / 2,939 utterances):

| Model | Download | test-clean | test-other | test-clean, clips < 9 s | test-other, clips < 9 s |
| --- | --- | --- | --- | --- | --- |
| Parakeet 0.6B v2 | 661 MB | 1.75 | 3.25 | 1.87 | 3.68 |
| Parakeet 110M FP32 | 458 MB | 2.93 | — | 3.24 | — |
| **Parakeet 110M int8** | **132 MB** | **3.00** | **6.20** | **3.25** | **7.02** |
| Moonshine v2 Base | 141 MB | 51.58 | 46.71 | 3.68 | 9.16 |

**Moonshine v2 (Tiny and Base) returns an empty transcript for any input of
9.4 s or more** — an ONNX Runtime broadcast failure in the merged decoder's
cross-attention, reproduced on both builds with the pinned runtime; 686 of 2,620
test-clean clips came back empty. The app hands sherpa models windows of up to
14 s, so every Moonshine dictation past ~9 s paid a failed decode and then a
blind midpoint split. The earlier latency comparison only measured 2.0–6.6 s
clips, which is why it was not seen. Even on the clips it can decode, Base is
the less accurate model. Both builds are retired onto Parakeet 110M, which is
now the English starter and the small English pick on both platforms. The
Moonshine families stay in the bridges; only the catalog rows are gone.

With Moonshine Tiny gone, the smallest iOS model that *lists* English was
Paraformer, a Mandarin model. "Smallest download" skipped a model whose
coverage of a language is only incidental, so English got Parakeet 110M.
Paraformer has since been retired; see below.

## Retired: Dolphin Small and Paraformer Small Chinese

Reviewed 2026-09-30, on both platforms (the sherpa catalogs must agree).

**Dolphin Small** was retired after reports of poor transcripts. It listed English
and the SenseVoice languages alongside its Indic and South East Asian range.
Decoded with sherpa-onnx 1.13.8 on macOS arm64, it returned nothing for English
(a synthesized sentence, the Qwen3-ASR `f1_noise` clip and a code-switched clip)
or German, answered French in Persian script and Spanish as mixed-script noise,
and dropped most of a Korean sentence. On synthesized Hindi, Thai, Indonesian,
Malay and Vietnamese it was usable. Both Dolphin ids now retire onto Whisper
Large v3 Turbo, then Whisper Small, then SenseVoice. Large v3 covers every
language Dolphin did, but Small has no Cantonese, so the migration prefers a
fitting replacement that still covers the user's languages. A 3 GB Cantonese
speaker lands on SenseVoice; English on the same phone still gets Whisper
Small. The language chosen for dictation outranks the phone and keyboard
languages, and is never traded away: a replacement that fits but lacks it is
skipped, and if nothing that fits has it (Hindi on a 2 GB phone) the selection
is cleared, unless the ladder never covered that language at all. iOS now leads with Large v3 Turbo for the old Dolphin starter
languages where it fits. Android leaves them to Whisper scoring, which keeps its
874 MB large build off first run. Vietnamese keeps `zipformer-vi`.

**Paraformer Small Chinese** only won "smallest Chinese download". SenseVoice is
the stronger Mandarin model, also covers Cantonese, and needs the same 2 GB, so
Paraformer retires onto it. With Paraformer and Dolphin gone, no catalog model
lists a language it was not built for, so the "incidental coverage" exclusion
from the smallest-download and many-languages picks is removed.

The `dolphinCtc` / `paraformer` bridge families stay, as the Moonshine ones did.

### Added as an option: Qwen3-ASR 0.6B

`csukuangfj2/sherpa-onnx-qwen3-asr-0.6B-int8-2026-03-25` runs on both pinned
runtimes (sherpa-onnx 1.13.8) as a new `qwen3Asr` / `QWEN3_ASR` bridge family:
a conv frontend, an encoder and a Qwen3 LLM decoder reading a Hugging Face
tokenizer directory (`tokenizer/vocab.json`, `merges.txt`,
`tokenizer_config.json`, all pinned) in place of `tokens.txt`. `pin_models.py`
now pins `.json` files for it. 987 MB, minimum 6 GB.

It is listed and selectable, but **not ranked first for any language** and not
a first-run default:

- Qwen's own table has the 0.6B model behind Whisper large-v3 on every
  multilingual set: Fleurs (hi, id, ms, nl, pl, th, tr, vi) 10.37 against 6.85
  WER, the 10 further Fleurs languages 21.80 against 8.16, CommonVoice 12.75
  against 10.77.
- The sherpa-onnx config has no language field. Two of five short synthesized
  Thai commands came back as invented Vietnamese.
- Upstream's default `max_new_tokens` of 128 cut a 16 s Hindi clip at about
  half. The bridges set 256; the clip then decoded in full, in 7.1 s on an M1
  Pro with two threads, inside the default 512-token context.
- About 2.2 GB peak RSS on macOS arm64.

It did well on the rest of the synthesized set: Hindi, Indonesian, Malay,
Vietnamese, Mandarin, Arabic, German, French and the noisy English clip.
Where it is offered: iOS lists it among the many-languages picks after Parakeet
v3 and Whisper Large, and Android's "Works across languages" guidance picks it
where the balanced model is a narrow specialist (SenseVoice for Japanese on an
8 GB phone). Android keeps it out of `MULTILINGUAL_PREFERENCE`, as it keeps
Whisper large off first run. Qwen3-ASR also takes the custom word list as
hotwords (see [Custom vocabulary while decoding](architecture.md#custom-vocabulary-while-decoding)
and the `vocab-en` numbers below). Needs phone latency and memory measurement
before any ranking changes.

## Replaced: MindType tagger v1.5 → v2.0 (grammar, optional, 2026-10-31)

Mindscend's v2.0 keeps v1.5's architecture, tokenizer, plausible pairs and
input and output names; the weights are a "model soup" of three fine-tunes
with phone-typing slips and more already-correct text, and `labels.json`
swaps 1,523 multi-word `APPEND_` labels the guard vetoes anyway. On our
dictation set at its recommended KEEP bias of 3 it scores precision 0.991,
recall 0.626, F0.5 0.887 and 0 false positives on correct sentences, against
v1.5's 0.944 / 0.596 / 0.846 / 0; a call costs the same. It is pinned
straight from `Mindscend/mindtype-tagger-v2.0@e58cbb68` (the `onnx/` folder)
rather than through a VocaHQ mirror. KEEP bias 4 backs an "Only sure fixes"
preference (F0.5 0.870, recall 0.585); its settings control arrives with
Writing check. Numbers and ablations:
[tools/grammar-eval](../tools/grammar-eval/README.md).

## Added: MindType tagger v1.5 (grammar, optional)

Not a speech model and not in the speech catalog: the optional "Fix grammar
(English)" stage. [MindType tagger v1.5](https://huggingface.co/Mindscend/mindtype-tagger-v1.5)
by Mindscend (Apache-2.0) is a 26.2M-parameter encoder that labels each word
`KEEP`, `DELETE`, `REPLACE_<w>`, `APPEND_<w>` or a case change, so it cannot
write a sentence nobody said. The int8 ONNX build (27 MB, 28 MB with its
tokenizer and tables) is mirrored unchanged to
`VocaHQ/mindtype-tagger-v1.5-onnx@5b6d7c30` and pinned on both platforms. The
Core ML build needs iOS 18, so iOS uses the ONNX one too.

Upstream reports F0.5 0.799 and a 2.4% false-positive rate on its own suite,
weak tense correction (F0.5 0.119), and F0.5 0.464 on real-learner CoEdIT
sentences. Upstream publishes no inference code, so the recipe was rebuilt and
checked in [tools/grammar-eval](../tools/grammar-eval/README.md) on 337
hand-written dictation-style sentences (174 already correct, 163 with the
agreement, article, homophone, `could of`, dropped-word and verb-form slips that
speech produces). Precision counts every edit, including any made to a
correct sentence:

| Configuration | Precision | Recall | F0.5 | Exact (errors) | False positives (correct) | Protected-span damage |
| --- | --- | --- | --- | --- | --- | --- |
| Shipped recipe (KEEP bias 2.0, guard) | 0.944 | 0.596 | 0.846 | 60.1% | 0.0% | 0 |
| No guard or protections | 0.903 | 0.596 | 0.819 | 59.5% | 1.7% | 0 |
| KEEP bias 0 | 0.883 | 0.620 | 0.814 | 62.6% | 1.1% | 0 |
| No `[BOS]` | 0.827 | 0.363 | 0.658 | 35.6% | 4.0% | 0 |

The set and the recipe share an author, one guard rule was fitted to the set's
only false positive (without it the rate is 0.6%), and there is no held-out
set. It fixes agreement, articles and the common homophones well, and leaves
verb forms after modals, double negatives, pronoun case and most sound-alike
content words alone. Laptop CPU latency is about 2 ms per sentence (p95 4 ms);
the real model through the iOS bridge reproduces all 44 parity cases, at a
median of 18 ms per case in a Debug simulator build, and the feature has
been checked by hand on an iPhone 14 Pro. **No phone latency measurement
has been made yet.** The stage works to a soft 150 ms budget, checked before
each sentence, each pass and each chunk: it keeps the corrections it has
finished and skips the rest, but a model call already started runs to its
end, so one call (at most 150 tokens) can carry insertion past the budget.
That overrun is logged as `grammarSlow`.

## Other candidates

Checked on Hugging Face and not added:

- **Moonshine v2 Arabic, Spanish, Japanese, Korean, Ukrainian, Vietnamese and
  Chinese.** The sherpa-onnx exports are the legacy non-streaming models, which
  Moonshine's `LICENSE` lists as the only ones *not* MIT: they remain under the
  non-commercial Moonshine Community License. Revisit if MIT streaming-derived
  exports appear.
- **Zipformer Vietnamese 30M (2026-02-09).** Smaller and better on VLSP, but
  CC-BY-NC-ND.
- **Canary 1B v2.** No sherpa-onnx offline export found. A Thai Zipformer
  export does exist (`sherpa-onnx-zipformer-thai-2024-06-20`, GigaSpeech2), but
  its accuracy and license were not checked.
- Omnilingual 1B, Canary 1B, and larger generative ASR models need substantially
  more resources or additional runtime integration. A desktop leaderboard win
  alone does not justify adding them to a phone keyboard.

## Retirement migration: what the user sees

Launch moves a retired selection to its nearest surviving model but does not
download it. Until it is downloaded:

- Dictation stops **before recording** — Android with "Voice model needed" and
  a keyboard shortcut straight to the Models page, iOS with a session failure
  naming the model in plain words — instead of recording and failing at the end.
  The check is a stat of the pinned files (Android) or the verified / verifying
  sets (iOS), so a model still being hashed after launch is not a false alarm.
- The Models page shows "Your voice model was updated" with the replacement's
  plain name, what it is good at, and a one-tap download of its size.

Retired files are still deleted at launch: they cannot be loaded without their
descriptors and pins, which is the catalog history this PR removes.

Android now rounds reported RAM *up* to the advertised size (a 6 GB phone
reports ~5.5 GiB). Every `minimumRamGB` is written in advertised gigabytes, as
on iOS; flooring put every model one tier too high.

## iOS Large v3 Turbo interruption

The reported device is iPhone 14 Pro, using Large v3 Turbo with Accurate.
Inspection of pinned WhisperKit **0.18.0** confirmed two relevant behaviors:

1. Built-in VAD chunking defaults to four concurrent workers on iOS, increasing
   active decoder memory for recordings that cross the 30-second window.
2. `AudioChunking.updateSeekOffsetsForResults` logs and discards failed windows.
   A later failure can therefore return an incomplete successful transcript.
   VocaPhone previously accepted that text and deleted the original audio.

VocaPhone now owns the VAD window loop, decodes sequentially, and propagates
every window error. Existing recoverable-session handling then retains the
recording. Accurate retains its two temperature fallback attempts. Short final
windows are retained and padded past Whisper's seek cutoff. No audio is sent to
a new destination, and no transcript or audio is added to diagnostics.

Regression tests exercise bounded windows, complete sample coverage, the
short final tail, and a later-window exception that must not become success.
This establishes a real code defect. It does **not** prove that the user's
particular interruption was caused by that defect or by an iOS memory kill.

Device acceptance still needed: on iPhone 14 Pro, select the 626 MB Turbo build
and Accurate; dictate 10 s, 35 s, and 90 s passages; repeat several times from
the keyboard with the containing app in the background. Confirm the last
sentence is inserted, a failed decode remains retryable, and no jetsam event
occurs. Also exercise model retirement with installed older models and the new
Omnilingual download on physical iOS and Android devices.

### Oruk Fourier 2B (English)

The optional [Fourier pack](https://huggingface.co/oruk/oruk-fourier-2b) uses
the existing Qwen3-ASR engine. It downloads 2.41 GB once. The two external ONNX
data files must stay beside the encoder and decoder. Oruk distributes the
weights under [CC BY-NC 4.0](https://creativecommons.org/licenses/by-nc/4.0/);
Oruk additionally permits [local workplace dictation in VocaPhone](https://huggingface.co/oruk/oruk-fourier-2b#vocaphone-local-workplace-dictation), including commercial work. Other commercial uses require separate permission. The picker offers the model on
devices with at least 8 GB RAM and leaves its ratings blank pending comparable
on-device measurements.
