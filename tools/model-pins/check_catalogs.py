#!/usr/bin/env python3
"""Check that the Android and iOS model catalogs still agree.

The sherpa half of the catalog is duplicated by hand across three files, and
nothing enforced the duplication. A model id present on one platform and not the
other, or the same id pinned to two different revisions, is a bug that only
shows up as a failed download on one platform.

This reads:

    android/app/src/main/java/com/vocahq/vocaphone/local/SherpaModelCatalog.kt
    ios/VocaPhoneShared/LocalModelCatalog.swift
    ios/VocaPhoneApp/Models/sherpa_model_pins.json
    ios/VocaPhoneApp/Models/local_model_pins.json
    android/app/src/main/java/com/vocahq/vocaphone/local/GrammarModelCatalog.kt
    ios/VocaPhoneApp/Models/grammar_model_pins.json

and asserts that every sherpa id exists in all three with the same repository,
revision, per-file size and SHA-256 (of the download, and of what a gzipped one
unpacks to), and that each entry's `sizeBytes` is the
sum of the files it pins. Each bundled hotword vocabulary,
`assets/speech/<model id>.bpe.vocab` (see `bpe_vocab.py`), has to rebuild its
model's pinned `tokens.txt` byte for byte: the same pieces in the same order. The grammar model is checked the same way between
its two files: it is not a speech model, so it is in neither catalog. Offline and fast, so it is safe in CI -- use
`pin_models.py` when you need to check the pins against Hugging Face itself.

    tools/model-pins/check_catalogs.py        # from the repository root

Exits non-zero and prints every disagreement it finds.
"""

from __future__ import annotations

import hashlib
import json
import re
import sys
from pathlib import Path

KOTLIN_SHERPA = Path("android/app/src/main/java/com/vocahq/vocaphone/local/SherpaModelCatalog.kt")
SWIFT_CATALOG = Path("ios/VocaPhoneShared/LocalModelCatalog.swift")
SHERPA_PINS = Path("ios/VocaPhoneApp/Models/sherpa_model_pins.json")
WHISPER_PINS = Path("ios/VocaPhoneApp/Models/local_model_pins.json")
KOTLIN_GRAMMAR = Path("android/app/src/main/java/com/vocahq/vocaphone/local/GrammarModelCatalog.kt")
GRAMMAR_PINS = Path("ios/VocaPhoneApp/Models/grammar_model_pins.json")
BPE_VOCABULARIES = Path("assets/speech")


def _int(text: str) -> int:
    return int(text.replace("_", ""))


def read_android(source: str | None = None) -> dict[str, dict]:
    if source is None:
        source = KOTLIN_SHERPA.read_text()
    models = {}
    for block in re.findall(r"sherpa\((.*?)\n        \),", source, re.S):
        model_id = re.search(r'id = "([^"]+)"', block).group(1)
        models[model_id] = {
            "repository": re.search(r'repository = "([^"]+)"', block).group(1),
            "revision": re.search(r'revision = "([^"]+)"', block).group(1),
            "pathPrefix": next(iter(re.findall(r'pathPrefix = "([^"]+)"', block)), None),
            "sizeBytes": _int(re.search(r"sizeBytes = ([\d_]+)L", block).group(1)),
            "files": {
                path: (
                    _int(size),
                    digest,
                    remote_path or None,
                    (_int(unpacked_size), unpacked_digest) if unpacked_size else None,
                )
                for path, size, digest, remote_path, unpacked_size, unpacked_digest in re.findall(
                    r'PinnedFile\("([^"]+)",\s*([\d_]+)L,\s*"([0-9a-f]{64})"(?:,\s*remotePath = "([^"]+)")?'
                    r'(?:,\s*unpacked = UnpackedFile\(([\d_]+)L,\s*"([0-9a-f]{64})"\))?\)',
                    block,
                )
            },
        }
    return models


def read_android_grammar(source: str) -> dict[str, dict]:
    models = {}
    for block in re.findall(r"GrammarModelDescriptor\((.*?)\n    \)", source, re.S):
        model_id = re.search(r'id = "([^"]+)"', block).group(1)
        models[model_id] = {
            "repository": re.search(r'repository = "([^"]+)"', block).group(1),
            "revision": re.search(r'revision = "([^"]+)"', block).group(1),
            "sizeBytes": _int(re.search(r"sizeBytes = ([\d_]+)L", block).group(1)),
            "files": {
                path: (_int(size), digest)
                for path, size, digest in re.findall(
                    r'PinnedFile\("([^"]+)", ([\d_]+)L,\s*"([0-9a-f]{64})"\)', block
                )
            },
        }
    return models


def check_grammar(kotlin_source: str, pins: dict) -> list[str]:
    """Android's GrammarModelCatalog against iOS's grammar_model_pins.json."""
    android = read_android_grammar(kotlin_source)
    ios = pins["models"]
    problems = []
    if not android:
        problems.append("grammar: no GrammarModelDescriptor found in GrammarModelCatalog.kt")
    for missing in sorted(set(android) - set(ios)):
        problems.append(f"grammar: {missing} is on Android but not in grammar_model_pins")
    for missing in sorted(set(ios) - set(android)):
        problems.append(f"grammar: {missing} is in grammar_model_pins but not on Android")
    for model_id in sorted(set(android) & set(ios)):
        a, i = android[model_id], ios[model_id]
        for field in ("repository", "revision"):
            if a[field] != i[field]:
                problems.append(f"{model_id}: {field} is {a[field]!r} on Android, {i[field]!r} on iOS")
        pinned_total = sum(size for size, _ in a["files"].values())
        if pinned_total != a["sizeBytes"]:
            problems.append(
                f"{model_id}: sizeBytes is {a['sizeBytes']} but the pinned files sum to {pinned_total}"
            )
        if {f["path"]: (f["size"], f["sha256"]) for f in i["files"]} != a["files"]:
            problems.append(f"{model_id}: grammar_model_pins files disagree with the Android PinnedFile set")
    return problems


def check_bpe_vocab(model_id: str, text: str, pin: dict | None) -> list[str]:
    """A bundled `bpe_vocab` against its model's pinned `tokens.txt`.

    sherpa-onnx turns each hotword into word pieces with the vocabulary and
    then looks every piece up in `tokens.txt` by name, so the two have to list
    the same pieces, and the ids it boosts only mean the right pieces if they
    are in the same order. The NeMo token table is exactly the vocabulary's
    pieces, `piece id` per line, followed by the transducer's blank; rebuilding
    it from the vocabulary and comparing the digest pinned for the download
    checks both without the model on disk.
    """
    if pin is None:
        return [f"{model_id}: has a bundled bpe.vocab but is not in sherpa_model_pins"]
    tokens = next((f for f in pin["files"] if f["path"] == "tokens.txt"), None)
    if tokens is None:
        return [f"{model_id}: has a bundled bpe.vocab but pins no tokens.txt"]
    lines = text.split("\n")
    if lines[-1] != "":
        return [f"{model_id}: bpe.vocab does not end in a newline"]
    pieces = []
    for number, line in enumerate(lines[:-1], 1):
        piece, tab, score = line.partition("\t")
        try:
            float(score)
        except ValueError:
            tab = ""
        if not piece or not tab:
            return [f"{model_id}: bpe.vocab line {number} is not piece<TAB>score: {line!r}"]
        pieces.append(piece)
    rebuilt = "".join(f"{piece} {index}\n" for index, piece in enumerate(pieces))
    rebuilt += f"<blk> {len(pieces)}\n"
    data = rebuilt.encode("utf-8")
    if (len(data), hashlib.sha256(data).hexdigest()) != (tokens["size"], tokens["sha256"]):
        return [
            f"{model_id}: bpe.vocab's {len(pieces)} pieces do not rebuild the pinned tokens.txt "
            "(different pieces, or a different order)"
        ]
    return []


def read_ios() -> tuple[dict[str, dict], dict[str, dict]]:
    source = SWIFT_CATALOG.read_text()
    sherpa, whisper = {}, {}
    for block in re.findall(r"\.init\((.*?)\n        \),", source, re.S):
        model_id = re.search(r'id: "([^"]+)"', block).group(1)
        engine = re.search(r"engine: \.(\w+)", block).group(1)
        entry = {"sizeBytes": _int(re.search(r"sizeBytes: ([\d_]+)", block).group(1))}
        if engine == "sherpaOnnx":
            entry["repository"] = re.search(r'repository: "([^"]+)"', block).group(1)
            entry["revision"] = re.search(r'revision: "([^"]+)"', block).group(1)
            sherpa[model_id] = entry
        else:
            whisper[model_id] = entry
    return sherpa, whisper


def main() -> int:
    if not KOTLIN_SHERPA.exists():
        raise SystemExit("run this from the repository root")

    android = read_android()
    ios_sherpa, ios_whisper = read_ios()
    sherpa_pins = json.loads(SHERPA_PINS.read_text())["models"]
    whisper_pins = json.loads(WHISPER_PINS.read_text())["models"]

    problems: list[str] = []

    def compare_ids(what: str, left: set[str], right: set[str], left_name: str, right_name: str):
        for missing in sorted(left - right):
            problems.append(f"{what}: {missing} is in {left_name} but not {right_name}")
        for missing in sorted(right - left):
            problems.append(f"{what}: {missing} is in {right_name} but not {left_name}")

    compare_ids("sherpa", set(android), set(ios_sherpa), "Android", "iOS")
    compare_ids("sherpa", set(ios_sherpa), set(sherpa_pins), "the iOS catalog", "sherpa_model_pins")
    compare_ids(
        "whisperkit", set(ios_whisper), set(whisper_pins), "the iOS catalog", "local_model_pins"
    )

    for model_id in sorted(set(android) & set(ios_sherpa)):
        a, i = android[model_id], ios_sherpa[model_id]
        for field in ("repository", "revision", "sizeBytes"):
            if a[field] != i[field]:
                problems.append(f"{model_id}: {field} is {a[field]!r} on Android, {i[field]!r} on iOS")

        pinned_total = sum(file[0] for file in a["files"].values())
        if pinned_total != a["sizeBytes"]:
            problems.append(
                f"{model_id}: sizeBytes is {a['sizeBytes']} but the pinned files sum to {pinned_total}"
            )

        if model_id not in sherpa_pins:
            continue
        pin = sherpa_pins[model_id]
        if pin.get("pathPrefix") != a["pathPrefix"]:
            problems.append(f"{model_id}: remote folder differs between Android and iOS")
        if pin["repository"] != a["repository"]:
            problems.append(f"{model_id}: sherpa_model_pins repository disagrees with the catalog")
        if pin["revision"] != a["revision"]:
            problems.append(f"{model_id}: sherpa_model_pins revision disagrees with the catalog")
        pinned = {
            f["path"]: (
                f["size"],
                f["sha256"],
                f.get("remotePath"),
                (f["unpacked"]["size"], f["unpacked"]["sha256"]) if "unpacked" in f else None,
            )
            for f in pin["files"]
        }
        if pinned != a["files"]:
            problems.append(f"{model_id}: sherpa_model_pins files disagree with the Android PinnedFile set")

    vocabularies = sorted(BPE_VOCABULARIES.glob("*.bpe.vocab"))
    for path in vocabularies:
        model_id = path.name.removesuffix(".bpe.vocab")
        problems += check_bpe_vocab(model_id, path.read_text(encoding="utf-8"), sherpa_pins.get(model_id))

    grammar_problems = check_grammar(KOTLIN_GRAMMAR.read_text(), json.loads(GRAMMAR_PINS.read_text()))
    problems += grammar_problems

    if problems:
        print("\n".join(problems))
        print(f"\n{len(problems)} disagreement(s)")
        return 1

    print(
        f"OK: {len(android)} sherpa models agree across Android, iOS and the pin manifests; "
        f"{len(ios_whisper)} WhisperKit models pinned; {len(vocabularies)} hotword vocabularies "
        "match their models' tokens; the grammar model agrees on both"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
