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
| Articles | 70% → **90%** | 100% → 100% | 0 → 0 of 10 |
| Prepositions | 90% → 90% | 90% → 90% | 0 → 0 of 10 |
| Confusables (its/it's, then/than…) | 50% → **70%** | 100% → 100% | 0 → 0 of 10 |
| Pronoun case | 20% → **60%** | 20% → **60%** | 0 → 0 of 10 |
| Countable and uncountable | 50% → **70%** | 50% → **70%** | 0 → 0 of 10 |
| Comparatives and superlatives | 70% → 70% | 70% → 70% | 1 → 1 of 10 |
| Double negatives | 70% → **90%** | 70% → **90%** | 0 → 0 of 10 |
| Apostrophes (plural, possessive) | 30% → **80%** | 40% → **90%** | 0 → 0 of 10 |
| Missing and repeated words | 40% → **100%** | 40% → **100%** | 1 → 1 of 10 |
| Word order | 0% → **90%** | 0% → **90%** | 0 → 0 of 10 |
| Capitalisation | 80% → 80% | 80% → 80% | 0 → 0 of 10 |
| Punctuation (question mark, commas) | 20% → **80%** | 20% → **80%** | 0 → 0 of 10 |
| Run-ons and comma splices | 0% → **60%** | 0% → **60%** | 0 → 0 of 10 |
| **All** | **50.7% → 80.0%** | **58.7% → 85.3%** | **2 → 2 of 150** |

The two correct lines flagged were flagged before too: "Wait wait, say that
again." (repeated word) and "We need more bigger rooms booked." (the model).

### The set the rules were written against

| Kind of mistake | Fixed exactly, no model | With the model (thorough) | Correct lines flagged (thorough) |
|---|---|---|---|
| Subject–verb agreement | 88% → 88% | 96% → 96% | 1 → 1 of 15 |
| Verb tense and form | 76% → 76% | 92% → 92% | 1 → 0 of 15 |
| Articles | 80% → 100% | 88% → 100% | 0 → 0 of 15 |
| Prepositions | 64% → 100% | 68% → 100% | 0 → 0 of 15 |
| Confusables | 44% → 92% | 76% → 96% | 0 → 0 of 15 |
| Pronoun case | 28% → 88% | 32% → 88% | 0 → 0 of 15 |
| Countable and uncountable | 52% → 100% | 56% → 96% | 0 → 0 of 15 |
| Comparatives and superlatives | 68% → 100% | 76% → 100% | 1 → 1 of 15 |
| Double negatives | 76% → 100% | 76% → 100% | 2 → 0 of 15 |
| Apostrophes | 36% → 88% | 40% → 88% | 0 → 0 of 15 |
| Missing and repeated words | 60% → 96% | 60% → 92% | 0 → 0 of 15 |
| Word order | 8% → 88% | 8% → 88% | 0 → 0 of 15 |
| Capitalisation | 88% → 88% | 88% → 88% | 0 → 0 of 15 |
| Punctuation | 32% → 96% | 32% → 96% | 0 → 0 of 15 |
| Run-ons and comma splices | 0% → 64% | 0% → 64% | 0 → 0 of 15 |
| **All** | **53.3% → 90.9%** | **59.2% → 92.3%** | **5 → 2 of 225** |

These numbers flatter the rules (they were written to this set); read the
held-out table for what a user can expect.

### The older sets

No set lost anything, and no correct line in them is flagged that was not
flagged before.

| Set | No model | Thorough | Correct lines flagged (no model / thorough) |
|---|---|---|---|
| everyday (70) | 75.7% → 78.6% | 85.7% → 85.7% | – |
| heldout (200) | 71.0% → 75.0% | 82.0% → 84.5% | – |
| typed (193) | 67.4% → 72.5% | 82.4% → 85.0% | – |
| dictation errors (163) | 65.0% → 73.0% | 86.5% → 90.8% | 0% → 0%, 0% → 0% of 174 |
| clean (300), heldout_clean (150) | – | – | unchanged: 0%, 0% / 0.7%, 0.7% |

## What changed

- **Rules** (`tools/writing-rules/build_rules.py`, the "2026-12 category
  audit" pack, both ports read it): word order in questions ("Where you are
  going?"), in reported questions ("Do you know where is the station?") and of
  frequency adverbs ("He drives always fast", "I have seen never"); joined
  subjects and objects ("Me and my brother play", "invited my sister and I");
  "much"/"many" and "a few"/"a little"; "more cheaper", "badder", "bestest";
  confusables in fixed contexts ("don't loose", "doesn't effect me", "to by",
  "is to tired"); possessives typed as plurals ("my sisters car") and plurals
  typed with an apostrophe ("the cat's are"); a missing "be" or "have" ("He
  going", "She been"); a dozen preposition collocations; a missing article
  before a job ("He is engineer"). The pack runs ahead of the older rules. A
  new kind, `word_order`, groups its reorderings.
- **Tagger checks** (`WritingAgreement`, Kotlin and Swift): a question that
  ends in a full stop ("Can you help me." → "?"); a comma splice or two
  clauses run together after an adjective ("It was late, we went home", "The
  test was easy I passed"), both left alone in text typed in lower case; a
  space before a comma. Agreement no longer treats "lay" as a present tense
  ("She lay on the couch") or reads across a run-on.
- **Double negatives** no longer touch "say no" ("I didn't say no to him").

## Precision rules each check keeps

What each new check deliberately leaves alone, so a correct sentence is not
flagged:

- **Question mark**: only when the sentence has no comma; "do" only before a
  pronoun and a verb ("Do it now." is an order); "had" never ("Had we
  known…"); "should" not before a second verb ("Should you need anything let
  me know."); a question word only when its helper is not followed by another
  ("What is done is done."), the word it skips is no verb ("What matters
  is…"), and no verb, adjective or participle after the helper starts a
  statement ("What is left belongs to you.").
- **Comma splice**: the sentence starts with its subject; the comma is its
  only one; not after a two-word lead-in ("I know, I know", "I mean, it's
  fine"), a verb of saying, or a short reply ("You're right, I was wrong",
  "That's fine, I'll go"); not when the second part is an aside ("…, I think").
- **Run-on without a comma**: only after an adjective that takes no clause
  ("I'm sure I can" is right) and is not after "so" or "such" ("so cold I
  left"); never after a verb such as "realize" or "know" that takes the next
  clause ("I've realized now she's working").
- **Joined objects** ("to John and I"): only when "I" ends the sentence or a
  word that cannot start a clause follows ("We went to Paris and I loved it"
  is right); a time word such as "later" counts only at the end ("We spoke
  to John and I later called Mary" is right).
- **Missing "be"** ("He going"): not after "and" or "or" ("Are John and I
  going together?").
- **"born at"**: only before a year ("born at 32 weeks" is right).
- **Missing article before a job**: not before a word that makes it a
  compound ("I am student teaching this year").
- **Possessives** ("my sisters car"): not after a verb with two objects ("I
  gave my friends money"); a thing that is also a verb ("book", "house",
  "name") only before "is", "was" and the like, or at the end ("My friends
  book tickets online" is right).

A sweep of about 165 correct sentences aimed at the new rules' trigger
words (wishes such as "May you be happy", "You're number one", "Me and my
big mouth", "Marley and Me", "He stood there phone in hand", "It is to young
people that…", "What's she doing?") is in the shared fixtures, and none of
them is changed. Each rule that touched one was narrowed: "you're" before a
noun only before a verb or at the end after a verb or preposition, a joined
pronoun only before a plural verb, "May" a question only before "I" or "we",
and "to" for "too" only before the end, "to", "for" and the like.

## What it still misses

From the held-out set: agreement across "to the car" and collective nouns
("The keys to the car is"); "I've wrote"; "married with"; "your right";
"between him and I"; "us parents"; mass nouns outside the list ("too many
work"); superlatives outside the list ("most kindest"); a capital after a
full stop in otherwise mixed text ("…time. thanks again"); "may" the month;
comma splices after a negative or an opening clause ("I can't come tonight, I
have to work"). Run-ons after a noun ("I love this song it makes me happy")
are left alone on purpose: "the song it plays" and "the way it works" look
the same to the tagger.

## Caveats

- One author wrote both sets and the rules; the held-out set was written
  after the rules but by the same person. A blind set from someone else would
  be a fairer test.
- 10 to 25 lines per kind: one line is 4 to 10 points.
- Exact match is strict: "You were right, I was wrong." counts as a miss even
  though leaving a short splice alone is a fair choice.
- The model's half comes from `answers.json` (ONNX Runtime does not run in a
  JVM test); regenerate it whenever a set changes.
