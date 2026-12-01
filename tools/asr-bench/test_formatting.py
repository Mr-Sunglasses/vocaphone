"""Checks for formatting.py, the punctuation and capital scores.

The first cases are VocaMac's `TranscriptScoringTests`, so the two ports
count the same thing.

    python3 -m unittest discover -s tools/asr-bench -p 'test_*.py'
"""

from __future__ import annotations

import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import formatting  # noqa: E402
from formatting import Formatting, MarkAgreement  # noqa: E402


class SurfaceWordsTest(unittest.TestCase):
    def words(self, text: str) -> list[tuple[str, str | None]]:
        return [(word.text, word.mark) for word in formatting.surface_words(text)]

    def test_marks_attach_to_the_word_before(self) -> None:
        self.assertEqual(
            self.words("Yes, today. Really?! OK: fine; done"),
            [("Yes", ","), ("today", "."), ("Really", "?"), ("OK", ":"), ("fine", ";"), ("done", None)],
        )

    def test_only_the_first_mark_counts(self) -> None:
        self.assertEqual(self.words("wait... what?!"), [("wait", "."), ("what", "?")])

    def test_apostrophes_stay_inside_words(self) -> None:
        self.assertEqual(self.words("I’m 'here' don't"), [("I'm", None), ("here", None), ("don't", None)])

    def test_hyphens_and_slashes_split(self) -> None:
        self.assertEqual(self.words("Wi-Fi and/or"), [("Wi", None), ("Fi", None), ("and", None), ("or", None)])

    def test_a_comma_between_digits_is_a_separator(self) -> None:
        self.assertEqual(self.words("1,000 people, 5% more"), [("1000", None), ("people", ","), ("5", None), ("percent", None), ("more", None)])

    def test_a_decimal_point_splits_and_marks(self) -> None:
        # As VocaMac's tokenizer has it: "3.5" is two words, the first marked.
        self.assertEqual(self.words("3.5"), [("3", "."), ("5", None)])


class AlignmentTest(unittest.TestCase):
    def test_steps_cover_both_lists_in_order(self) -> None:
        steps = formatting.alignment(["a", "b", "c", "d"], ["a", "x", "c", "e", "d"])
        self.assertEqual(
            steps,
            [("match", 0, 0), ("substitution", 1, 1), ("match", 2, 2), ("insertion", None, 3), ("match", 3, 4)],
        )

    def test_empty_sides(self) -> None:
        self.assertEqual(formatting.alignment([], ["a"]), [("insertion", None, 0)])
        self.assertEqual(formatting.alignment(["a"], []), [("deletion", 0, None)])
        self.assertEqual(formatting.alignment([], []), [])

    def test_a_tie_prefers_substitution(self) -> None:
        self.assertEqual(formatting.alignment(["a"], ["b"]), [("substitution", 0, 0)])


class FormattingTest(unittest.TestCase):
    def test_shared_words_only(self) -> None:
        result = formatting.formatting("Send it to Priya. Thanks!", "send it to Priya, thanks.")
        # Reference marks: "Priya." and "Thanks!"; hypothesis: "Priya," and "thanks.".
        self.assertEqual(result.punctuation, MarkAgreement(2, 2, 0))
        # Capitals: reference Send, Priya, Thanks; hypothesis Priya.
        self.assertEqual(result.capitalization, MarkAgreement(3, 1, 1))
        # Marks on both sides that never agree score 0, not n/a.
        self.assertEqual(result.punctuation.f1, 0)
        self.assertEqual(MarkAgreement(reference=2).f1, 0)
        self.assertEqual(MarkAgreement(hypothesis=1).f1, 0)
        self.assertIsNone(MarkAgreement().f1)
        self.assertEqual(result.capitalization.precision, 1)
        self.assertAlmostEqual(result.capitalization.recall, 1 / 3)

    def test_perfect(self) -> None:
        result = formatting.formatting("Yes, today.", "Yes, today.")
        self.assertEqual(result.punctuation.f1, 1)
        self.assertEqual(result.capitalization.f1, 1)
        self.assertEqual(result.aligned_words, 2)

    def test_a_pause_written_as_a_stop(self) -> None:
        paused = formatting.formatting(
            "I was going to call her, but the line was busy. Then I left.",
            "I was going to call her. But the line was busy, then I left.",
        )
        self.assertEqual(paused.false_stops, 1)
        self.assertEqual(paused.missed_stops, 1)
        self.assertEqual(paused.wrong_capitals, 1)
        self.assertEqual(paused.missed_capitals, 1)
        self.assertEqual((paused + paused).false_stops, 2)
        self.assertEqual((paused + paused).punctuation, paused.punctuation + paused.punctuation)

    def test_a_misheard_word_carries_no_score(self) -> None:
        misheard = formatting.formatting("Call Jatin.", "Call Jathin.")
        self.assertEqual(misheard.punctuation.reference, 0)
        self.assertEqual(misheard.aligned_words, 1)

    def test_a_question_mark_for_a_stop_is_neither_false_nor_missed(self) -> None:
        result = formatting.formatting("Is it done. Yes.", "Is it done? Yes.")
        self.assertEqual((result.false_stops, result.missed_stops), (0, 0))
        self.assertEqual(result.punctuation, MarkAgreement(2, 2, 1))

    def test_a_stop_for_a_question_mark_is_not_a_false_stop(self) -> None:
        # Only a reference comma or nothing makes a stop false.
        result = formatting.formatting("Can you check the logs?", "Can you check the. Logs.")
        self.assertEqual(result.false_stops, 1)
        self.assertEqual(result.wrong_capitals, 1)
        self.assertEqual(result.punctuation, MarkAgreement(1, 2, 0))

    def test_formatting_adds_up(self) -> None:
        total = Formatting()
        for reference, hypothesis in [("Yes, today.", "yes today"), ("No.", "No.")]:
            total += formatting.formatting(reference, hypothesis)
        self.assertEqual(total.aligned_words, 3)
        self.assertEqual(total.punctuation, MarkAgreement(3, 1, 1))
        self.assertEqual(total.missed_stops, 1)
        self.assertEqual(total.missed_capitals, 1)


class PauseStopsTest(unittest.TestCase):
    PAUSES = [
        {"after": 1, "seconds": 1.5, "kind": "comma"},
        {"after": 4, "seconds": 1.2, "kind": "clause"},
        {"after": 5, "seconds": 0.8, "kind": "sentence"},
    ]

    def test_stops_are_counted_by_kind(self) -> None:
        reference = "Call her, but check the logs. Thanks."
        stops = formatting.pause_stops(reference, "Call her. But check the. Logs. Thanks.", self.PAUSES)
        self.assertEqual(stops.heard, {"comma": 1, "clause": 1})
        self.assertEqual(stops.stopped, {"comma": 1, "clause": 1})
        clean = formatting.pause_stops(reference, reference, self.PAUSES)
        self.assertEqual(clean.stopped, {})
        self.assertEqual((stops + clean).heard, {"comma": 2, "clause": 2})

    def test_a_misheard_word_is_not_counted(self) -> None:
        stops = formatting.pause_stops("Call her, but check the logs. Thanks.", "Call hair. But check a logs.", self.PAUSES)
        self.assertEqual(stops.heard, {})


class PunctuatedReferenceTest(unittest.TestCase):
    def test_which_references_are_punctuated(self) -> None:
        self.assertEqual(formatting.punctuated_reference({"language": "en", "text": "A b.", "punctuated": "X y."}), "X y.")
        self.assertEqual(formatting.punctuated_reference({"language": "en", "text": "Ask Kanishk."}), "Ask Kanishk.")
        # LibriSpeech as shipped: capitals, no marks.
        self.assertIsNone(formatting.punctuated_reference({"language": "en", "text": "HE BEGAN A CONFUSED COMPLAINT"}))
        self.assertIsNone(formatting.punctuated_reference({"language": "en", "text": "all lowercase words"}))
        self.assertIsNone(formatting.punctuated_reference({"language": "hi", "text": "Mixed Case."}))


if __name__ == "__main__":
    unittest.main()
