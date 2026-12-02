#!/usr/bin/env python3
"""Build the real-speech test sets the accuracy benchmark decodes.

Downloads public test sets into a cache outside the repository, checks each
archive's SHA-256, and writes a deterministic subset of each as the 16 kHz mono
float32 WAV the app captures:

| Set | Source | What it measures |
| --- | --- | --- |
| `librispeech-clean` | LibriSpeech test-clean | Read English, quiet |
| `librispeech-other` | LibriSpeech test-other | Read English, harder speakers |
| `librispeech-long` | Consecutive test-clean and test-other utterances from one chapter, joined into 45-90 s clips | Windowing and chunk seams, where both September 2026 bugs were |
| `fleurs-hi` | FLEURS Hindi test | Hindi in Devanagari |
| `fleurs-de`, `-es`, `-fr`, `-ru` | FLEURS German, Latin American Spanish, French and Russian test | The European languages the multilingual and Russian models cover |
| `vocab-en` | `vocab_en.json`, spoken by macOS `say` in six English voices | Names, product names and jargon, with the Dictionary a user would have entered |
| `pauses-en` | `pauses_en.json`, spoken by `say` with 0.8-2.0 s silences mid-clause, after commas and between sentences | Full stops and capitals written at a thinking pause |

The LibriSpeech sets also carry LibriSpeech-PC's punctuated and cased text
(OpenSLR 145, CC BY 4.0) as `punctuated`, for the clips it covers, so
`score.py` can score punctuation on them. `--sets librispeech-pc` adds it to
LibriSpeech sets built before it existed, without decoding any audio again.

    tools/asr-bench/prepare.py                       # every set, default sizes
    tools/asr-bench/prepare.py --sets librispeech-long --long-limit 40
    tools/asr-bench/prepare.py --sets vocab-en pauses-en   # macOS only
    tools/asr-bench/prepare.py --sets librispeech-pc # punctuated references only

Writes `<out>/sets/<set>/manifest.jsonl`, one line per clip with its file,
length, language and reference text; `vocab-en` clips also carry the
`vocabulary` the runners hand the app and the `terms` the score expects to see
spelled; `pauses-en` clips carry the `pauses` they were spoken with. Nothing
here is checked in: AGENTS.md keeps recordings and transcripts
out of the repository.

Needs `ffmpeg` (LibriSpeech is FLAC), and `say` and `afconvert` for `vocab-en`
and `pauses-en`. Without those two (any host but a Mac), a bare run skips both.
Standard library only otherwise.
"""

from __future__ import annotations

import argparse
import csv
import hashlib
import io
import json
import os
import shutil
import struct
import subprocess
import sys
import platform
import re
import tarfile
import tempfile
from collections import defaultdict
from pathlib import Path

import vocab

RATE = 16_000
DEFAULT_OUT = Path(os.environ.get("VOCA_ASR_BENCH_DIR") or Path.home() / ".cache/vocaphone/asr-bench")

# LibriSpeech and FLEURS are CC BY 4.0. The SHA-256 values were taken from
# complete downloads whose MD5 matched openslr's own `md5sum.txt`; FLEURS is
# pinned to a dataset commit on Hugging Face.
FLEURS_REVISION = "70bb2e84b976b7e960aa89f1c648e09c59f894dd"
ARCHIVES = {
    "test-clean.tar.gz": (
        "https://www.openslr.org/resources/12/test-clean.tar.gz",
        346_663_984,
        "39fde525e59672dc6d1551919b1478f724438a95aa55f874b576be21967e6c23",
    ),
    "test-other.tar.gz": (
        "https://www.openslr.org/resources/12/test-other.tar.gz",
        328_757_843,
        "d09c181bba5cf717b3dee7d4d592af11a3ee3a09e08ae025c5506f6ebe961c29",
    ),
    # LibriSpeech-PC: JSON manifests only, no audio. openslr publishes no
    # checksum for it; this is the SHA-256 of the 2026-12-01 download (MD5
    # 5abf7be035b9ed1d2f2d7e5137b3b5dd).
    "librispeech-pc-manifests.tar.gz": (
        "https://www.openslr.org/resources/145/manifests.tar.gz",
        25_892_530,
        "96d4eae2222b29b66437a21959252419bcd4762e5042e71e023790171054d1c0",
    ),
}

# FLEURS test splits, by the set's language code: the FLEURS config, then the
# size and SHA-256 of its audio archive and of its transcript table.
FLEURS = {
    "hi": ("hi_in", 249_331_325, "47c238b9cf7016ba596639bb3038b0c89dc6e85759f16d09c4f58c6dfa25c65f",
           473_366, "889e82e2875490f9533ff59ab67326fcfa01cf828fc4412758aaaa1f442a729f"),
    "de": ("de_de", 568_734_559, "e86b42dfcdef749926cd92135045f87c25966c09e50d01c401adb04ee7d8628f",
           559_542, "82fab72c58a347345675c238f2492bb997105a4ab45d69e2a2b34ed29082fa97"),
    # Latin American Spanish: the one Spanish split FLEURS has.
    "es": ("es_419", 582_112_372, "981802f6c828fd214fcf8bfc1036d80c9184b6eeb5650b3f7882f8affec046c9",
           599_882, "d107a93a4f54a18ac25cd470bb4cdadce14fb075b0c1d1542258e274d209ec09"),
    "fr": ("fr_fr", 349_036_055, "d23690e102f373554d1b544cd2ff1e76e4fedeb04953c0b72751a1b7c518cfdd",
           456_972, "5d06d338b242e00786fcf12c4c92008b9f399d5a5c872c91dca90572e7869c0d"),
    "ru": ("ru_ru", 433_142_634, "8a0d6a0d23c3421f50c575bcf65d875cd19dadae2f7cabb415024f81b65178b1",
           735_258, "cd54f261220f49afbb4c128633a737eca4a22f6c0a8233d3cc891478d06676e6"),
}
for _code, (_config, _tar_size, _tar_sha, _tsv_size, _tsv_sha) in FLEURS.items():
    _base = f"https://huggingface.co/datasets/google/fleurs/resolve/{FLEURS_REVISION}/data/{_config}"
    ARCHIVES[f"fleurs-{_config}-test.tar.gz"] = (f"{_base}/audio/test.tar.gz", _tar_size, _tar_sha)
    ARCHIVES[f"fleurs-{_config}-test.tsv"] = (f"{_base}/test.tsv", _tsv_size, _tsv_sha)
FLEURS_SETS = tuple(f"fleurs-{code}" for code in FLEURS)

SETS = ("librispeech-clean", "librispeech-other", "librispeech-long", *FLEURS_SETS, "vocab-en", "pauses-en")
# Sets `say` speaks, so only a Mac builds them.
SPOKEN_SETS = ("vocab-en", "pauses-en")
# Not a set: LibriSpeech-PC references added to the LibriSpeech sets in place.
PUNCTUATED = "librispeech-pc"
LIBRISPEECH_SETS = ("librispeech-clean", "librispeech-other", "librispeech-long")

# The vocab-en script is checked in, so it is pinned like a download: an edit
# changes what every earlier vocab-en result measured, and has to be a
# deliberate one that updates this digest (and deletes the old set).
VOCAB_SPEC = Path(__file__).resolve().with_name("vocab_en.json")
VOCAB_SPEC_SHA256 = "537771ed468584d0cae443bc6aa4c7974c865a20664009e79b5a18f57857b881"
# Stock macOS voices, one per English accent `say` ships, taken in turn.
VOCAB_VOICES = ("Samantha", "Daniel", "Karen", "Moira", "Rishi", "Tessa")
# Dictionary terms the sentence does not use, beside the ones it does.
VOCAB_DISTRACTORS = 4
# Room tone either side, as a dictation has between the tap and the first word.
VOCAB_PADDING_SECONDS = 0.3

# The pauses-en passages, pinned the same way. `{1.5}` in a passage is a
# silence of that many seconds.
PAUSES_SPEC = Path(__file__).resolve().with_name("pauses_en.json")
PAUSES_SPEC_SHA256 = "d066c213667e7238779095777a0b01b08fb960b8b60e371d4754bc83f04acd12"
PAUSE_MARKER = re.compile(r"\s*\{(\d+(?:\.\d+)?)\}\s*")

# Long-form clips: consecutive utterances of one chapter, with a short breath
# between them, until the clip is long enough to need several decode windows.
LONG_MIN_SECONDS = 45.0
LONG_MAX_SECONDS = 90.0
LONG_GAP_SECONDS = 0.3


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for block in iter(lambda: handle.read(1 << 20), b""):
            digest.update(block)
    return digest.hexdigest()


def download(name: str, downloads: Path) -> Path:
    url, size, expected = ARCHIVES[name]
    path = downloads / name
    downloads.mkdir(parents=True, exist_ok=True)
    # openslr drops long transfers part way, so resume until the size is right.
    for _ in range(40):
        if path.exists() and path.stat().st_size >= size:
            break
        subprocess.run(
            [
                "curl", "--proto", "=https", "--proto-redir", "=https",
                "--location", "--silent", "--show-error", "--continue-at", "-",
                "--max-time", "300", "--output", str(path), url,
            ],
            check=False,
        )
    actual = sha256(path) if path.exists() else "missing"
    if actual != expected:
        sys.exit(f"{name}: SHA-256 {actual}, expected {expected}. Delete it and run again.")
    return path


def decode_flac(data: bytes) -> list[float]:
    """FLAC bytes as 16 kHz mono float32 samples, through ffmpeg."""
    result = subprocess.run(
        ["ffmpeg", "-v", "error", "-i", "pipe:0", "-ac", "1", "-ar", str(RATE), "-f", "f32le", "pipe:1"],
        input=data,
        capture_output=True,
        check=True,
    )
    count = len(result.stdout) // 4
    return list(struct.unpack(f"<{count}f", result.stdout[: count * 4]))


def read_wav_bytes(data: bytes) -> list[float]:
    """A 16 kHz mono WAV (FLEURS ships PCM16) as float32 samples, through ffmpeg."""
    return decode_flac(data)


def write_wav(path: Path, samples: list[float]) -> None:
    payload = struct.pack(f"<{len(samples)}f", *samples)
    header = b"RIFF" + struct.pack("<I", 36 + len(payload)) + b"WAVE"
    # Format 3 is IEEE float: one channel, 16 kHz, 4 bytes a sample.
    header += b"fmt " + struct.pack("<IHHIIHH", 16, 3, 1, RATE, RATE * 4, 4, 32)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(header + b"data" + struct.pack("<I", len(payload)) + payload)


def evenly(items: list, count: int) -> list:
    """`count` items spread across the sorted list, so every speaker is drawn
    from rather than the first few, and the same ones every run."""
    if count <= 0:
        return []
    if count >= len(items):
        return list(items)
    step = len(items) / count
    return [items[int(index * step)] for index in range(count)]


def librispeech(archive: Path) -> tuple[dict[str, bytes], dict[str, str]]:
    """Every utterance's FLAC bytes and reference text, keyed by utterance id."""
    audio: dict[str, bytes] = {}
    text: dict[str, str] = {}
    with tarfile.open(archive, "r:gz") as tar:
        for member in tar:
            if not member.isfile():
                continue
            name = Path(member.name).name
            handle = tar.extractfile(member)
            if handle is None:
                continue
            if name.endswith(".flac"):
                audio[name.removesuffix(".flac")] = handle.read()
            elif name.endswith(".trans.txt"):
                for line in handle.read().decode().splitlines():
                    key, _, words = line.partition(" ")
                    text[key] = words
    return audio, text


def utterance_order(key: str) -> tuple[int, int, int]:
    speaker, chapter, index = key.split("-")
    return int(speaker), int(chapter), int(index)


def write_set(out: Path, name: str, clips: list[dict]) -> None:
    folder = out / "sets" / name
    folder.mkdir(parents=True, exist_ok=True)
    with (folder / "manifest.jsonl").open("w") as handle:
        for clip in clips:
            handle.write(json.dumps(clip, ensure_ascii=False) + "\n")
    seconds = sum(clip["seconds"] for clip in clips)
    print(f"{name}: {len(clips)} clips, {seconds / 60:.1f} min -> {folder}")


def short_set(
    out: Path, name: str, audio: dict[str, bytes], text: dict[str, str], limit: int, punctuated: dict[str, str]
) -> None:
    clips = []
    for key in evenly(sorted(audio, key=utterance_order), limit):
        samples = decode_flac(audio[key])
        file = f"{key}.wav"
        write_wav(out / "sets" / name / file, samples)
        clip = {"id": key, "file": file, "seconds": round(len(samples) / RATE, 3), "language": "en", "text": text[key]}
        if key in punctuated:
            clip["punctuated"] = punctuated[key]
        clips.append(clip)
    write_set(out, name, clips)


def chapters_of(audio: dict[str, bytes]) -> list[list[str]]:
    """Each chapter's utterance ids, in reading order, chapters sorted."""
    grouped: dict[str, list[str]] = defaultdict(list)
    for key in audio:
        speaker, chapter, _ = key.split("-")
        grouped[f"{speaker}-{chapter}"].append(key)
    return [
        sorted(grouped[chapter], key=utterance_order)
        for chapter in sorted(grouped, key=lambda c: tuple(map(int, c.split("-"))))
    ]


def pick_long(sources: list[list[list[str]]], limit: int, make_clip) -> list[dict]:
    """`limit` clips shared evenly between the sources, `make_clip(source,
    chapter)` building one or returning None for a chapter too short.

    Each source gets its own quota. Drawing from all chapters at once took
    the first clips that worked, and test-clean's chapters come first, so the
    set came out entirely clean.
    """
    clips = []
    for index, chapters in enumerate(sources):
        quota = limit // len(sources) + (1 if index < limit % len(sources) else 0)
        preferred = evenly(chapters, quota * 2)
        candidates = preferred + [chapter for chapter in chapters if chapter not in preferred]
        taken = 0
        for chapter in candidates:
            if taken == quota:
                break
            clip = make_clip(index, chapter)
            if clip is not None:
                clips.append(clip)
                taken += 1
    return clips


def long_set(
    out: Path, sources: list[tuple[dict[str, bytes], dict[str, str]]], limit: int, punctuated: dict[str, str]
) -> None:
    gap = [0.0] * int(LONG_GAP_SECONDS * RATE)

    def make_clip(index: int, chapter: list[str]) -> dict | None:
        audio, text = sources[index]
        samples: list[float] = []
        keys: list[str] = []
        for key in chapter:
            utterance = decode_flac(audio[key])
            if (len(samples) + len(gap) + len(utterance)) / RATE > LONG_MAX_SECONDS:
                break
            if samples:
                samples += gap
            samples += utterance
            keys.append(key)
        if len(samples) / RATE < LONG_MIN_SECONDS:
            return None
        file = f"{chapter[0]}-long.wav"
        write_wav(out / "sets" / "librispeech-long" / file, samples)
        clip = {
            "id": f"{chapter[0]}-long", "file": file, "seconds": round(len(samples) / RATE, 3), "language": "en",
            "text": " ".join(text[key] for key in keys),
        }
        joined = joined_punctuation(keys, punctuated)
        if joined:
            clip["punctuated"] = joined
        return clip

    write_set(out, "librispeech-long", pick_long([chapters_of(audio) for audio, _ in sources], limit, make_clip))


def librispeech_pc(downloads: Path) -> dict[str, str]:
    """LibriSpeech-PC's punctuated, cased text for every test-clean and
    test-other utterance it kept, keyed by utterance id. It dropped about one
    in twelve whose punctuation it could not restore; those have none."""
    texts: dict[str, str] = {}
    with tarfile.open(download("librispeech-pc-manifests.tar.gz", downloads), "r:gz") as tar:
        for name in ("test-clean.json", "test-other.json"):
            handle = tar.extractfile(name)
            if handle is None:
                sys.exit(f"librispeech-pc: {name} missing from the archive")
            for line in handle.read().decode().splitlines():
                if line.strip():
                    record = json.loads(line)
                    texts[Path(record["audio_filepath"]).stem] = record["text"]
    return texts


def joined_punctuation(keys: list[str], punctuated: dict[str, str]) -> str | None:
    """A long clip's punctuated text: its utterances' joined, or None when
    LibriSpeech-PC lacks any of them (half a reference would score the rest as
    missed marks)."""
    if not keys or any(key not in punctuated for key in keys):
        return None
    return " ".join(punctuated[key] for key in keys)


def librispeech_text(archive: Path) -> dict[str, str]:
    """Every utterance's reference text, without reading its audio."""
    text: dict[str, str] = {}
    with tarfile.open(archive, "r:gz") as tar:
        for member in tar:
            if member.isfile() and member.name.endswith(".trans.txt"):
                handle = tar.extractfile(member)
                if handle is None:
                    continue
                for line in handle.read().decode().splitlines():
                    key, _, words = line.partition(" ")
                    text[key] = words
    return text


def long_clip_keys(clip: dict, text: dict[str, str]) -> list[str]:
    """The utterances a `librispeech-long` clip joined: consecutive ones of
    its chapter from the first, until their text is the clip's."""
    first = clip["id"].removesuffix("-long")
    speaker, chapter, _ = first.split("-")
    chain = sorted((k for k in text if k.startswith(f"{speaker}-{chapter}-")), key=utterance_order)
    chain = chain[chain.index(first):] if first in chain else []
    keys: list[str] = []
    for key in chain:
        keys.append(key)
        joined = " ".join(text[k] for k in keys)
        if joined == clip["text"]:
            return keys
        if not clip["text"].startswith(joined):
            break
    return []


def add_punctuation(out: Path, punctuated: dict[str, str], text: dict[str, str]) -> None:
    """Add LibriSpeech-PC's text to the LibriSpeech sets already built, in
    place: the audio and every other field stay as they are."""
    for name in LIBRISPEECH_SETS:
        manifest = out / "sets" / name / "manifest.jsonl"
        if not manifest.exists():
            continue
        clips = [json.loads(line) for line in manifest.read_text().splitlines() if line.strip()]
        for clip in clips:
            keys = long_clip_keys(clip, text) if name == "librispeech-long" else [clip["id"]]
            joined = joined_punctuation(keys, punctuated)
            if joined:
                clip["punctuated"] = joined
            else:
                clip.pop("punctuated", None)
        write_set(out, name, clips)
        print(f"{name}: {sum('punctuated' in clip for clip in clips)} of {len(clips)} clips punctuated")


def fleurs(out: Path, downloads: Path, code: str, limit: int) -> None:
    config = FLEURS[code][0]
    name = f"fleurs-{code}"
    rows = {}
    with (download(f"fleurs-{config}-test.tsv", downloads)).open(newline="") as handle:
        for row in csv.reader(handle, delimiter="\t", quoting=csv.QUOTE_NONE):
            # id, file name, raw transcription, normalised transcription, ...
            rows[row[1]] = row[2]
    chosen = set(evenly(sorted(rows), limit))
    clips = []
    with tarfile.open(download(f"fleurs-{config}-test.tar.gz", downloads), "r:gz") as tar:
        for member in tar:
            file = Path(member.name).name
            if file not in chosen or not member.isfile():
                continue
            handle = tar.extractfile(member)
            if handle is None:
                continue
            samples = read_wav_bytes(handle.read())
            key = file.removesuffix(".wav")
            write_wav(out / "sets" / name / file, samples)
            clips.append({"id": key, "file": file, "seconds": round(len(samples) / RATE, 3), "language": code, "text": rows[file]})
    clips.sort(key=lambda clip: clip["id"])
    write_set(out, name, clips)


def pinned_spec(path: Path, expected: str, constant: str, set_name: str) -> dict:
    data = path.read_bytes()
    actual = hashlib.sha256(data).hexdigest()
    if actual != expected:
        sys.exit(
            f"{path.name}: SHA-256 {actual}, expected {expected}. "
            f"If the edit is deliberate, update {constant} and delete sets/{set_name}."
        )
    return json.loads(data)


def vocab_spec() -> dict:
    return pinned_spec(VOCAB_SPEC, VOCAB_SPEC_SHA256, "VOCAB_SPEC_SHA256", "vocab-en")


def pauses_spec() -> dict:
    return pinned_spec(PAUSES_SPEC, PAUSES_SPEC_SHA256, "PAUSES_SPEC_SHA256", "pauses-en")


def pause_script(passage: str) -> tuple[str, str, list[dict]]:
    """(reference, what `say` is given, the pauses) for one passage.

    Each pause records the reference word it follows (0-based, words split at
    spaces), its length, and its kind: `sentence` after `.`, `?` or `!`,
    `comma` after a comma, `clause` (mid-clause) otherwise.
    """
    reference_parts: list[str] = []
    spoken_parts: list[str] = []
    pauses: list[dict] = []
    position = 0
    for match in PAUSE_MARKER.finditer(passage):
        before = passage[position:match.start()]
        reference_parts.append(before)
        spoken_parts.append(before)
        seconds = float(match.group(1))
        words_so_far = " ".join(reference_parts).split()
        if not words_so_far:
            raise ValueError(f"pause before any word: {passage!r}")
        last = words_so_far[-1][-1]
        kind = "sentence" if last in ".?!" else "comma" if last == "," else "clause"
        pauses.append({"after": len(words_so_far) - 1, "seconds": seconds, "kind": kind})
        spoken_parts.append(f" [[slnc {round(seconds * 1000)}]] ")
        position = match.end()
    reference_parts.append(passage[position:])
    spoken_parts.append(passage[position:])
    reference = " ".join(part.strip() for part in reference_parts if part.strip())
    return reference, "".join(spoken_parts).strip(), pauses


def check_speaker() -> None:
    if not shutil.which("say") or not shutil.which("afconvert"):
        sys.exit("vocab-en and pauses-en are spoken by macOS `say`; build them on a Mac.")
    missing = [voice for voice in VOCAB_VOICES if voice not in say_voices()]
    if missing:
        sys.exit(f"macOS has no {', '.join(missing)} voice; install it in System Settings > Accessibility > Spoken Content.")


def say_voices() -> set[str]:
    listing = subprocess.run(["say", "-v", "?"], capture_output=True, text=True, check=True).stdout
    return {match.group(1) for match in re.finditer(r"^(\w+)", listing, re.MULTILINE)}


def synthesize(text: str, voice: str, workdir: Path) -> list[float]:
    """`text` in `voice`, as 16 kHz mono float32 samples."""
    aiff, wav = workdir / "speech.aiff", workdir / "speech.wav"
    subprocess.run(["say", "-v", voice, "-o", str(aiff), text], check=True)
    subprocess.run(["afconvert", "-f", "WAVE", "-d", f"LEF32@{RATE}", "-c", "1", str(aiff), str(wav)], check=True)
    return decode_flac(wav.read_bytes())


def vocab_set(out: Path) -> None:
    check_speaker()
    spec = vocab_spec()
    dictionary = [entry["term"] for entry in spec["terms"]]
    forms = {entry["term"]: entry["spoken"] for entry in spec["terms"] if "spoken" in entry}
    padding = [0.0] * int(VOCAB_PADDING_SECONDS * RATE)
    clips, digests = [], {}
    with tempfile.TemporaryDirectory() as directory:
        for index, sentence in enumerate(spec["sentences"]):
            clip_id = f"vocab-{index + 1:03d}"
            voice = VOCAB_VOICES[index % len(VOCAB_VOICES)]
            terms = vocab.expected_terms(sentence, dictionary)
            if not terms:
                sys.exit(f"vocab-en: {sentence!r} uses no Dictionary term")
            samples = padding + synthesize(vocab.spoken(sentence, forms), voice, Path(directory)) + padding
            file = f"{clip_id}.wav"
            path = out / "sets" / "vocab-en" / file
            write_wav(path, samples)
            digests[clip_id] = sha256(path)
            clips.append({
                "id": clip_id, "file": file, "seconds": round(len(samples) / RATE, 3), "language": "en",
                "text": sentence, "voice": voice, "terms": terms,
                "vocabulary": vocab.clip_vocabulary(clip_id, terms, dictionary, VOCAB_DISTRACTORS),
            })
    # `say` voices change between macOS releases, so two runs are only the
    # same audio when this file is the same.
    source = {
        "spec_sha256": VOCAB_SPEC_SHA256,
        "macos": f"{platform.mac_ver()[0]}",
        "voices": list(VOCAB_VOICES),
        "audio_sha256": digests,
    }
    (out / "sets" / "vocab-en" / "source.json").write_text(json.dumps(source, indent=2) + "\n")
    write_set(out, "vocab-en", clips)


def pauses_set(out: Path) -> None:
    check_speaker()
    spec = pauses_spec()
    padding = [0.0] * int(VOCAB_PADDING_SECONDS * RATE)
    clips, digests = [], {}
    with tempfile.TemporaryDirectory() as directory:
        for index, passage in enumerate(spec["passages"]):
            clip_id = f"pauses-{index + 1:03d}"
            voice = VOCAB_VOICES[index % len(VOCAB_VOICES)]
            reference, spoken, pauses = pause_script(passage)
            if not pauses:
                sys.exit(f"pauses-en: {passage!r} has no pause")
            samples = padding + synthesize(spoken, voice, Path(directory)) + padding
            file = f"{clip_id}.wav"
            path = out / "sets" / "pauses-en" / file
            write_wav(path, samples)
            digests[clip_id] = sha256(path)
            clips.append({
                "id": clip_id, "file": file, "seconds": round(len(samples) / RATE, 3), "language": "en",
                "text": reference, "punctuated": reference, "voice": voice, "pauses": pauses,
            })
    source = {
        "spec_sha256": PAUSES_SPEC_SHA256,
        "macos": f"{platform.mac_ver()[0]}",
        "voices": list(VOCAB_VOICES),
        "audio_sha256": digests,
    }
    (out / "sets" / "pauses-en" / "source.json").write_text(json.dumps(source, indent=2) + "\n")
    write_set(out, "pauses-en", clips)


def default_sets(has_tool=shutil.which) -> list[str]:
    """Every set this host can build: `vocab-en` and `pauses-en` need macOS
    `say` and `afconvert`, so a bare run elsewhere prepares the others instead
    of failing after them. Asking for one by name still names the tools."""
    speaks = bool(has_tool("say")) and bool(has_tool("afconvert"))
    return [name for name in SETS if name not in SPOKEN_SETS or speaks]


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--out", type=Path, default=DEFAULT_OUT)
    parser.add_argument("--sets", nargs="+", choices=(*SETS, PUNCTUATED), default=default_sets())
    parser.add_argument("--limit", type=int, default=200, help="clips per short set (default 200)")
    parser.add_argument("--long-limit", type=int, default=24, help="clips in librispeech-long (default 24)")
    args = parser.parse_args()

    downloads = args.out / "downloads"
    clean = other = None
    punctuated: dict[str, str] = {}
    if set(LIBRISPEECH_SETS) & set(args.sets) or PUNCTUATED in args.sets:
        punctuated = librispeech_pc(downloads)
    if {"librispeech-clean", "librispeech-long"} & set(args.sets):
        clean = librispeech(download("test-clean.tar.gz", downloads))
    if {"librispeech-other", "librispeech-long"} & set(args.sets):
        other = librispeech(download("test-other.tar.gz", downloads))

    if "librispeech-clean" in args.sets and clean:
        short_set(args.out, "librispeech-clean", *clean, args.limit, punctuated)
    if "librispeech-other" in args.sets and other:
        short_set(args.out, "librispeech-other", *other, args.limit, punctuated)
    if "librispeech-long" in args.sets and clean and other:
        long_set(args.out, [clean, other], args.long_limit, punctuated)
    if PUNCTUATED in args.sets:
        text = {}
        for archive in ("test-clean.tar.gz", "test-other.tar.gz"):
            text.update(librispeech_text(download(archive, downloads)))
        add_punctuation(args.out, punctuated, text)
    for code in FLEURS:
        if f"fleurs-{code}" in args.sets:
            fleurs(args.out, downloads, code, args.limit)
    if "vocab-en" in args.sets:
        vocab_set(args.out)
    if "pauses-en" in args.sets:
        pauses_set(args.out)


if __name__ == "__main__":
    main()
