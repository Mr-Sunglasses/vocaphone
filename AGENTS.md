# AGENTS.md

Instructions for coding agents in this repository.

VocaPhone is a three-toolchain repo: Android (`android/`), iOS (`ios/`), and an
optional self-hosted gateway vendored at `gateway/` (submodule of
[VocaHQ/vocagateway](https://github.com/VocaHQ/vocagateway)). Speech-to-text
runs **on the phone** after a model download, or on a **gateway the user
runs**. There is no Voca cloud transcription product — do not invent one,
do not add a hosted STT API, and do not imply audio leaves the device except
to that optional self-hosted gateway.

User-facing setup and store status live in [README.md](README.md). This file is
the agent contract: worktrees, commands that exist, and what not to commit.

## Commit attribution

Agents must not add themselves as commit co-authors or add `Co-authored-by`
trailers for agents.

## Critical: git worktrees for every branch and PR

Never create a branch, commit, or open a pull request in the primary checkout. Always use a linked git worktree so the main working tree stays on `main` and stays clean. Do not `git switch` / `git checkout` a feature branch in the primary directory, and do not leave it dirty.

```bash
git fetch origin
git worktree add /tmp/vocaphone-<task> -b <type>/<short-name> origin/main

# All edits, commits, and `gh pr create` happen inside that worktree.

git worktree remove /tmp/vocaphone-<task>
git worktree prune
```

Rules:

- One worktree per branch, one branch per PR
- Place worktrees **outside** the primary working tree (`/tmp/vocaphone-<task>` or a sibling directory such as `../.worktrees/vocaphone-<task>`)
- Never run two tasks in the same worktree
- Never commit directly to `main`
- Clean up the worktree after the PR is pushed

## Clone and toolchain

```bash
# macOS: brew install just xcodegen
git clone --recurse-submodules https://github.com/VocaHQ/vocaphone.git
cd vocaphone
just doctor
```

On an existing clone: `git submodule update --init --recursive`.

| Need | Why |
| --- | --- |
| `--recurse-submodules` | `gateway/` (vocagateway) and `android/third_party/whisper.cpp` |
| Xcode / SwiftPM | iOS Sherpa ONNX comes from the `sherpa-onnx` Swift package (pinned in `Package.resolved`). The first `xcodebuild` downloads it; `just ios fetch` only prefetches |
| JDK **21** exactly | F-Droid rebuilds on 21; reproducible APKs need the same javac. `android/gradle/gradle-daemon-jvm.properties` auto-provisions 21 for Gradle; `just android doctor` checks the JDK on `PATH` |
| Xcode + XcodeGen | iOS. `ios/project.yml` is the project source |
| `uv` + FFmpeg (+ Docker for Compose) | Gateway recipes in the submodule |
| [rustup](https://rustup.rs) | `native/tinyasr`, which both apps link. `rust-toolchain.toml` pins the compiler and rustup fetches it on the first build. The `fdroid` flavor needs no Rust |
| Android SDK, CMake 3.22.1, NDK 27.2.12479018 | Android. `local.properties` / `ANDROID_HOME` |

`just doctor` reports all three legs and **exits 0** even when some are missing.
Each app's own `just <app> doctor` fails when *that* toolchain is incomplete.
Optional [direnv](https://direnv.net): `direnv allow` after clone. Machine-local
values (`VOCAPHONE_SIM`, `ANDROID_SERIAL`) go in gitignored `.envrc.local`. Do
not load `gateway/.env` into the shell (that is the Compose bearer token).

## Layout

| Path | Owns |
| --- | --- |
| `android/` | Kotlin IME, foreground mic service, on-device engines, unit tests. Read [android/AGENTS.md](android/AGENTS.md) before changing the keyboard |
| `ios/` | Swift app, keyboard extension, Live Activity, shared App Group state, tests |
| `native/tinyasr/` | TinyASR's engine for both apps, in Rust: which language each part of a dictation is in (`src/plan.rs`), a C interface, and Telegram's library in `vendor/` |
| `gateway/` | Pinned vocagateway checkout (not developed as a first-class tree here) |
| `assets/keyboard/` | Shared word list, bigrams, emoji catalog, typing layouts (`layouts/layouts.json`; both keyboards), Writing check rules and spelling dictionary (both keyboards and apps), Traditional Chinese tables (both apps' transcript funnel) |
| `assets/dictation/` | Shared test fixtures for finished dictation (one JSON file per feature, e.g. `capitals.json`) and for the Export / Import settings file (`settings_backup.json`, format in [docs/settings-backup.md](docs/settings-backup.md)), read from the repository by both apps' unit tests; not shipped |
| `web/` | Static marketing site (vocaphone.vocahq.com) |
| `docs/` | Architecture, privacy, device setup, releasing — not marketing |
| `fdroid/` | F-Droid metadata |
| `telemetry/` | Optional self-hosted Aptabase (usage counters, not STT) |

Root [`justfile`](justfile) aggregates `mod android`, `mod ios`, and optional
`mod? gateway`. Recipes work from the root (`just ios ci`) or inside the app
(`cd ios && just ci`). `gateway/` is optional at parse time so a clone without
the submodule can still run `just`, `just ios …`, `just android …`, and
`just doctor`.

Do not edit `android/third_party/whisper.cpp/` except as an intentional submodule
pin. Ignore its upstream `AGENTS.md`.

## Commands that exist

```bash
just --list                 # root + modules
just --list android         # one platform
just ci                     # every present toolchain; skips the rest
just doctor
just gateway-pin-status     # recorded pin vs working tree vs origin/main
just gateway-sync           # local gateway/ → .gitmodules branch tip; does not commit
```

| Area | Everyday | Exit gate |
| --- | --- | --- |
| Android | `just android run` · `just android test '*FooTest'` · `just android permissions` · `just android logs` · `just android model-test` | `just android ci` |
| iOS | `just ios run` · `just ios test VocaPhoneTests/KeyLayoutTests` · `just ios edit` · `just ios device` · `just ios model-test` | `just ios ci` |
| Gateway (submodule checked out, `uv` present) | `just gateway install` · `just gateway run` · `just gateway unit` | `just gateway test` |
| TinyASR engine | `cd native/tinyasr && cargo test` · `./vendor.sh <commit>` moves the copy of Telegram's library; never edit `vendor/` | `cargo fmt -p vocaphone-tinyasr --check`, `cargo clippy`, `cargo test`, `./vendor.sh --check` |
| Web | `cd web && npm run check` · `npm run dev` (port 4173) | `npm run check` |
| Emoji suggestions | `python3 tools/generate-emoji-catalog.py --write` after editing `tools/emoji-strip.tsv` (what typing offers); never edit `assets/keyboard/emoji/*.tsv` | `--check`; both ports' tests read `assets/dictation/emoji_suggestions.json` |
| Brand / emoji | `python3 assets/generate.py --check` · `python3 tools/generate-emoji-catalog.py --check` | same (`just ci` always runs the brand check) |
| Keyboard word list and next-word tables | `tools/suggestions/build.py` writes `en.txt`, `en-bigrams.txt` and `en-trigrams.txt` in `assets/keyboard/` (network and about 1 GB, so not a CI step); never edit those files. Formats and commands: [tools/suggestions/README.md](tools/suggestions/README.md) | `build.py --lint` and `benchmark.py --gate`, offline |
| Writing check rules | `python3 tools/writing-rules/build_rules.py` (edit the tables there, never `assets/keyboard/writing-rules.json`) | `--check`; both ports' `WritingCheck` tests read `assets/grammar/writing_fixtures.json` |
| Writing check tagger | `python3 tools/writing-tagger/fetch.py` then `train.py ~/.cache/vocaphone/ud-english-ewt` (minutes; not a CI step) writes `assets/keyboard/en-pos.bin`; `fixtures.py` writes `assets/grammar/pos_fixtures.json` | `fixtures.py --check`; both ports' `PosTagger` tests read the fixtures |
| Writing check spelling | `python3 tools/writing-rules/build_spelling.py` downloads SCOWL lists (network, so not a CI step) and writes `assets/keyboard/en-spelling.txt`; never edit the file | `--check`; `WritingBenchmarkTest` (Android) gates what the whole check catches and flags |

`just ci` skips a missing Android SDK, non-macOS iOS, missing `uv`, or an
uninitialized gateway; it still fails if a **present** leg fails.

## Gateway submodule

`gateway/` is [VocaHQ/vocagateway](https://github.com/VocaHQ/vocagateway),
branch `main`, recorded as a **fixed SHA** in this repo.

- Gateway-only bugs, features, and CI belong **in vocagateway**. Open the PR
  there. Do not implement gateway server changes as files under this tree.
- Bump the pin here **on purpose** when vocaphone must ship that revision:

  ```bash
  just gateway-sync          # or: cd gateway && git fetch --tags && git checkout vX.Y.Z
  just gateway-pin-status    # confirm working tree vs HEAD:gateway vs origin/main
  git add gateway
  git commit -m "build: pin vocagateway to <sha or tag>"
  ```

- `just gateway-sync` / `git submodule update --remote` **does not commit**.
  Shipping and CI check out the recorded pin only — never run `gateway-sync` in
  this repo's workflows.
- Phone-only work can leave the pin alone.
- After a sync, `just gateway install` if dependencies moved.
- `just gateway test` (in the submodule) is lint, types, lockfile/audit,
  pytest, and `docker compose config`. `just gateway image` builds the
  container locally. Quality and image CI run in vocagateway, not here.

## Android

Develop against the **`full`** flavor (prebuilt sherpa-onnx JNI + whisper.cpp).
**`fdroid`** is whisper.cpp-only, telemetry compiled out, never uploaded to Play.

| Item | Rule |
| --- | --- |
| JDK | 21 (not "17 or newer"). Bytecode target is 17; the *compiling* JDK is 21 |
| Gradle | Wrapper in `android/` (do not introduce a system Gradle) |
| Flavors | Every task names one: `assembleFullDebug`, `testFullDebugUnitTest`, `lintFullDebug` |
| IDs | `applicationId` `com.vocahq.vocaphone`; minSdk 33, compileSdk 37, targetSdk 36 |
| Device | `just android run`; `ANDROID_SERIAL=…` if more than one; `just android permissions` grants mic / notifications / camera |
| Room | Commit `android/app/schemas/` when it changes; `just android ci` fails if stale |
| 16 KB pages | `just android ci` runs `tools/check-page-alignment.py` on the full debug APK |
| Native | whisper.cpp via CMake/NDK from the submodule; do not vendor a second copy |
| Secrets | Never commit `android/local.properties`, `*.keystore`, `*.jks`, `keystore.properties` |

The IME hot path (pointer handling, preview overlay, `InputConnection`
coalescing, dictionary scans, and the 120 Hz benchmark harness) is documented in
[android/AGENTS.md](android/AGENTS.md). Read it before touching
`ime/`. Never load the 10k-word list on the composition thread — not in
production code, and not to make a test pass.

There is **no** `connectedAndroidTest` recipe. Instrumented tests under
`android/app/src/androidTest/` are not a CI gate. Keyboard, bubble, and
microphone changes still need a physical-device note on the PR.

## iOS

`ios/project.yml` is the source of truth. Every iOS recipe runs `xcodegen`
first. After editing `project.yml`, run `just ios gen` and **commit** the
regenerated `VocaPhone.xcodeproj`. Do not hand-edit `project.pbxproj`. CI fails
when the checked-in project is stale.

| Item | Rule |
| --- | --- |
| Toolchain | Xcode (project asks for 26), XcodeGen, iOS 17+, Swift 6. Simulator default `iPhone 17` (`VOCAPHONE_SIM` / `just sim="iPhone 16" run`) |
| Packages | Commit `ios/VocaPhone.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved` when Swift deps change |
| User data | Never commit `xcuserdata/` or `*.xcuserstate` |
| Sherpa runtime | Swift package `sherpa-onnx` 2.0.4 (static product). Pin lives in `project.yml` and `Package.resolved`; do not vendor xcframeworks |
| Device | `just ios device` (signing must already work in Xcode). `VOCAPHONE_DEVICE` if several phones |
| Previews | `just ios lint-previews` (`ios/tools/check-preview-isolation.py`). Preview-only code stays behind `#if DEBUG` |
| Signing | Ship identifiers: `com.vocahq.vocaphone` (+ `.keyboard`, `.liveactivity`), App Group `group.com.vocahq`, team `92962VK378`. Personal bundle-id / team edits for a free Apple ID stay local — do not commit them |

The keyboard extension has no microphone entitlement of its own. Normally the
containing app records, shares versioned App Group session state with the
keyboard, and the keyboard inserts through `UITextDocumentProxy`.

One exception, for the **gateway route only**: when Quick Dictation is not
standing by, the keyboard may record a dictation itself through a hidden
`WKWebView` (`getUserMedia`, under vocaphone's microphone permission;
`KeyboardMicrophoneCapture.swift`). It then sends that one recording to the
**user's own gateway**, the address and token the app shared through the App
Group and the shared keychain group (`KeyboardDictation.swift`,
`KeyboardGatewayAccess`). Rules for that path:

- Record only after an explicit Dictate tap, and only while the keyboard is
  visible. Never stand by, never record in the background.
- Network calls from the keyboard go only to the configured gateway, only to
  send a dictation the user started. No other hosts, no analytics, no
  telemetry.
- Audio stays in the App Group's `pending-audio` and is deleted on success,
  exactly as in the app.
- Never run vocaphone's own on-device models in the keyboard (memory limit).
- Any failure to start falls back to opening the app, as before. The user can
  turn this off in Settings ("Record in the keyboard").

A second exception, on **iOS 26 and later**, when the user has chosen **Apple**
as the speech-to-text source (Settings › Voice model; never the default): the
keyboard may record the same way and transcribe with Apple's on-device speech
recognition (`SpeechAnalyzer`, which runs in a system process), under the same
rules: explicit Dictate tap, visible only, audio stays in `pending-audio` and is
deleted on success. The keyboard makes no network request of its own on this
path. Apple's model is downloaded by the app, which then marks the language ready
in the App Group (`AppleSpeechRoute.isReady`); only then does the keyboard
dictate in it, and it only registers that model through `AssetInventory`
(Apple keeps one reservation per process), which iOS serves from the copy
already on the iPhone. A language not marked ready opens the app. Too little memory, or no model for
the language, falls back to opening the app.

Full Access is for coordination with the app and these paths, never for
keylogging. Do not add telemetry to the keyboard target.

## Web and shared assets

`web/` is a dependency-free static site. `npm run check` is the gate
(`.github/workflows/quality-web.yml`). Pages deploy from `main` when `web/`
changes. Public Android install CTAs go to Google Play
(`https://play.google.com/store/apps/details?id=com.vocahq.vocaphone`), with
F-Droid (`https://f-droid.org/packages/com.vocahq.vocaphone/`) offered beside it.
Sideload APK links pin a concrete `android/v*` tag — never
`/releases/latest`.

Keyboard word lists and the emoji catalog live once at `assets/keyboard/`.
iOS references that directory from `project.yml`; Android merges it via
`sourceSets`. Do not fork a second copy. Generated emoji catalog and
suggestion table: `python3 tools/generate-emoji-catalog.py --check` (and
`--write` when regenerating). Brand vectors: edit constants in
`assets/generate.py`, not the output SVGs.

`assets/keyboard/chinese/s2hant.tsv` is generated from OpenCC by
`tools/generate-chinese-script.py` (`--check`, `--write`, and `--verify`, which
compares the ported algorithm with OpenCC). It needs the pinned OpenCC Python
package, so it is not a CI step: run it with
`uv run --with opencc==1.4.2 python tools/generate-chinese-script.py --verify`
when touching the table or either port (`ChineseScript.swift`,
`TraditionalChinese.kt`).

No nested `web/AGENTS.md` — the site has no extra agent rules beyond this.

## The local model catalog

The sherpa half of the catalog is duplicated by hand across three files, and
every model is pinned per file by size and SHA-256:

| | |
| --- | --- |
| Android whisper.cpp | `android/.../local/LocalModelCatalog.kt` |
| Android sherpa | `android/.../local/SherpaModelCatalog.kt` |
| iOS both | `ios/VocaPhoneShared/LocalModelCatalog.swift` |
| iOS pins | `ios/VocaPhoneApp/Models/{local,sherpa}_model_pins.json` |
| Hotword vocabularies (both) | `assets/speech/<model id>.bpe.vocab`, written by `tools/model-pins/bpe_vocab.py`; never edit by hand |

Do not hand-write a pin. `tools/model-pins/pin_models.py <repo>` resolves a
Hugging Face repository to per-file size and SHA-256 and prints it as Kotlin or
JSON; `tools/model-pins/check_catalogs.py` then asserts the three files agree on
every id, repository, revision and digest (for a file downloaded as a gzip, of
both the download and its contents), and that each bundled hotword
vocabulary rebuilds its model's pinned `tokens.txt`. The checker is offline and
belongs in any change that touches the catalog.

Two rules the catalog encodes, both easy to undo by accident:

- **Whisper on Android currently uses Q8_0.** The pinned ggml ARM repack
  implementation supports Q8 but not Q5. Its desktop matrix benchmark is not
  an end-to-end phone measurement; revisit this choice only with target-device
  latency, peak memory, and accuracy evidence.
- **Removing a model means adding it to `RetiredModels` / `RetiredLocalModels`.**
  A stored selection is an id, so a dropped row otherwise reads back as no
  selection and silently demotes the user to a first-run recommendation.

## Privacy, data, and architecture

Read [docs/privacy.md](docs/privacy.md) and
[docs/architecture.md](docs/architecture.md) before changing audio, tokens,
insertion, or network code.

**Do not commit** (even in fixtures, screenshots, or docs):

- Recordings or transcripts (`*.m4a`, `*.caf`, `*.wav` except the checked-in
  Android cue/test fixtures already allowlisted)
- Bearer tokens, `gateway/.env`, Keychain dumps
- Signing material: `*.p12`, `*.mobileprovision`, keystores, provisioning profiles
- Tailnet hostnames, personal gateway URLs, LAN IPs of real deployments
- Local DBs (`*.sqlite*`, `gateway/data/`)
- `.env`, `.envrc.local` (root `.envrc` is the only tracked direnv file)

Do not weaken loopback-by-default binding, bearer auth, upload size/duration
limits, success-path audio deletion, or explicit microphone indicators without
an explicit human decision. Usage reporting is **opt-in**, closed-vocabulary
counters to self-hosted Aptabase (`telemetry.vocahq.com`) — not a third-party
analytics SDK and not STT. Telemetry APIs must not grow a free-text parameter.
The iOS keyboard target must not report. The `fdroid` flavor compiles reporting
out.

Report microphone, recording, token, gateway, or tailnet issues via
[SECURITY.md](SECURITY.md), not a public issue.

## Tests and CI

Run the gate for what you changed. Skip the others on the PR template and say
why (docs-only, Linux host, no submodule, …).

| Change | Local | Workflow (path-filtered; drafts skipped until ready) |
| --- | --- | --- |
| `android/**`, `assets/keyboard/**`, `assets/speech/**`, `assets/dictation/**` | `just android ci` | Quality (Android) — JDK 21, recursive submodules, Room schema, 16 KB alignment |
| `ios/**`, `assets/keyboard/**`, `assets/speech/**`, `assets/dictation/**` | `just ios ci` | Quality (iOS) — macOS, stale `xcodeproj`, preview isolation, unit tests |
| `native/**` | `cargo test` in `native/tinyasr`, and both apps' gates | Quality (Android), Quality (iOS), Quality (shared assets) |
| WhisperKit or sherpa-onnx version, `ios/VocaPhoneApp/Models/**`, `Sherpa*`, transcript finishing | `just ios model-test` (downloads the pinned Whisper and Parakeet models) | Quality (iOS) runs it on those paths: real models on synthesized speech. Unit tests stub both engines, so only this catches a decoder regression |
| `web/**` | `cd web && npm run check` | Quality (web); CodeQL (web) |
| `assets/keyboard/**`, `tools/**` | `python3 tools/generate-emoji-catalog.py --check` | Quality (shared assets) |
| `.github/workflows/**` | — | Lint workflows (`actionlint`) |
| Gateway pin or submodule work | `just gateway test` | vocagateway CI; this repo does not re-run gateway quality |
| Any | `git diff --check` | Semgrep on PRs (non-blocking); CodeQL native is post-merge / weekly, not a PR gate |

Keyboard, microphone, background audio, or insertion: verify on a physical
device (`just ios device` / `just android run`) and describe app, OS, and the
exact sequence in the PR. See [docs/device-setup.md](docs/device-setup.md).

Maintainers may comment `/build`, `/build android`, `/build ios`, or
`/build-quick` for installable artifacts. Agents do not trigger that.

Do not tag releases (`android/v*`, `ios/v*`) or bump store versions unless the
task is a release. See [docs/releasing.md](docs/releasing.md).

## Git, commits, pull requests

- Conventional commits: `feat`, `fix`, `docs`, `ci`, `build`, `chore`, `test`,
  `refactor` — optional scope `android`, `ios`, `web`, `gateway`. Example:
  `docs: add AGENTS.md with mandatory git worktrees`.
- Never push to `main`. Never commit on `main`. Never merge the PR (maintainers
  merge). Never force-push to other people's branches.
- Follow [.github/pull_request_template.md](.github/pull_request_template.md).
  Docs-only: mark `just ios ci` / `just android ci` / device testing N/A and
  say so.
- Stacked PRs: an Android follow-up branches off the open Android PR (for
  example `android/predictive-text`), not off `main`, so review stays stacked.
  If that base is rebased, rebase the follow-up onto it rather than merging.
- Keep the diff focused. Update `docs/` when data flow, permissions, retention,
  or network behavior changes.
- Do not add recordings, tokens, tailnet names, or signing files to "make CI
  pass."

## Out of scope unless asked

- Inventing a Voca-hosted speech cloud, relay, or "Voca API" for audio
- Editing upstream `whisper.cpp` or vocagateway *as if they were this repo*
- Changing bundle IDs, App Group, or `DEVELOPMENT_TEAM` in a contributor PR
- Play / TestFlight listing, keystore, or App Store Connect API key work
- Merging, tagging, or pushing to `main`
