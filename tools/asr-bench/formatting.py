"""Punctuation and capital scores for a transcript against a punctuated reference.

A port of VocaMac's `TranscriptScoring.formatting` (and the `surfaceWords`
tokenizer it relies on), so both apps and VocaMac count the same thing:

- the mark after each word (`. , ? ! : ;`): precision, recall and F1, where a
  hypothesis mark agrees only when it is the same mark;
- a capital first letter: precision, recall and F1;
- four error counts: false stops (a `.` where the reference has no mark or a
  comma, usually a pause written as a sentence end), missed stops (a sentence
  end written as nothing or a comma), wrong capitals ("her. But") and missed
  capitals (a sentence start, a name or "I" written in lowercase).

Only words the alignment matches are scored, so a misheard word is not also a
punctuation error. Every result is a set of counts that add up across a
corpus. Meaningful only when the reference itself is punctuated.

Standard library only.
"""

from __future__ import annotations

from dataclasses import dataclass, field

# The marks `SurfaceWord.mark` records.
SENTENCE_MARKS = frozenset(".,?!:;")
APOSTROPHES = frozenset("‘’ʼ`'")
WORD_BREAKS = frozenset("-‐‑‒–—/")


@dataclass
class SurfaceWord:
    """One word as written: its spelling, case kept, and the first sentence
    mark between it and the next word, if any."""

    text: str
    mark: str | None = None

    @property
    def is_capitalized(self) -> bool:
        return self.text[:1].isupper()


def surface_words(text: str) -> list[SurfaceWord]:
    """The words of `text`, split as VocaMac's `WordErrorRate.surfaceWords`
    splits them: curly quotes and apostrophes straightened and kept inside a
    word ("don't") but not around one; hyphens and slashes split words; a comma
    between digits is a thousands separator ("1,000"); "%" reads as "percent";
    any other character that is not a letter or digit ends a word."""
    words: list[SurfaceWord] = []
    current: list[str] = []

    def finish() -> None:
        trimmed = "".join(current).strip("'")
        if trimmed:
            words.append(SurfaceWord(trimmed))
        current.clear()

    def mark_last(mark: str) -> None:
        if words and words[-1].mark is None:
            words[-1].mark = mark

    for index, character in enumerate(text):
        if character in APOSTROPHES:
            current.append("'")
        elif character in WORD_BREAKS:
            finish()
        elif character == "%":
            finish()
            words.append(SurfaceWord("percent"))
        elif character == ",":
            between = 0 < index < len(text) - 1 and text[index - 1].isnumeric() and text[index + 1].isnumeric()
            if between and current:
                continue
            finish()
            mark_last(character)
        elif character.isalpha() or character.isnumeric():
            current.append(character)
        else:
            finish()
            if character in SENTENCE_MARKS:
                mark_last(character)
    finish()
    return words


# One alignment step: ("match" | "substitution", ref, hyp), ("deletion", ref,
# None) or ("insertion", None, hyp), by word index.
Step = tuple[str, "int | None", "int | None"]


def alignment(reference: list[str], hypothesis: list[str]) -> list[Step]:
    """The minimum-edit alignment of two word lists, in order. Ties go to a
    substitution, then a deletion, then an insertion, as VocaMac breaks them,
    so the steps count the same substitutions, deletions and insertions."""
    rows, columns = len(reference), len(hypothesis)
    width = columns + 1
    cost = [0] * ((rows + 1) * width)
    # 0 match, 1 substitution, 2 deletion (up), 3 insertion (left).
    direction = [0] * ((rows + 1) * width)
    for row in range(1, rows + 1):
        cost[row * width] = row
        direction[row * width] = 2
    for column in range(1, columns + 1):
        cost[column] = column
        direction[column] = 3
    for row in range(1, rows + 1):
        for column in range(1, columns + 1):
            here = row * width + column
            diagonal = (row - 1) * width + column - 1
            if reference[row - 1] == hypothesis[column - 1]:
                cost[here] = cost[diagonal]
                direction[here] = 0
                continue
            best, step = cost[diagonal] + 1, 1
            if cost[here - width] + 1 < best:
                best, step = cost[here - width] + 1, 2
            if cost[here - 1] + 1 < best:
                best, step = cost[here - 1] + 1, 3
            cost[here], direction[here] = best, step
    steps: list[Step] = []
    row, column = rows, columns
    while row > 0 or column > 0:
        step = direction[row * width + column]
        if step == 0 and row > 0 and column > 0:
            steps.append(("match", row - 1, column - 1))
            row, column = row - 1, column - 1
        elif step == 1 and row > 0 and column > 0:
            steps.append(("substitution", row - 1, column - 1))
            row, column = row - 1, column - 1
        elif step == 2 and row > 0:
            steps.append(("deletion", row - 1, None))
            row -= 1
        else:
            steps.append(("insertion", None, column - 1))
            column -= 1
    steps.reverse()
    return steps


@dataclass
class MarkAgreement:
    """Precision and recall of one kind of mark over the words both texts share."""

    # Shared words the reference marks.
    reference: int = 0
    # Shared words the hypothesis marks.
    hypothesis: int = 0
    # Shared words both mark the same way.
    agreements: int = 0

    @property
    def precision(self) -> float | None:
        return self.agreements / self.hypothesis if self.hypothesis else None

    @property
    def recall(self) -> float | None:
        return self.agreements / self.reference if self.reference else None

    @property
    def f1(self) -> float | None:
        """None only when neither text marks a shared word. Marks on one side
        with no agreement score 0, so missing every mark is not hidden as n/a."""
        if not self.reference and not self.hypothesis:
            return None
        if not self.agreements or self.precision is None or self.recall is None:
            return 0.0
        return 2 * self.precision * self.recall / (self.precision + self.recall)

    def __add__(self, other: MarkAgreement) -> MarkAgreement:
        return MarkAgreement(
            self.reference + other.reference,
            self.hypothesis + other.hypothesis,
            self.agreements + other.agreements,
        )


@dataclass
class Formatting:
    """How a hypothesis punctuates and capitalizes the words it shares with
    the reference."""

    punctuation: MarkAgreement = field(default_factory=MarkAgreement)
    capitalization: MarkAgreement = field(default_factory=MarkAgreement)
    # A full stop where the reference has no mark or a comma ("call her. But").
    false_stops: int = 0
    # A full stop in the reference written as nothing or a comma.
    missed_stops: int = 0
    # A capital on a word the reference writes in lowercase.
    wrong_capitals: int = 0
    # A lowercase word the reference capitalizes.
    missed_capitals: int = 0
    # Words both texts share: what every count above is out of.
    aligned_words: int = 0

    def __add__(self, other: Formatting) -> Formatting:
        return Formatting(
            self.punctuation + other.punctuation,
            self.capitalization + other.capitalization,
            self.false_stops + other.false_stops,
            self.missed_stops + other.missed_stops,
            self.wrong_capitals + other.wrong_capitals,
            self.missed_capitals + other.missed_capitals,
            self.aligned_words + other.aligned_words,
        )


def formatting(reference: str, hypothesis: str) -> Formatting:
    expected_words = surface_words(reference)
    actual_words = surface_words(hypothesis)
    steps = alignment([w.text.lower() for w in expected_words], [w.text.lower() for w in actual_words])
    result = Formatting()
    for kind, ref_index, hyp_index in steps:
        if kind != "match":
            continue
        expected, actual = expected_words[ref_index], actual_words[hyp_index]
        result.aligned_words += 1
        if expected.mark is not None:
            result.punctuation.reference += 1
        if actual.mark is not None:
            result.punctuation.hypothesis += 1
        if expected.mark is not None and expected.mark == actual.mark:
            result.punctuation.agreements += 1
        if expected.is_capitalized:
            result.capitalization.reference += 1
        if actual.is_capitalized:
            result.capitalization.hypothesis += 1
        if expected.is_capitalized and actual.is_capitalized:
            result.capitalization.agreements += 1
        expected_soft = expected.mark in (None, ",")
        actual_soft = actual.mark in (None, ",")
        if actual.mark == "." and expected_soft:
            result.false_stops += 1
        if expected.mark == "." and actual_soft:
            result.missed_stops += 1
        if actual.is_capitalized and not expected.is_capitalized:
            result.wrong_capitals += 1
        if expected.is_capitalized and not actual.is_capitalized:
            result.missed_capitals += 1
    return result


def punctuated_reference(clip: dict) -> str | None:
    """The clip's punctuated reference, or None when it has none.

    `punctuated` when the manifest gives one (LibriSpeech-PC for the
    LibriSpeech sets; the script itself for `pauses-en`). Otherwise the
    reference text, if it is English written in mixed case (`vocab-en`): a
    reference in capitals with no marks, as LibriSpeech ships, says nothing
    about punctuation.
    """
    if clip.get("language") != "en":
        return None
    if clip.get("punctuated"):
        return clip["punctuated"]
    text = clip.get("text") or ""
    if any(c.islower() for c in text) and any(c.isupper() for c in text):
        return text
    return None


@dataclass
class PauseStops:
    """For a clip spoken with pauses (`pauses-en`): of the pauses of each
    kind whose word the hypothesis shares, how many it ended with a sentence
    mark (`.`, `?` or `!`) the reference does not have there."""

    # kind -> pauses whose word was matched
    heard: dict[str, int] = field(default_factory=dict)
    # kind -> of those, written as a sentence end
    stopped: dict[str, int] = field(default_factory=dict)

    def __add__(self, other: PauseStops) -> PauseStops:
        kinds = set(self.heard) | set(other.heard)
        return PauseStops(
            {k: self.heard.get(k, 0) + other.heard.get(k, 0) for k in kinds},
            {k: self.stopped.get(k, 0) + other.stopped.get(k, 0) for k in kinds},
        )


def pause_stops(reference: str, hypothesis: str, pauses: list[dict]) -> PauseStops:
    """`pauses` as `prepare.py` writes them: `after` is the index of the
    reference word (split at spaces) the pause follows. A `sentence` pause
    already ends a sentence, so only `clause` and `comma` pauses are counted."""
    expected_words = surface_words(reference)
    actual_words = surface_words(hypothesis)
    # `after` counts words split at spaces; it is a surface-word index only
    # when the two splits agree, which the pauses-en script keeps true.
    if len(expected_words) != len(reference.split()):
        return PauseStops()
    steps = alignment([w.text.lower() for w in expected_words], [w.text.lower() for w in actual_words])
    matched = {ref: hyp for kind, ref, hyp in steps if kind == "match"}
    result = PauseStops()
    for pause in pauses:
        kind = pause["kind"]
        if kind == "sentence" or pause["after"] not in matched:
            continue
        result.heard[kind] = result.heard.get(kind, 0) + 1
        if actual_words[matched[pause["after"]]].mark in (".", "?", "!"):
            result.stopped[kind] = result.stopped.get(kind, 0) + 1
    return result
