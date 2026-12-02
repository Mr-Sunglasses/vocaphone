# Writing check: grammar coverage by kind of mistake

What Writing check (the keyboards' Writing check button, the Writing check
screen and Fix grammar's typed-text check) catches, measured per kind of
mistake rather than as one number. The older benchmark sets are mostly
spelling and agreement; this audit adds two sets that cover fifteen kinds of
grammar mistake, each with correct look-alike lines so the false-flag rate is
measured beside the catch rate.

| Set | Lines | Written |
|---|---|---|
| `tools/grammar-eval/categories_en.jsonl` | 15 kinds × (25 mistakes + 15 correct) = 600 | Before any rule changed; the rule pack below was then written against it |
| `tools/grammar-eval/categories_heldout_en.jsonl` | 15 kinds × (10 mistakes + 10 correct) = 300 | After the rule pack, and never tuned on: the honest number |

All sentences are our own (no public dataset, so no licence question). Each
line has a `type` (the kind of mistake); a correct line's `input` equals its
`expected`. Where two fixes are both right, the expected one follows
`typed_en.jsonl`: a missing "be" or "have" is fixed as a contraction ("I'm
going", "she's been"), and a run-on becomes two sentences ("It was late. We
went home.").

`WritingBenchmarkTest` runs both sets in every configuration and writes a
per-kind table to `android/app/build/writing-benchmark.md`; both sets have
floors (catch rate) and the 2% ceiling (correct lines flagged).

```bash
uv run --with-requirements tools/grammar-eval/requirements.txt python tools/grammar-eval/answers.py ~/.cache/vocaphone/mindtype-tagger-v2.0
just android test '*WritingBenchmarkTest'
```

## Results (2026-12-02)

"No model" is the rules, the spelling dictionary and the tagger checks: the
iOS keyboard without the app, and the F-Droid build. "Thorough" adds the
grammar model at the KEEP bias of a check the user asked for. "Before" is
`upstream/main` at 91a1c956 run on the same sets.

### Held-out set (not tuned on)

| Kind of mistake | Fixed exactly, no model | With the model (thorough) | Correct lines flagged (thorough) |
|---|---|---|---|
| Subject–verb agreement | 80% → 80% | 100% → 100% | 0 → 0 of 10 |
| Verb tense and form | 90% → 90% | 100% → 100% | 0 → 0 of 10 |
| Articles | 70% → 70% | 100% → 100% | 0 → 0 of 10 |
| Prepositions | 90% → 90% | 90% → 90% | 0 → 0 of 10 |
| Confusables (its/it's, then/than…) | 50% → 50% | 100% → 100% | 0 → 0 of 10 |
| Pronoun case | 20% → 20% | 20% → 20% | 0 → 0 of 10 |
| Countable and uncountable | 50% → **70%** | 50% → **70%** | 0 → 0 of 10 |
| Comparatives and superlatives | 70% → 70% | 70% → 70% | 1 → 1 of 10 |
| Double negatives | 70% → **90%** | 70% → **90%** | 0 → 0 of 10 |
| Apostrophes (plural, possessive) | 30% → **50%** | 40% → **50%** | 0 → 0 of 10 |
| Missing and repeated words | 40% → 40% | 40% → 40% | 1 → 1 of 10 |
| Word order | 0% → **80%** | 0% → **80%** | 0 → 0 of 10 |
| Capitalisation | 80% → 80% | 80% → 80% | 0 → 0 of 10 |
| Punctuation (question mark, commas) | 20% → **80%** | 20% → **80%** | 0 → 0 of 10 |
| Run-ons and comma splices | 0% → **40%** | 0% → **40%** | 0 → 0 of 10 |
| **All** | **50.7% → 66.7%** | **58.7% → 74.0%** | **2 → 2 of 150** |

The two correct lines flagged were flagged before too: "Wait wait, say that
again." (repeated word) and "We need more bigger rooms booked." (the model).

### The set the rules were written against

| Kind of mistake | Fixed exactly, no model | With the model (thorough) | Correct lines flagged (thorough) |
|---|---|---|---|
| Subject–verb agreement | 88% → 88% | 96% → 96% | 1 → 1 of 15 |
| Verb tense and form | 76% → 76% | 92% → 92% | 1 → 0 of 15 |
| Articles | 80% → **84%** | 88% → **92%** | 0 → 0 of 15 |
| Prepositions | 64% → **84%** | 68% → **84%** | 0 → 0 of 15 |
| Confusables (its/it's, then/than…) | 44% → **68%** | 76% → **88%** | 0 → 0 of 15 |
| Pronoun case | 28% → **40%** | 32% → **40%** | 0 → 0 of 15 |
| Countable and uncountable | 52% → **100%** | 56% → **96%** | 0 → 0 of 15 |
| Comparatives and superlatives | 68% → **88%** | 76% → **96%** | 1 → 1 of 15 |
| Double negatives | 76% → **100%** | 76% → **100%** | 2 → 0 of 15 |
| Apostrophes (plural, possessive) | 36% → **68%** | 40% → **68%** | 0 → 0 of 15 |
| Missing and repeated words | 60% → 60% | 60% → 60% | 0 → 0 of 15 |
| Word order | 8% → **72%** | 8% → **72%** | 0 → 0 of 15 |
| Capitalisation | 88% → 88% | 88% → 88% | 0 → 0 of 15 |
| Punctuation (question mark, commas) | 32% → **96%** | 32% → **96%** | 0 → 0 of 15 |
| Run-ons and comma splices | 0% → **48%** | 0% → **48%** | 0 → 0 of 15 |
| **All** | **53.3% → 77.3%** | **59.2% → 81.1%** | **5 → 2 of 225** |

These numbers flatter the rules (they were written to this set); read the
held-out table for what a user can expect.

### The older sets

No set lost anything, and no correct line in them is flagged that was not
flagged before.

| Set | No model | Thorough | Correct lines flagged (no model / thorough) |
|---|---|---|---|
| everyday (70) | 75.7% → 78.6% | 85.7% → 87.1% | – |
| heldout (200) | 71.0% → 73.5% | 82.0% → 83.5% | – |
| typed (193) | 67.4% → 68.9% | 82.4% → 82.9% | – |
| dictation errors (163) | 65.0% → 67.5% | 86.5% → 87.7% | 0% → 0%, 0% → 0% of 174 |
| clean (300), heldout_clean (150) | – | – | unchanged: 0%, 0% / 0.7%, 0.7% |

## What changed

Do no harm comes before recall. Review found correct sentences that the
first version of this work changed ("You're number one", "US women won
gold", "Has he not done enough?", "My friends book tickets online"), so every
rule that changed a correct sentence in any round was dropped rather than
narrowed again, along with every rule that rewrote on one trigger word and
an open list of nouns. What is left fires only on word sequences that no
correct sentence has.

- **Rules** (`tools/writing-rules/build_rules.py`, the "2026-12 category
  audit" pack, both ports read it): word order in questions ("Where you are
  going?"), in reported questions ("Do you know where is the station?") and of
  frequency adverbs ("He drives always fast", "I have seen never"); a joined
  subject before a verb that needs one ("Him and I went", "Me and my brother
  went"); "much"/"many" and "a few"/"a little" with listed nouns; "badder",
  "bestest", "more cheaper"; confusables in fixed contexts ("doesn't effect
  me", "can you here me", "don't no", "know weather he", "you're car is");
  plurals typed with an apostrophe ("the cat's are"); a few preposition
  collocations ("angry on me", "responsible of", "consist from", "look
  forward for"); "the" before a superlative ("is best player"). A new kind,
  `word_order`, groups the reorderings.
- **Tagger checks** (`WritingAgreement`, Kotlin and Swift): a question that
  ends in a full stop ("Can you help me." → "?"); a comma splice ("It was
  late, we went home"), left alone in text typed in lower case; a space
  before a comma. Agreement no longer treats "lay" as a present tense ("She
  lay on the couch").
- **Double negatives** no longer touch "say no" ("I didn't say no to him").

Dropped after review: a missing "be" or "have" ("He going"), joined objects
("invited my sister and I"), possessives typed as plurals ("my sisters
car"), "us girls", "to" for "too", "loose" for "lose", "there" for "their",
"enough good", "born at 1990", a missing article before a job, "wait me",
"enter in", "reach to", "close door", "go to the bed", and two clauses run
together without a comma ("The test was easy I passed"), which reads the same
as "It's funny you say that".

## Precision rules each check keeps

- **Question mark**: only when the sentence has no comma; "do" only before a
  pronoun and a verb ("Do it now." is an order); "had" never ("Had we
  known…"); "should" not before a second verb ("Should you need anything let
  me know."); "may" only before "I" or "we" ("May you be happy." is a wish);
  a question word only when its helper is not followed by another ("What is
  done is done."), the word it skips is no verb ("What matters is…"), and no
  verb, adjective or participle after the helper starts a statement ("What is
  left belongs to you.").
- **Comma splice**: the sentence starts with its subject; the comma is its
  only one; not after a two-word lead-in ("I know, I know", "I mean, it's
  fine"), "is" ("The thing is, we're late"), a verb of saying, or a short
  reply ("You're right, I was wrong", "That's fine, I'll go"); not when the
  second part is an aside ("…, I think", "…, she said").
- **Joined subjects**: only straight before a simple past or "are", "were",
  "have", "had" ("Me and my big mouth", "Marley and Me" and "Him and his sister
  both at home" are left alone).

About 165 correct sentences aimed at the rules' trigger words (wishes,
titles, fragments, slang, idioms: "You're number one", "Me and you against
the world", "He stood there phone in hand", "What's she doing?") are in the
shared fixtures (`assets/grammar/writing_fixtures.json`), and both ports must
leave every one of them unchanged.

## What it still misses

Everything dropped above, and from the held-out set: agreement across "to
the car" and collective nouns ("The keys to the car is"); "I've wrote";
"married with"; "your right"; "between him and I"; mass nouns outside the
list ("too many work"); superlatives outside the list ("most kindest"); a
capital after a full stop in otherwise mixed text ("…time. thanks again");
"may" the month; comma splices after a negative or an opening clause ("I
can't come tonight, I have to work").

## Caveats

- One author wrote both sets and the rules; the held-out set was written
  after the rules but by the same person. A blind set from someone else would
  be a fairer test.
- 10 to 25 lines per kind: one line is 4 to 10 points.
- Exact match is strict: "You were right, I was wrong." counts as a miss even
  though leaving a short splice alone is a fair choice.
- The model's half comes from `answers.json` (ONNX Runtime does not run in a
  JVM test); regenerate it whenever a set changes.
