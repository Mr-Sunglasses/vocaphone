#!/usr/bin/env python3
"""Score what the benchmark decoded against the reference transcripts.

    uv run --with-requirements tools/asr-bench/requirements.txt \\
        python tools/asr-bench/score.py                       # every tag and model
    ... score.py --tag baseline --compare vad-split           # two runs side by side

Reads `<dir>/results/<tag>/<model>/<set>.<path>.jsonl`, written by
`AccuracyBenchmarkTests`, and the matching `sets/<set>/manifest.jsonl`.

English uses the Whisper English normaliser, as the Open ASR Leaderboard does,
so casing, punctuation, spelled-out numbers and British spellings are not
counted as errors. Hindi keeps its vowel signs: Whisper's basic normaliser
strips combining marks, which turns different Devanagari words into the same
string. It reports character error rate beside WER, since Hindi word
boundaries vary between transcribers.

`raw` is the model's text; `finished` is what the keyboard types after the
app's own repair, digits and styling. A gap between the two is the finishing
stage gaining or losing words.

A run made with a control vocabulary (`VOCA_ASR_BENCH_FINISH_VOCABULARY` on
iOS, `finish_vocabulary` on Android) also carries `finishedVocabulary`: the
same decode finished with that vocabulary. A second table compares it with
`finished`, and counts the clips it changed. On speech that names none of the
terms, every change is a false correction.

A set whose clips list `terms` (`vocab-en`) also reports term accuracy: the
share of those terms' uses in the reference that the text spells exactly,
case included ("PostgreSQL", not "Postgres QL" or "postgresql"). WER cannot
show this. Its normaliser lowercases, and a name is one word among many.

Clips with a punctuated reference (`pauses-en`, `vocab-en`, and the
LibriSpeech clips LibriSpeech-PC covers) also get a punctuation table, raw
and finished, from `formatting.py`: precision, recall and F1 of the mark
after each shared word (`. , ? ! : ;`), capital F1, and four counts: false
stops, missed stops, wrong capitals and missed capitals. Clips that list
their `pauses` (`pauses-en`) add how many mid-clause and after-comma pauses
were written as a sentence end. WER is unchanged by any of it; it is scored
against `text` as before.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import unicodedata
from collections import defaultdict
from pathlib import Path

import formatting
import jiwer
import vocab
from whisper_normalizer.english import EnglishTextNormalizer

DEFAULT_DIR = Path(os.environ.get("VOCA_ASR_BENCH_DIR") or Path.home() / ".cache/vocaphone/asr-bench")
ENGLISH = EnglishTextNormalizer()


def normalise(text: str, language: str) -> str:
    if language == "en":
        return ENGLISH(text)
    text = unicodedata.normalize("NFC", text).lower()
    # Drop punctuation and symbols, keep letters, digits and combining marks.
    text = "".join(" " if unicodedata.category(c)[0] in "PSZ" else c for c in text)
    return re.sub(r"\s+", " ", text).strip()


def load_jsonl(path: Path) -> list[dict]:
    """Every complete record. A last line cut short by an interrupted run is
    skipped; the runner trims it before it resumes."""
    lines = [line for line in path.read_text().splitlines() if line.strip()]
    records = []
    for index, line in enumerate(lines):
        try:
            records.append(json.loads(line))
        except json.JSONDecodeError:
            if index != len(lines) - 1:
                raise
    return records


def score(results: Path, manifest: Path, only: set[str] | None = None) -> dict | None:
    references = {clip["id"]: clip for clip in load_jsonl(manifest)}
    hypotheses = [h for h in load_jsonl(results) if h["id"] in references and (only is None or h["id"] in only)]
    if not hypotheses:
        return None
    language = references[hypotheses[0]["id"]]["language"]
    row: dict = {"clips": len(hypotheses), "language": language}
    refs = [normalise(references[h["id"]]["text"], language) for h in hypotheses]
    for field in ("raw", "finished"):
        hyps = [normalise(h[field], language) for h in hypotheses]
        # jiwer refuses an empty reference; no clip has one, but guard anyway.
        pairs = [(r, h) for r, h in zip(refs, hyps) if r]
        output = jiwer.process_words([r for r, _ in pairs], [h for _, h in pairs])
        row[f"{field}_wer"] = output.wer * 100
        row[f"{field}_sub"] = output.substitutions
        row[f"{field}_del"] = output.deletions
        row[f"{field}_ins"] = output.insertions
        if language != "en":
            row[f"{field}_cer"] = jiwer.cer([r for r, _ in pairs], [h for _, h in pairs]) * 100
        if any("terms" in references[h["id"]] for h in hypotheses):
            spelled = expected = 0
            for h in hypotheses:
                clip = references[h["id"]]
                hit, total = vocab.term_hits(clip["text"], h[field], clip.get("terms", []))
                spelled, expected = spelled + hit, expected + total
            row[f"{field}_terms"] = spelled / expected * 100 if expected else 0.0
    punctuated = [(formatting.punctuated_reference(references[h["id"]]), h) for h in hypotheses]
    punctuated = [(reference, h) for reference, h in punctuated if reference]
    if punctuated:
        row["format_clips"] = len(punctuated)
        for field in ("raw", "finished"):
            total = formatting.Formatting()
            for reference, h in punctuated:
                total += formatting.formatting(reference, h[field])
            row[f"{field}_format"] = total
    paused = [(formatting.punctuated_reference(references[h["id"]]), h) for h in hypotheses]
    paused = [(reference, h) for reference, h in paused if reference and references[h["id"]].get("pauses")]
    if paused:
        for field in ("raw", "finished"):
            stops = formatting.PauseStops()
            for reference, h in paused:
                stops += formatting.pause_stops(reference, h[field], references[h["id"]]["pauses"])
            row[f"{field}_pauses"] = stops
    controlled = [h for h in hypotheses if h.get("finishedVocabulary") is not None]
    if controlled:
        # Both columns from the same records: a run resumed with the control
        # switched on has it for only some clips, and comparing that subset
        # with every clip's finished text would measure different speech.
        triples = [
            (
                normalise(references[h["id"]]["text"], language),
                normalise(h["finished"], language),
                normalise(h["finishedVocabulary"], language),
            )
            for h in controlled
        ]
        triples = [t for t in triples if t[0]]
        row["control_clips"] = len(controlled)
        row["control_baseline_wer"] = jiwer.wer([r for r, _, _ in triples], [f for _, f, _ in triples]) * 100
        row["control_wer"] = jiwer.wer([r for r, _, _ in triples], [c for _, _, c in triples]) * 100
        row["control_changed"] = sum(1 for h in controlled if h["finishedVocabulary"] != h["finished"])
    row["empty"] = sum(1 for h in hypotheses if not h["raw"].strip())
    row["empty_windows"] = sum(h.get("emptyWindows", 0) for h in hypotheses)
    audio = sum(references[h["id"]]["seconds"] for h in hypotheses)
    row["rtf"] = sum(h["milliseconds"] for h in hypotheses) / 1000 / audio if audio else 0
    return row


def collect(root: Path, tag: str) -> dict[tuple[str, str, str], dict]:
    table = {}
    for results in sorted((root / "results" / tag).glob("*/*.jsonl")):
        model = results.parent.name
        set_name, path = results.name.removesuffix(".jsonl").rsplit(".", 1)
        row = score(results, root / "sets" / set_name / "manifest.jsonl")
        if row:
            table[(model, set_name, path)] = row
    return table


def print_table(tag: str, table: dict) -> None:
    print(f"\n### {tag}\n")
    print("| Model | Set | Path | Clips | WER raw | WER finished | CER finished | Terms raw | Terms finished | Sub / Del / Ins (finished) | Empty | RTF |")
    print("|---|---|---|---|---|---|---|---|---|---|---|---|")
    for (model, set_name, path), row in sorted(table.items()):
        cer = f"{row['finished_cer']:.2f}" if "finished_cer" in row else ""
        terms = [f"{row[f'{field}_terms']:.1f}" if f"{field}_terms" in row else "" for field in ("raw", "finished")]
        print(
            f"| {model} | {set_name} | {path} | {row['clips']} | {row['raw_wer']:.2f} | "
            f"{row['finished_wer']:.2f} | {cer} | {terms[0]} | {terms[1]} | "
            f"{row['finished_sub']} / {row['finished_del']} / {row['finished_ins']} | "
            f"{row['empty']} | {row['rtf']:.3f} |"
        )
    print_formatting(tag, table)
    controlled = {key: row for key, row in table.items() if "control_wer" in row}
    if controlled:
        print(f"\n### {tag}: finished again with the control vocabulary\n")
        print("| Model | Set | Path | Clips | WER finished | WER with vocabulary | Clips changed |")
        print("|---|---|---|---|---|---|---|")
        for (model, set_name, path), row in sorted(controlled.items()):
            print(
                f"| {model} | {set_name} | {path} | {row['control_clips']} | {row['control_baseline_wer']:.2f} | "
                f"{row['control_wer']:.2f} | {row['control_changed']} |"
            )


def percent(value: float | None) -> str:
    return "" if value is None else f"{value * 100:.1f}"


def print_formatting(tag: str, table: dict) -> None:
    """Punctuation and capitals, for the results whose clips have a
    punctuated reference. Each cell is raw / finished."""
    scored = {key: row for key, row in table.items() if "format_clips" in row}
    if not scored:
        return
    print(f"\n### {tag}: punctuation and capitals (raw / finished)\n")
    print(
        "| Model | Set | Path | Clips | Words | Mark P | Mark R | Mark F1 | Capital F1 "
        "| False stops | Missed stops | Wrong capitals | Missed capitals |"
    )
    print("|---|---|---|---|---|---|---|---|---|---|---|---|---|")
    for (model, set_name, path), row in sorted(scored.items()):
        raw, finished = row["raw_format"], row["finished_format"]

        def pair(read) -> str:
            return f"{read(raw)} / {read(finished)}"

        print(
            f"| {model} | {set_name} | {path} | {row['format_clips']} | {pair(lambda f: f.aligned_words)} | "
            f"{pair(lambda f: percent(f.punctuation.precision))} | {pair(lambda f: percent(f.punctuation.recall))} | "
            f"{pair(lambda f: percent(f.punctuation.f1))} | {pair(lambda f: percent(f.capitalization.f1))} | "
            f"{pair(lambda f: f.false_stops)} | {pair(lambda f: f.missed_stops)} | "
            f"{pair(lambda f: f.wrong_capitals)} | {pair(lambda f: f.missed_capitals)} |"
        )
    paused = {key: row for key, row in table.items() if "raw_pauses" in row}
    if paused:
        print(f"\n### {tag}: sentence ends written at a pause (raw / finished)\n")
        print("| Model | Set | Path | Mid-clause pauses | Stopped | After-comma pauses | Stopped |")
        print("|---|---|---|---|---|---|---|")
        for (model, set_name, path), row in sorted(paused.items()):
            raw, finished = row["raw_pauses"], row["finished_pauses"]
            cells = []
            for kind in ("clause", "comma"):
                cells.append(f"{raw.heard.get(kind, 0)} / {finished.heard.get(kind, 0)}")
                cells.append(f"{raw.stopped.get(kind, 0)} / {finished.stopped.get(kind, 0)}")
            print(f"| {model} | {set_name} | {path} | {' | '.join(cells)} |")


def clip_ids(path: Path) -> set[str]:
    return {record["id"] for record in load_jsonl(path)}


def print_comparison(root: Path, base_tag: str, new_tag: str) -> None:
    """Both runs scored on the clips both decoded, so a limited or unfinished
    run cannot look better for having heard easier speech."""
    print(f"\n### {base_tag} vs {new_tag} (finished text, shared clips only)\n")
    print(f"| Model | Set | Path | Clips | WER {base_tag} | WER {new_tag} | Change | Terms {base_tag} | Terms {new_tag} | Change |")
    print("|---|---|---|---|---|---|---|---|---|---|")
    base_files = {p.relative_to(root / "results" / base_tag) for p in (root / "results" / base_tag).glob("*/*.jsonl")}
    new_files = {p.relative_to(root / "results" / new_tag) for p in (root / "results" / new_tag).glob("*/*.jsonl")}
    punctuation_rows = []
    for relative in sorted(base_files & new_files):
        model = relative.parent.name
        set_name, path = relative.name.removesuffix(".jsonl").rsplit(".", 1)
        base_path, new_path = root / "results" / base_tag / relative, root / "results" / new_tag / relative
        shared = clip_ids(base_path) & clip_ids(new_path)
        manifest = root / "sets" / set_name / "manifest.jsonl"
        before, after = score(base_path, manifest, shared), score(new_path, manifest, shared)
        if not before or not after:
            continue
        b, a = before["finished_wer"], after["finished_wer"]
        terms = "  |  |  |"
        if "finished_terms" in before:
            tb, ta = before["finished_terms"], after["finished_terms"]
            terms = f" {tb:.1f} | {ta:.1f} | {ta - tb:+.1f} |"
        print(f"| {model} | {set_name} | {path} | {len(shared)} | {b:.2f} | {a:.2f} | {a - b:+.2f} |{terms}")
        if "finished_format" in before and "finished_format" in after:
            fb, fa = before["finished_format"], after["finished_format"]
            punctuation_rows.append(
                f"| {model} | {set_name} | {path} | {before['format_clips']} | "
                f"{percent(fb.punctuation.f1)} | {percent(fa.punctuation.f1)} | "
                f"{percent(fb.capitalization.f1)} | {percent(fa.capitalization.f1)} | "
                f"{fb.false_stops} | {fa.false_stops} | {fb.missed_stops} | {fa.missed_stops} | "
                f"{fb.wrong_capitals} | {fa.wrong_capitals} |"
            )
    if punctuation_rows:
        print(f"\n### {base_tag} vs {new_tag}: punctuation and capitals (finished text, shared clips only)\n")
        print(
            f"| Model | Set | Path | Clips | Mark F1 {base_tag} | Mark F1 {new_tag} | Capital F1 {base_tag} | "
            f"Capital F1 {new_tag} | False stops {base_tag} | False stops {new_tag} | Missed stops {base_tag} | "
            f"Missed stops {new_tag} | Wrong capitals {base_tag} | Wrong capitals {new_tag} |"
        )
        print("|---|---|---|---|---|---|---|---|---|---|---|---|---|---|")
        print("\n".join(punctuation_rows))


def worst(root: Path, tag: str, model: str, set_name: str, path: str, count: int) -> None:
    """The clips with the most errors, for reading what went wrong."""
    references = {c["id"]: c for c in load_jsonl(root / "sets" / set_name / "manifest.jsonl")}
    rows = []
    for h in load_jsonl(root / "results" / tag / model / f"{set_name}.{path}.jsonl"):
        clip = references[h["id"]]
        ref, hyp = normalise(clip["text"], clip["language"]), normalise(h["finished"], clip["language"])
        errors = jiwer.process_words(ref, hyp)
        missed = [t for t in clip.get("terms", []) if vocab.term_hits(clip["text"], h["finished"], [t])[0] == 0]
        rows.append((errors.substitutions + errors.deletions + errors.insertions + len(missed), h["id"], ref, hyp, h["raw"], missed))
    for count_errors, clip_id, ref, hyp, raw, missed in sorted(rows, reverse=True)[:count]:
        terms = f"\n  missed terms: {', '.join(missed)}" if missed else ""
        print(f"\n{clip_id}: {count_errors} errors\n  ref: {ref}\n  hyp: {hyp}\n  raw: {raw}{terms}")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--dir", type=Path, default=DEFAULT_DIR)
    parser.add_argument("--tag", help="one run (default: every run)")
    parser.add_argument("--compare", metavar="TAG", help="a second run to compare --tag against")
    parser.add_argument("--worst", nargs=3, metavar=("MODEL", "SET", "PATH"), help="print the worst clips of one result")
    parser.add_argument("--count", type=int, default=10)
    args = parser.parse_args()

    if args.worst:
        worst(args.dir, args.tag or "current", *args.worst, args.count)
        return
    tags = [args.tag] if args.tag else sorted(p.name for p in (args.dir / "results").iterdir() if p.is_dir())
    tables = {tag: collect(args.dir, tag) for tag in tags}
    if args.compare:
        tables[args.compare] = collect(args.dir, args.compare)
    for tag, table in tables.items():
        print_table(tag, table)
    if args.tag and args.compare:
        print_comparison(args.dir, args.tag, args.compare)


if __name__ == "__main__":
    main()
