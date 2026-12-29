# Privacy and threat model

## Data flow

The containing iPhone app records only after an explicit Start action. It keeps
recoverable audio in the App Group container, sends it to the configured
bearer-authenticated gateway over HTTP or HTTPS, and deletes the iPhone copy
after a transcript is safely stored. HTTPS or an encrypted private network is
recommended so the recording and token are protected in transit.

For iPhone completed-file uploads and retries, the app prepares a temporary
mono 16 kHz AAC/M4A copy at 48 kbps to reduce transfer size. The recoverable WAV
stays on the phone until success. The temporary copy is removed when the upload ends,
including on failure or cancellation; if encoding fails or the copy would be
larger, the app sends the WAV. On-device transcription uses the WAV.

A recording in which the model finds no speech is deleted as soon as that is
known, the same as after a transcript: the session ends there, and there is
nothing a retry could recover.

For gateway models that do not decode incrementally (including Whisper), the
iPhone sends mono 16 kHz, 16-bit PCM through a bounded HTTP/HTTPS upload while
the dictation is being recorded. The gateway receives it as a streaming WAV
and transcribes only after Finish closes the upload. A supporting gateway
returns the transcript in the upload response; an older gateway receives a
separate Finish request with the same session ID, without another audio upload.
Session setup overlaps
recording. Failed connections, stalled transfers, or dropped chunks abandon
this upload and use the complete local WAV for the compressed batch fallback.
Only audio from the explicit dictation is sent, never Quick Dictation standby
buffers. The existing gateway authentication, limits, and retention still apply.

### Recording in the keyboard (gateway route)

With a gateway configured and **Record in the keyboard** on (Settings ›
Dictation; on by default), a Dictate tap while Quick Dictation is not standing
by records in the keyboard extension instead of opening vocaphone. iOS gives
keyboards no microphone of their own, so the keyboard records through a hidden
WebKit view (`getUserMedia`); iOS attributes the recording to vocaphone's
microphone permission and shows the orange indicator as usual. It records only
after that tap and only while the keyboard is on screen, never in standby.

The keyboard writes the dictation as mono 16 kHz WAV to the same App Group
`pending-audio` directory the app uses and sends it, with the app's bearer
token, to the gateway address the app shared with it — no other host. To make
that possible, the app keeps the gateway token in the App Group's keychain
access group (readable by vocaphone's own app and keyboard, nothing else) and
mirrors the gateway address into the App Group defaults. The recording is
deleted once the transcript is ready; a failed upload keeps it for Retry, and
the app's orphaned-audio sweep removes it an hour after its session ends. A
recording the app made is deleted as soon as the app sees that its dictation was
cancelled or has expired, since Retry can no longer use it; the same sweep is
the backstop. Words
from the text around the cursor are used for spelling in the keyboard only and
are never sent. The keyboard makes no other network request and reports no
telemetry. vocaphone's own on-device models never run in the keyboard; that
route records in the app, except as below.

### Apple speech recognition (iOS 26 and later)

A third speech-to-text source beside the on-device models and the gateway:
**Apple** in Settings › Voice model. Never selected by default. With it chosen,
Apple's on-device speech recognition (`SpeechAnalyzer`) transcribes every
dictation on the iPhone, in the app and, while Quick Dictation is not standing
by, in the keyboard: a Dictate tap records in the keyboard the same way as the
gateway route and the keyboard transcribes the WAV without opening vocaphone.
The audio never leaves the iPhone and nothing is sent over the network. iOS 26
needs no Speech Recognition permission for this. Apple's speech model is
downloaded by iOS when vocaphone opens; the keyboard then reserves the same
model for itself, which iOS serves from the copy already on the iPhone. The
recording is deleted once the transcript is ready, as on the other routes.

With **Hinglish** on (Dictation › Language, Hindi only; off by default), Hindi
dictation from any route is rewritten in Latin letters on the iPhone
(`HinglishRomanizer`, rules and a small word table, no model, no network).

When Quick Dictation is enabled, the containing app may keep microphone input
active so later keyboard actions do not need another app handoff. The window is
the user's choice — 10 minutes by default, 20 minutes, or until vocaphone is
closed. The system's orange microphone indicator remains visible. Audio buffers
captured while waiting are discarded in memory: they are not written to disk,
placed in shared state, or uploaded. Only audio after an explicit Dictate action
is saved for transcription. The user can turn Quick Dictation off in the app,
or pause the current window from the Live Activity without changing the
setting.

With on-device transcription, the dictation's own audio is also passed, in
memory, to a voice activity detector bundled in the app (Silero VAD) and to the
selected model while the user is still speaking, so the transcript is ready
sooner. That audio is the same dictation audio already being recorded; it goes
nowhere else, is not kept after the dictation, and nothing it produces beyond
the transcript is stored. Diagnostics record only a duration, a yes/no for
whether the text was decoded before Finish, and how many milliseconds of
trailing silence were left out.

Android does the same for on-device dictations with **Transcribe while
recording** on (Settings › Recording, shown with an on-device model; until you
choose, on only for the smaller Whisper models on faster phones). The same Silero model (`assets/vad/`, shipped in the `full` and `x`
APKs only; the F-Droid build has no detector and no setting) and the selected
model read the dictation's audio in memory while it is recorded. Nothing new is
written to disk: the recoverable WAV is the same one as before and is deleted
on the same terms. The audio held in memory for this is released when the
dictation finishes or is cancelled. Diagnostics record only two content-free
markers: that the text decoded before Stop was used, and that a trailing pause
was left out.

### Text around the cursor (Use nearby text for spelling)

**Use nearby text for spelling** is on by default, next to Custom words
(iOS: Settings › Dictation › Custom words; Android: Settings › Words ›
Dictation). It applies only to a dictation started from the VocaPhone
keyboard, never to the floating mic, Shortcuts or the in-app scratchpad. On
Android, turning it off also stops the wider read the keyboard makes when it
inserts a dictation (see Android keyboard below).

- **What is read, and when.** Once, when the user taps Dictate: at most 1,000
  characters before and 1,000 after the cursor of the field being dictated
  into. On iOS that is `documentContextBeforeInput` /
  `documentContextAfterInput`, which iOS itself may cut shorter; on Android
  `getTextBeforeCursor` / `getTextAfterCursor`, called once off the main
  thread and given 300 ms to answer.
- **What is kept from it.** Only names and identifiers (`ContextTerms` on both
  platforms): camelCase, snake_case and kebab-case words, words with capitals
  inside them (GitHub), words that start with two capitals (CUDA, OAuth), and
  capitalized words that do not start a sentence and are not in the keyboard's
  English word list. At most 100. The text itself is dropped as soon as the
  terms are taken from it.
- **Where the terms go.** On iOS the terms are extracted inside the keyboard
  extension; the text never leaves it. The terms are written beside the
  session record in the App Group container (`sessions/<id>.context`), and the
  containing app reads and deletes that file in one step when it claims the
  dictation. A file nobody took is deleted when the session is saved in any
  state past "waiting for the app" (including when an unclaimed session
  expires), when the session is deleted, and by the app's housekeeping sweep,
  which removes any such file over an hour old with no session record. On Android the keyboard and the app share a process:
  the text is read and the terms extracted there, and the terms are passed in
  memory to that one dictation and nowhere else. On both, the app holds them
  in memory until that dictation's transcript is finished, fails or is
  cancelled, then forgets them.
- **What they do.** They are the least important recognition hints
  (`RecognitionHints`): the Whisper prompt and Qwen3-ASR's hotwords get them
  after the user's own custom words, and only as room allows; the hotwords of
  Parakeet Unified and v2 too, but only while the user's own lists already
  have the model in hotword search. After the
  user's own vocabulary is applied, a transcript word whose letters exactly
  match a term is written the way the field writes it. Never a near miss, never
  a single ordinary English word, never a code identifier made out of several
  spoken words, and never against the user's own spelling of the same word.
- **What never happens to them.** They are not stored beyond that hand-off,
  not added to History, custom words, learned words or the personal
  dictionary, not written to the diagnostic log or usage statistics, and not
  sent anywhere: on a gateway route the gateway gets only the audio, and the
  spelling pass runs on the phone afterwards.
- **Where nothing is read.** With the setting off. On iOS, in any field where
  typing intelligence is off: secure entry, password, new-password,
  one-time-code and card-number content types, and number, phone and decimal
  pads. On Android, where dictation is not offered at all (passwords and
  PINs), in fields that set `IME_FLAG_NO_PERSONALIZED_LEARNING` (incognito
  tabs, private messaging), and in fields whose hint or id names a secret
  (one-time codes, card numbers, recovery phrases; the floating mic's list).
  iOS gives a keyboard no equivalent of the incognito flag.

**Fix grammar (English)** is off by default (Settings › Dictation › Output). It
is only offered where the app already ships ONNX Runtime: the iOS app and the
Android `full` and `x` builds, not the F-Droid build. Turning it on first
downloads a 28 MB grammar model, MindType tagger v2.0 by Mindscend
(Apache-2.0), from the `onnx/` folder of
[`Mindscend/mindtype-tagger-v2.0`](https://huggingface.co/Mindscend/mindtype-tagger-v2.0)
at revision `e58cbb68c382a894a9f6de704fe385ec260f0949`.
Every file is checked against a pinned size and SHA-256 before it is used,
the same way as a speech model; the model itself is
`onnx/mindtype_tagger.onnx`, SHA-256
`cde26b40d62216c0b5680725b5e3f3b438f50cb6d02e05c395bf13059467da76`. An update
from a build that used v1.5 deletes the old model and, if the user had
downloaded it, downloads v2.0 in its place; a download that fails is tried
again at each app start while the model is missing for someone who agreed to
it. That agreement is stored separately from the switches
(`grammar_model_requested` on Android, `grammarModelRequested` in the App
Group defaults on iOS): it is recorded when the user starts a download from
Fix grammar or from Writing check's offer, withdrawn (with Fix grammar) if
they cancel one, and carried over from older builds only for those who had a
grammar model on the phone or Fix grammar on. "Check while typing" on its own
never downloads the model. The download sends nothing but the request for
those files. Once it is on, the
finished on-device English transcript is corrected on the phone, in memory,
before it is styled; the text is never sent anywhere for this, and nothing
the model produces is stored beyond the transcript itself. It never runs on a
gateway transcript, on another language, or on the Raw style, and it never
runs in the iOS keyboard extension. If the model cannot run, the transcript is
used unchanged and the diagnostic log records only that it happened
(`grammar_failed` and similar), never any text. It reports nothing to usage
statistics.

**Blocked suggestions** (Android): words long-pressed off the keyboard's
suggestion strip are stored as a list of words in the app's settings store on
the phone, never the text they appeared in. Settings › Keyboard shows how many
there are and resets them.

**Custom words and replacements** (Settings › Dictation on iOS, Settings ›
Personal dictionary on Android) are stored on the phone: in the App Group
defaults on iOS, beside the other dictation settings, and in the app's own
settings store on Android. They are applied to the finished transcript on the
phone, on every route, and passed to an on-device Whisper or Qwen3-ASR model as
a hint. They are never sent to a gateway, logged, or included in a diagnostics
export. To decide whether ordinary words were a misheard custom word, the
on-device engines' per-word confidence is read in memory for that one
dictation and discarded with it.

### Learning from corrections (Learn from my corrections)

**Learn from my corrections** is on by default (iOS: Settings › Dictation ›
Custom words › Suggested; Android: Settings › Words › Suggested). It applies
only to a dictation the VocaPhone keyboard itself typed, and only while the
user goes on editing with the VocaPhone keyboard; never to the floating mic,
the voice shortcut on Android, or Shortcuts.

- **What is read, and when.** For at most 20 seconds after a dictation is
  inserted — ending sooner at the next dictation, when the keyboard is hidden,
  or when the user moves to another field — the keyboard looks at the text
  around the cursor after each change, to find the dictated span again and see
  what the user changed in it. On iOS that is the `documentContextBeforeInput`
  / `documentContextAfterInput` snapshot the keyboard already takes on every
  change, which iOS may cut short. On Android it is the coalesced
  `getTextBeforeCursor` / `getTextAfterCursor` read the keyboard already makes
  after each change, widened while a dictation is followed to the dictation's
  length plus about 110 characters each side (at most about 1,100). No extra
  read is made per keystroke; the comparison runs off the main thread.
- **What is kept.** Only the spelling fixes, as "heard → corrected" pairs
  ("Namratha → Namrata", "git hub → GitHub"), at most three per dictation, with
  two yes/no flags (whether the heard form is one ordinary English word, and
  whether the fix names something). The text around them, and the dictation
  itself, stay in memory and are dropped when the dictation stops being
  followed. Rewording, swapping one ordinary word for another, and text that is
  not mostly English words are not learned from.
- **Where the pairs go.** On Android the keyboard runs in the app's process and
  stores them in the app's own `correction_learning` DataStore. On iOS the
  keyboard writes each batch of pairs as one small file in the App Group
  container (`learned-corrections/`, at most 20 waiting, versioned); the app
  reads and deletes them when it comes to the foreground or Suggested opens,
  and keeps them in the App Group defaults. Up to 50 suggestions and 200
  dismissals are kept. Nothing is sent to a gateway, logged, reported to usage
  statistics, or included in a diagnostics export.
- **Added for you.** A name or term (a fix with a capital or a word not in the
  English list) that the user makes the same way twice is added to their custom
  words, and to their replacements when the engine heard different letters,
  without asking. Everything else waits under Suggested for Add or Dismiss.
- **Where it never reads.** Password, PIN and one-time-code fields, number
  pads, card-number fields (iOS: wherever typing intelligence is off;
  Android: wherever dictation is not offered, fields whose hint or id names a
  secret, and fields that set `IME_FLAG_NO_PERSONALIZED_LEARNING`, such as
  incognito tabs).
- **Clearing it.** Turning the switch off stops the reading and, on iOS,
  deletes any batches still waiting. Clear suggestions forgets every suggestion
  and dismissal. Words already added stay in Custom words and Replacements
  until the user removes them there. Deleting the app removes everything.

**Writing check (English)** is VocaPhone's Grammarly-style checker for typed
text. It has four ways in, and every one of them checks on the phone:

- **The Writing check button** at the start of the keyboard's suggestion row,
  which checks the field's text when tapped.
- **Check while typing** in the keyboard (off by default; Android: Settings ›
  Keyboard › Writing check; iOS: Keyboard › Writing check), which checks after
  each pause in typing and shows the count on the same button.
- **The Writing check screen** in the app, which opens on text the user pastes
  or writes, on a History transcript, or on the field's text when the
  keyboard's "Open app" is tapped.
- **Android's text selection menu and Share sheet** ("Writing check"): the
  selected or shared text is handed to the app by the system, and when the
  field is editable "Replace" hands the corrected text back to that app.
- **Android's system spell checker**, only if the user picks VocaPhone under
  the system's spell checker setting.

There are four checkers. The **rules** (`assets/keyboard/writing-rules.json`),
the **spelling dictionary** (`assets/keyboard/en-spelling.txt`, a SCOWL word
list) and the **agreement checks** with their part-of-speech tagger
(`assets/keyboard/en-pos.bin`) ship inside the app and the keyboard and need no
download, no ONNX Runtime and no network, so they also run in the F-Droid build
and inside the iOS keyboard extension.

The iOS **Writing check screen** (in the app, never the keyboard) can also ask
Apple's own on-device checkers. On iOS 27 it passes the text to the system's
grammar check (`UITextChecker`), which runs on the iPhone. On iPhones with
Apple Intelligence, a **Deep check** button asks the on-device Apple
Intelligence model (`SystemLanguageModel` in the Foundation Models framework,
not Private Cloud Compute) for a list of edits, only when the user taps it.
Neither is sent anywhere by VocaPhone, and their suggestions are offered like
any other: nothing changes until the user accepts one. Deep check's are
generated, so the screen says so, and each must name words that are in the
text and change at most four of them. The **grammar model** is the Fix grammar model above,
used only once it has been downloaded. None of them sends the text anywhere. Suggestions are
only *offered*: nothing in a field changes unless the user taps one, with one
exception the user has to turn on, **Fix obvious typos as I type**, which
corrects known misspellings and missing apostrophes after a pause and offers
Undo. It never runs in password, address, link, e-mail, name or search fields,
in fields that turned suggestions or autocorrection off, with suggestions off,
or on text that does not read as English, and not while text is selected.
Tapping the Writing check button is the user asking, so on iOS it also checks a
field that turned autocorrection off, as many chat apps do; it still never
reads password, one-time code, number, link, e-mail or address fields. The
user's own words (dictionary, custom vocabulary, learned words, snippet
triggers, and on iOS their text replacements and contact names) are never
flagged or changed.

- **Android keyboard:** the keyboard runs in the app's own process. After a
  pause it reads the field around the cursor once
  (`getSurroundingText`, at most 2,000 characters on each side), checks it in
  memory, and keeps the model's answer for each sentence only for as long as
  the user stays in that field. The model is released a minute after the
  keyboard closes.
- **Android spell checker:** the system binds to it (`BIND_TEXT_SERVICE`) and
  hands it the text of the field being edited, a sentence at a time, as it
  does for any spell checker; it is checked in the app's process and only
  correctness is reported back to the field. It replaces the phone's own
  spell checker for as long as it is chosen.
- **iOS keyboard:** the rules run in the extension. A keyboard extension is not
  given enough memory to run the model, so sentences the model has not seen
  are handed to the vocaphone app on the same iPhone: the keyboard writes them
  to one file in the App Group (`typed-grammar-request.json`, at most twelve
  sentences), which the app deletes as it reads it, and the app writes the
  model's text back to `typed-grammar-answer.json`, which the keyboard deletes
  as it reads it. The request carries only those of the user's protected
  words that occur in the sentences, never the whole list, so the address
  book is not copied into it. A question nobody collects is deleted when the
  keyboard closes, when checking stops, or when the app next starts; an answer
  nobody collects is deleted by the app five seconds after it is written. This
  needs Full Access (it is the App Group) and only works while the app is
  running, which Quick Dictation keeps it doing in the background; otherwise
  only the rules run and nothing is written. "Whole message" reads past the
  window iOS gives a keyboard by moving the cursor to each end of the field
  and back, only when tapped, and stops if the user taps or types in the
  field meanwhile. "Open app" writes the field's text to
  `writing-draft.json` in the App Group, which the app deletes as it opens it.
  The keyboard deletes it if the app does not open, and the app and keyboard
  delete one left a minute or more on their next start. The keyboard extension still never loads the
  model, makes no network call, and reports nothing.

Neither platform logs, stores beyond those transient files, or reports any of
the text. Failures are recorded only as the content-free grammar events above.

**History** keeps, beside a transcript Fix grammar changed, the same
transcript without the grammar stage, so the change can be seen and undone. It
lives and is deleted with the transcript.

With **Show words while speaking** turned on (Settings › Dictation; off by
default), while the recording is still going, the words those early decodes
produced are written to a small file beside the session record in the App Group, so the
keyboard can show them under the waveform. It is the same place, and the same
kind of text, as the finished transcript: nothing new leaves the phone. The file
is deleted as soon as the session leaves the recording state, and with the
session itself. It is never logged, and it is never what gets inserted — the
finished transcript is.

### Android gateway audio

An explicit Android dictation writes a recoverable mono 16 kHz WAV in private
app storage. On a gateway route, a bounded background consumer also sends that
dictation's PCM16 audio to the configured bearer-authenticated HTTP/HTTPS
endpoint during recording. Batch models receive a streaming WAV; they
transcribe after Finish closes the upload. A supporting gateway returns that
transcript in the upload response; an older gateway receives a separate Finish
request using the same session ID, without a second audio upload. Models with incremental support
retain their authenticated WebSocket path. On-device dictation sends no audio
to the gateway, even when gateway settings remain configured.

If this live transport fails or drops frames, the complete WAV remains the
fallback. Completed-file uploads and retries prepare a temporary mono 16 kHz
AAC/M4A at 48 kbps in private app cache and send it only when it is smaller.
An encoding failure or unfamiliar format sends the original file. Temporary
copies are removed after success, failure, and cancellation; the recoverable
WAV follows the existing success/retry lifecycle. Audio conversion happens
off the microphone and UI threads. Existing gateway authentication, upload
limits, and retention apply to both paths.

### Android recordings kept for Retry

The Android recording is deleted as soon as a transcript is produced, whether
or not it is inserted. A failed dictation keeps its WAV in private app storage
only when Retry can still help:

- a gateway that could not be reached, was busy, or failed in a way that may
  not repeat, and an on-device transcription that failed;
- a gateway that rejected the bearer token (HTTP 401/403) or whose model does
  not support the chosen language. Sending the same request again would fail
  the same way, but after the token or language is changed in Settings the
  same recording can succeed, so it is kept rather than making the user say
  it again. A Retry of a language rejection uses the language selected now;
- a reply that did not come from the gateway, such as a Wi-Fi sign-in page;
- a recording only the start of which could be saved, usually because the phone
  is out of storage, when no complete copy had already been transcribed or
  sent to the user's gateway. The message says that Retry has only that part;
- a dictation whose process ended while it was recording or transcribing (the
  system reclaiming memory, a crash). The next time VocaPhone starts, the
  recording left in private app storage appears in History as interrupted, with
  Retry; nothing is transcribed or sent until the user taps it. Its retention
  window counts from when the recording stopped, and one already past it is
  deleted instead. A recording the user cancelled is deleted at the cancel, and
  one that is too short or silent is deleted rather than offered.

Every other failure deletes the recording immediately: a recording larger than
the gateway accepts (HTTP 413), one the gateway could not read, an empty
transcript, an interrupted or silent microphone. A kept recording is deleted
when a Retry succeeds, when its History entry is deleted, or when the audio
retention window chosen under Settings › Privacy passes (1, 6 or 24 hours; 6 by
default), whichever comes first. The window counts from the first failure and a
failed Retry does not extend it. It is enforced when VocaPhone starts and when
Retry is tapped: a recording past it is deleted, never sent.

Leaving a text field, or switching keyboards, while the keyboard is dictating
no longer discards the recording. Recording stops at that moment and the
dictation is transcribed as usual; the transcript is saved to History without
being inserted, because whichever field has focus by then is not the one it was
meant for. The keyboard offers it as "Saved to History" with an Insert button
for a few seconds; inserting it is always the user's tap. Its recording follows
the rules above.

The gateway host stores randomized audio names under its private data directory.
On success, original and normalized audio are deleted by default. Failed and
abandoned sessions remain for the retry window (24 hours by default), after
which `vocaphone-cleanup` removes them. SQLite stores lifecycle metadata and the
result needed for idempotent retry.

### Shared audio files (both apps)

A voice message or audio file shared to VocaPhone (Android: Share or Open
with, "Transcribe with VocaPhone"; iPhone: "Open in" or the share sheet's copy
to the app) is transcribed with the route the user already chose for
dictation:

- **On-device route** (the default once a model is downloaded): the file is
  decoded and transcribed on the phone. Nothing is sent anywhere.
- **Gateway route**: only when that is the route the user selected. The decoded
  audio goes to the user's own gateway exactly as a dictation's would (same
  bearer token, same upload size and duration limits, same success-path
  deletion on the gateway). A recording longer than the gateway accepts is
  refused on the phone before upload. If the transcription fails or the
  screen is closed after the gateway session was created, the app asks the
  gateway to delete that session, so the gateway does not keep audio nobody
  will collect.

VocaPhone keeps no copy of the audio. The file is decoded to a 16 kHz mono WAV
in the app's cache directory (Android `cache/shared-audio`, iOS
`tmp/shared-audio`), never backed up, and that directory is emptied when
transcription ends, whether it succeeded, failed or the screen was closed; any
upload copy made beside it goes with it, and anything a killed process left
behind is swept at the next launch or before the next file starts, whichever
comes first. Closing the screen stops an on-device decode at its next window,
and sharing a second file stops the first. On iPhone the copy iOS hands the
app (`Documents/Inbox`, or `tmp/…-Inbox`) is deleted at the same time. If iOS
ended the app first, that copy is deleted when the next file starts, or at the
next launch once it is ten minutes old. A file opened in place
from Files is the user's and is left alone. The original in WhatsApp,
Telegram or Files is untouched.

The transcript is shown with Copy, Share and Save to History. It is saved to
History only when the user taps Save. Shared audio is limited to 30 minutes.
No telemetry is recorded for it.

## Security controls

- Configurable gateway binding, with loopback recommended for private deployments
- Tailscale Serve private ingress over a loopback listener; no Funnel
- Independent high-entropy bearer token, with additional named per-device
  tokens available so losing one phone means revoking that device's token
  rather than rotating every paired device's credential (see "Per-device
  tokens" below)
- Token stored in an iPhone Keychain item and a mode-600 Mac file
- Strict upload types, byte limits, duration limits, and one transcription slot
- FFmpeg and `whisper.cpp` invoked with argument arrays, never a shell
- Opaque file references and canonical server-owned paths
- No third-party analytics or transcription service; see "Usage reporting" below
  for the optional, off-by-default counters the apps can send to a server
  VocaHQ self-hosts
- No ordinary logging of audio, transcripts, tokens, or private endpoint values
- In-memory operational metrics contain only counts, queue activity, stage
  timings, real-time factor, peak process memory, and process uptime; they reset
  on restart and include no transcript or session data
- Docker Compose mounts the bearer token as a secret instead of a container
  environment variable; `/data` is the only persistent application volume

The Compose source token is normally stored in the host-only `gateway/.env` file
before Docker mounts it at `/run/secrets/vocagateway_token`. Keep that file at mode
`600`, exclude it from backups shared with other people, and never commit it.

Streaming (Moonshine's streaming tiers, or sherpa-onnx's streaming Zipformer
model) uses the same bearer token and configured HTTP/HTTPS host as the batch
API (`ws://` on trusted HTTP networks, `wss://` with HTTPS). The iPhone
continues writing the bounded WAV while streaming so a socket interruption can
fall back without losing the dictation. Partial transcripts are not persisted by
the gateway or written to ordinary logs.

On Apple silicon, the managed WhisperKit service binds to a random
`127.0.0.1` port and is never published to the LAN or tailnet. Only the
authenticated vocaphone gateway is externally reachable; the sidecar receives
the already-local normalized WAV and does not add a cloud hop.

## Network transport choices

Tailscale is recommended but not required. The iPhone app accepts both HTTP and
HTTPS gateway URLs so it can reach a local hostname, another private VPN, or a
VPS. The bearer token authenticates requests but does not encrypt them.

- Use HTTP only on a trusted private LAN or encrypted VPN. Anyone able to inspect
  that traffic could read the bearer token and uploaded recording.
- Use HTTPS with a valid trusted certificate for a VPS, public DNS name, or any
  untrusted network.
- Never expose the gateway's plain HTTP port directly to the public internet.
- A self-signed HTTPS certificate must be explicitly trusted by iOS; a publicly
  trusted certificate is simpler and safer for a VPS.

## Full Access

The keyboard requests Full Access because the product coordinates a containing
app and a gateway the user runs. The extension does not record microphone audio,
inspect unrelated keystrokes, or use clipboard insertion. iOS still controls
whether a third-party keyboard is available in a field.

Typing intelligence does **not** need Full Access, and must not: a keyboard that
cannot type without it is not a keyboard. The one exception is the optional
Check grammar, which reaches the containing app through the App Group (see
above) and simply does nothing without Full Access. Without Full Access, completions,
corrections and predictions all still work; only learned words stop persisting,
and the Keyboard settings screen says so rather than pretending otherwise.
Keyboard haptics are also unavailable without it, because iOS gives an extension
no route to the Taptic Engine, and that is stated next to the switch.

## iOS keyboard

The iOS keyboard completes, corrects and predicts entirely on the device.

- **Where suggestions come from.** `UITextChecker` — the same dictionary iOS
  uses in every other app, in whatever languages the user has installed — plus a
  frequency-ordered English word list and bigram table shipped in the app
  bundle, the user's own text replacements and contact names via `UILexicon`,
  their custom words, and words the keyboard has learned. No network call is
  made for a suggestion, ever, including to a configured gateway.
- **What the keyboard reads.** The word being typed, which the keyboard tracks
  itself, and `documentContextBeforeInput` to reconcile that word after the
  cursor moves. iOS gives a keyboard extension no composing region, so this is
  the only way to know which word to replace. Neither is logged or stored.
  With Check grammar on, the last sentence or two of that context goes to the
  containing app after a pause, as described above. When a dictation starts,
  with Use nearby text on, the keyboard also reads up to 1,000 characters
  either side of the cursor once and hands only the names and identifiers in
  it to the app; see [Text around the cursor](#text-around-the-cursor-use-nearby-text-for-spelling).
  After a dictation, the same snapshot is compared off the main thread for up
  to 20 seconds to learn the user's spelling fixes; only the pairs reach the
  app (Learning from corrections, above). Inserting a dictation reads the same
  two properties once, as it always has, to space it and to fit it to the
  sentence it lands in (Insertion fit, under Android keyboard); nothing beyond
  the window iOS hands the keyboard is read for that, and it is not kept.
- **Sensitive fields.** Suggestions, correction, prediction and learning are all
  switched off — not merely hidden — in password, new-password, one-time-code,
  card-number and number-pad fields.
- **Learned words.** Words typed three times without being undone, and words
  tapped in the suggestion row, are stored in the App Group on this iPhone,
  capped at 2 000 and evicted least-recently-used. They are never written to the
  system-wide dictionary that other apps read, never listed in the interface
  beyond a count, and are erased by "Reset learned words" or by deleting the app.
  The one way they leave the iPhone is a settings file the user exports
  (see [Exporting and importing settings](#exporting-and-importing-settings)).
- **Words used often.** With Learn as I type on, the keyboard counts how often
  each ordinary word is typed or picked, so the user's own come first in the
  suggestion row. Only words in the shipped word list are counted, one by one:
  never the text around them, never which word followed which, and never a word
  the list does not have. Nothing is counted in the sensitive fields above, in
  name, address, link, search and username fields, for a word the user asked
  never to be suggested, or where the app turned autocorrection off. The counts are in the same App Group file, capped at about 1 000 words
  and halved after 5 000 uses, never listed and never exported, and "Reset
  learned words" erases them.
- **Learned typo fixes.** With Learn as I type on, a word the user fixes by
  hand — picking a correction in the suggestion row, or deleting into a word
  and retyping it as a near spelling — is stored as the pair (typed, fixed) in
  the same App Group file, capped at 500 pairs. A typo fixed the same way twice
  is then fixed on space; one fixed two ways, or whose fix the user took back,
  never is. Only those word pairs are kept, never the text around them, and
  "Reset learned words" erases them with the words.
- **Emoji picked.** With Learn as I type on, the last 30 emoji tapped in the
  iPhone keyboard's suggestion row or on its emoji page are kept in the App
  Group, so the one the user prefers leads and the page can show what is used
  most. Only the emoji, never the word or what was typed in the page's search,
  which is matched on the phone and forgotten when the page closes. "Reset
  learned words" erases them. Android uses the emoji panel's recents, which a
  password or incognito field never adds to.
- **Where the fingers landed.** While a word is being typed, the keyboard keeps
  where each letter's tap landed inside its key (an offset from the key's
  centre) to rank corrections. It is held in memory for the current word only
  and is never stored or logged.
- **Shortcuts and hardware-key dictations (iOS).** A dictation started from
  Shortcuts, Siri, the Action button or a key combination bound with Full
  Keyboard Access (Toggle dictation) is copied to the clipboard when its
  transcript is ready, so it can be pasted into any app. The copy is local only
  (never Universal Clipboard) and can be turned off in Settings › Hardware
  keyboard › Copy the transcript. vocaphone never learns which keys were
  pressed, only that its intent ran. See [iPad hardware keyboard](ipad-hardware-keyboard.md).
- **Clipboard.** The keyboard never reads the clipboard to decide anything.
  Paste, in More, is the system's own button, which hands the clipboard to the
  keyboard only when the user taps it — so iOS shows no "Allow Paste" prompt.
- **Clipboard history (optional, off by default, Full Access only).** With
  Settings › Keyboard › Clipboard history on, the keyboard keeps recent text
  clips so they can be typed again from the clipboard panel (in More). It never polls the clipboard and never reads it when the keyboard
  appears: it reads `UIPasteboard` content only when the user opens the panel
  (once per copy, tracked by `changeCount`, which iOS may answer with its own
  paste prompt), takes the text the system Paste button hands over on a tap,
  and keeps what the user cuts or copies from the keyboard's edit row. Nothing
  is read or kept in password, new-password, one-time-code or card-number
  fields. A copy that was on the clipboard while such a field had the keyboard
  (its `changeCount` is noted as the field arrives and as it goes), or that
  was pasted where it could not be kept, is never read into the history
  later. A copy carrying `org.nspasteboard.ConcealedType`, `TransientType` or
  `AutoGeneratedType` (how password managers mark secrets) is skipped without
  reading its text, and one over 64 KB is skipped without decoding it. Clips
  are stored in one file in the App Group (`keyboard-clipboard-history.json`),
  capped at 30 clips of up to 2,000 characters, protected with complete file
  protection, excluded from backups, never synced, never sent anywhere, and
  never in a diagnostics export.
  **Retention:** unpinned clips are deleted once older than the chosen window
  (1 hour, 1 day by default, or 1 week): from the file itself each time the
  keyboard appears and each time vocaphone opens (the file only; neither reads
  the clipboard to do it), as well as when the panel opens. Pinned clips stay
  until unpinned or cleared. "Clear clipboard history" in Settings, or turning
  the switch off, deletes the file, pins included, as does vocaphone opening
  while the history is off or after the keyboard reported running without Full
  Access; the panel's Clear removes unpinned clips.
- **Edit row.** Cut, Copy and Undo in More act only on the selection the host
  reports and on the keyboard's own last insertion (a paste, a clip, a
  dictation, or its own cut). A keyboard cannot reach the host app's undo, so
  nothing else is undone; there is no Select All because iOS gives a keyboard
  no way to select.
- **Android: learned fixes and autofill.** The Android keyboard keeps the same
  kind of typo→fix word pairs (picked from the strip, or undone) in its own
  DataStore on the phone, never the text around them; Settings › Keyboard ›
  "Forget learned fixes" clears them. The same store counts how often each word
  is typed or picked, so the user's usual words are suggested sooner: single
  words with a number, at most 1,000, never the order they came in or the text
  around them. Only words already in the shipped list or the personal
  dictionary are counted, never an unknown one, a swear word or a slur, and
  nothing before a full stop, which could be part of an address. The
  same "Learn my typing fixes" switch, field rules (nothing in passwords,
  incognito tabs or fields that look secret) and "Forget learned fixes" apply,
  and the counts are not in a settings backup. Its inline autofill chips (one-time codes,
  saved logins) are drawn by the user's autofill service; VocaPhone does not
  read their contents.
- **Words never suggested.** Slurs are never suggested, completed, predicted,
  swiped or autocorrected to; swear words only with Suggest swear words on (off
  by default). The list is `assets/keyboard/never-suggest.tsv` (LDNOOBW, CC BY
  4.0, as curated by Hex) and is matched on the device.
- **Diagnostics.** No typed character, candidate, or learned word is written to
  the diagnostic log or included in an export. The log's vocabulary is a closed
  set of state and lifecycle events with no free-text field, and a test asserts
  an export contains none of it.
- **Swipe typing** matches the traced path against the same on-phone word list
  and reads nothing from the field. **Emoji** search runs against a shipped CLDR
  annotation catalog; recents are stored in the App Group.
- **Transcript retention** is the user's choice — keep everything, 30 days, or
  7 days — under Settings → Privacy and permissions, alongside a way to delete
  any single transcript or all of them. Deleting all waits until a current
  dictation has finished, so live words cannot be rewritten during removal.
  If a requested deletion cannot finish,
  the app reports the error so remaining files can be retried. Automatic
  retention cleanup records a redacted diagnostic on failure and retries during
  later housekeeping. It also removes old preview sidecars left without a
  session record by an earlier interruption or app version.

## Android keyboard

The Android IME inserts through `InputConnection`. When inserting a finished
dictation, it reads the text either side of the cursor or selected range once,
just before the insertion, to add spacing between adjacent words and to fit the
dictation to the sentence it lands in (Insertion fit, below): at most
**200 characters before** (`getTextBeforeCursor(200)`) and **8 characters
after** (`getTextAfterCursor(8)`), never the selected text. The read runs on a
background thread and is given 300 ms; the text is used only if the field, the
cursor and the selection are still the same when it arrives. A field that is
late, refuses, has changed, or may not be read gets the old read of one
character either side instead. The
wider read is made only where `ImeInputPolicy.allowsContextRead` allows it:
never in a password or PIN field, a field that asked keyboards not to learn
(`IME_FLAG_NO_PERSONALIZED_LEARNING`: incognito tabs, private messaging), or a
field whose hint or id names a secret (one-time codes, card numbers, recovery
phrases). It also needs **Use nearby text** on: with it off, the keyboard
reads one character either side and the dictation goes in as a new sentence
(only a one-line field's own rule, which reads nothing, still applies). It is
made only for a dictation inserted by the keyboard, and not for Raw. That context stays in memory for the one insertion, is never logged
or stored, and is not sent to the gateway. With Suggestions enabled, the
keyboard may call `getTextBeforeCursor(32)`
and `getTextAfterCursor(32)` in non-password fields so next-word guesses and
corrections have a token. That window stays in memory, is never logged, and is
not sent to the gateway. With Check grammar on, the keyboard also reads up to
600 characters before the cursor once the user pauses, and checks the last
sentence or two of it with the on-device grammar model in the same process;
that text is never logged, stored or sent anywhere. When a dictation starts
from the keyboard, with Use nearby text on, it reads up to 1,000 characters
either side of the cursor once, off the main thread, and keeps only the names
and identifiers in it for that dictation; see
[Text around the cursor](#text-around-the-cursor-use-nearby-text-for-spelling).
With Learn from my corrections on, the 32-character read is widened for up to
20 seconds after a keyboard dictation so the user's spelling fixes in it can be
learned (see Learning from corrections above); only the "heard → corrected"
pairs are kept. Swipe typing matches the
finger path against the same on-phone English word list and does not read the
field. Swipe and suggestions
are English only; the app does not download other keyboard language packs. The clipboard chip
(Android) and optional clipboard history read
clips only while the input view is showing; history stays on the phone. Neither
path is used to insert a transcript.

**Insertion fit** (both platforms) uses the text either side of the cursor at
insertion, and only that, to fit a dictation to the sentence it lands in: in
the middle of a sentence an everyday first word loses its capital ("I think
that works"), a full stop before text that goes on in lowercase is dropped,
and a one-line field such as a search box gets no line breaks. It runs on the
phone, in the process that inserts, on text already held for spacing; it adds
nothing to what is stored, logged or sent. When no context is available the
dictation goes in as a new sentence, as before.

Clipboard history (Android) keeps at most 20 unpinned clips, each for the
period chosen under Settings › Keyboard › Clipboard › Keep clips for: 1 hour
(the default), 1 day or 1 week from when it was copied. Expired clips are
hidden at once and deleted from the phone, with any cached image, the next
time the keyboard opens. A pinned clip is kept until it is unpinned or
deleted (up to 50 pins); Clear removes everything except pins. A clip is never
recorded or offered on the chip when the copying app marks it sensitive
(`ClipDescription.EXTRA_IS_SENSITIVE`, which password managers also set on
releases before Android 13), when the keyboard is in a password field, or when
the clip changed while a password field had the keyboard; for that last check
the keyboard remembers only the clip's timestamp and a hash of its text, in
memory, for the life of the process.

**Style per app (Android) and per field kind (iOS).** On Android a writing
style can be set for one app ("Casual in WhatsApp, Formal in Gmail"), from the
keyboard's Style panel ("Only in <app>") or Settings › Dictation. The keyboard
uses the package name Android already hands it in `EditorInfo` and looks up the
app's display name once, off the main thread; VocaPhoneX uses the package of the
focused field. The list of package names, app names and styles is kept only in
the app's private settings (`allowBackup` is off), and is never part of usage
reporting or the diagnostics export. The keyboard builds do not ask to
see installed apps for it: the `<queries>` launcher entry stays in the `x`
flavor only. iOS never tells a keyboard which app it is in, so the iOS keyboard
offers a style per kind of field instead (Send return key, search box, email or
link field), read from the field's own traits and stored as three App Group
preferences; nothing about the app is read or kept. With no override set, which
is the default, every dictation uses the global style as before.

## Android floating mic (VocaPhoneX, x flavor)

The `x` sideload build (VocaPhoneX) replaces the keyboard with a floating
bubble. It requests two extra system permissions the shipped builds never
need:

- **Display over other apps** (`SYSTEM_ALERT_WINDOW`), to draw the mic bubble.
- **Accessibility service**, which the OS grants after an explicit in-system
  opt-in. The service reads focus events to know when an editable field is
  active and performs `ACTION_SET_TEXT` to place the finished transcript.
  Field reads are the same kind of context the keyboard sees; they stay on
  the phone, are never logged, and are not sent to the gateway. Insertion fit
  uses the text the service already reads to splice the transcript in (at most
  200 characters before the cursor and 8 after it); nothing more is read for it. Password and
  other sensitive fields are excluded the same way. By default the bubble
  appears only in an allowlist of messaging apps (plus the phone's default SMS
  app), which the user edits under Settings → Floating mic; anyone who set the
  bubble up before the allowlist keeps "every eligible field", with its list of
  excluded apps. Both lists are package names kept in the app's settings on the
  phone and are never reported.

Because insertion is `ACTION_SET_TEXT`, the transcript lands atomically and
does not go through any keyboard's composing state or clipboard. After the
write the service reads the field once or twice more, only to confirm the
transcript is in it; nothing from that read is kept. When it cannot confirm
it, the bubble offers **Copy**: the transcript goes on the clipboard only if
you tap it, and is never pasted for you.

## Android recording notification: Copy last

While a dictation runs, its notification offers **Copy last**. Tapping it puts
the newest transcript already in History on the clipboard, and nothing else:
it never reads the clipboard, never pastes, and does nothing without the tap.
Android 13 and later show their own confirmation of the copy.

## Usage statistics (Android)

Settings → Stats counts how much you have dictated. It is counts only: six
numbers — total words, transcriptions, recorded audio, the current and best day
streak, and the day of the most recent dictation — plus a word total for each of
the **seven most recent days** that have one. No transcript text and no audio.

They are written to an app-private DataStore file of their own, separate from the
file holding settings and the gateway token, so a damaged statistics file costs
counters rather than a working setup. `allowBackup="false"` applies to the whole
app, so they are not carried off the phone by Android backup or device transfer,
and the settings file a user can export leaves them out too
(see [Exporting and importing settings](#exporting-and-importing-settings)).
Nothing here is transmitted: no usage-reporting event carries any of it, and it
is absent from the diagnostics export, which stays a closed vocabulary of state
and lifecycle events.

**They deliberately outlive transcripts.** Deleting your history — one dictation
or all of it — does not reduce these counters, because they are the record of how
much you dictated rather than of what you said. The delete-all confirmation says
so. **Settings → Stats → Reset statistics** erases them, permanently and without
touching your transcripts, and uninstalling the app removes them with everything
else.

Only the seven displayed days are retained, so there is no longer-term history of
which days you dictated on. The streak counters are the exception, and they are
two integers rather than a diary.

## Per-device tokens

`VOCAGATEWAY_TOKEN` (or its token file) remains a permanent bootstrap credential
that always authenticates and cannot be revoked through the API — whoever
controls that file or environment variable can already read or rotate it
directly. The WebUI Settings tab and the Overview pairing card can both create
named, independently revocable tokens for specific devices. Only a SHA-256
digest of each is persisted (`app/tokens.py`); the plaintext is shown once, at
creation. Creating a device token from the pairing card immediately shows a QR
for it, so a new phone can scan its own credential instead of the shared
bootstrap token. The plaintext also stays cached in memory (never written to
disk) for the rest of that gateway process, so the pairing card's token
dropdown can still regenerate that same device's QR at a different address
without creating a duplicate token; a restart, or revoking the token, clears
it from that cache.

A gateway restart (a routine deploy/update, for example) never affects an
already-paired device: its token is validated by hash and keeps authenticating
exactly as before. The in-memory cache only controls whether *this session*
can redisplay that secret as a QR — losing it after a restart is expected and
harmless. Rotating a token (giving it a fresh secret so its QR can be shown
again) is the one action that actually breaks that device's existing pairing,
so treat it as opt-in, not routine maintenance. Revoking a device token
immediately rejects further requests carrying it without affecting the
bootstrap token or any other paired device.

## Stats sharing

Usage statistics remain on the phone unless the user explicitly taps a sharing
action on the Stats page. VocaPhone then creates a share card from the aggregate
counters. The X action places that image on the device clipboard and opens X's
composer with a prefilled post. The Share action hands the card and post text to
the system share sheet, where the user picks the destination app, and also
places the post text on the device clipboard. This is a user-directed share to
the chosen app; it is not telemetry and does not include recordings,
transcripts, gateway credentials, or audio.

## Usage reporting

**Off until the user turns it on.** Guided setup asks once, at the end, after a
working transcript rather than before; Settings can change the answer at any
time. Nothing is queued while the switch is off — not queued-and-discarded, so
turning it on later cannot deliver a backlog.

It reports to a self-hosted [Aptabase](https://github.com/aptabase/aptabase)
instance (AGPL-3.0) that VocaHQ runs at `telemetry.vocahq.com`. No third-party
analytics service is in the path, and no analytics SDK is linked into either
binary: the sender is about a hundred lines against Aptabase's documented ingest
API, in `android/…/telemetry/` and `ios/VocaPhoneApp/Telemetry/`.

### There is no identifier

Aptabase derives its anonymous user server-side from the request's IP address,
the User-Agent, and a per-app salt that is **discarded every 24 hours**. Nothing
identifying is stored on the phone — no install ID, no IDFV, no `ANDROID_ID`, no
advertising ID — and because the salt is thrown away, the same device on two
different days produces two unrelated hashes that nobody, including whoever
holds root on the server, can join back together.

That is why there is no "reset my reporting ID" button: there is no ID to reset.
The only client-side identifier is an in-memory session number that rotates after
an hour of inactivity and is never written to disk.

The consequence, stated plainly: there are no retention curves and no multi-day
funnels. The setup funnel is reconstructed from ratios of once-ever counters
(`first_dictation_ever` over `app_first_open`) rather than by following anyone.

### What is sent

A closed vocabulary, enforced by the type system rather than by review. Neither
platform's telemetry API has a parameter that accepts a string, so a call site
cannot pass a transcript, a URL or a token even by mistake; tests on both sides
fail the build if that stops being true. The model identifier is the one value
that begins life as a string, and both platforms pin it against the shipped
catalog before it can reach the network.

- Which setup step was reached, and whether setup finished
- Which transcription source was selected — on-device or gateway, never which
  gateway
- Which shipped on-device model was downloaded, and whether it completed
- Which shipped on-device model actually transcribed a dictation, and at which
  of the three accuracy settings. A gateway dictation reports `gateway` for
  both, because the gateway decides its own model and decoding and is never
  asked; anything outside the shipped catalog reports `unknown` rather than the
  value it was given
- Whether a dictation succeeded or failed, at which stage, and for what reason,
  drawn from a fixed list of causes
- Recording length **bucketed** (`<10s`, `10–30s`, `30–60s`, `60s+`), never exact
- App version, OS **major** version only, language subtag only (`en`, not
  `en-IN`), and whether it is a debug build

### What is never sent

Transcripts, audio, typed text, or any character count. The gateway's URL,
hostname, IP or bearer token. Model file paths. Device model, exact OS build,
region or timezone. Free text of any kind.

**Device model is deliberately absent**, unlike Aptabase's own SDKs, which send
it. Play Console and App Store Connect already report the device distribution for
every install, and model plus exact OS build plus locale is a usable fingerprint
at beta population sizes — which would undo most of what the daily salt rotation
achieves. Omitting it is the main reason the sender is hand-rolled.

**The model identifier is the one value with real cardinality**, and it is worth
being straight about that. The catalog is dozens of entries rather than the two
a source selection has, and several models are language-locked, so reporting one
softly implies what language somebody speaks. Two things keep this from mattering
much: the language subtag is already sent and says the same thing more directly,
and Aptabase's daily salt rotation means today's events cannot be joined to
tomorrow's whatever they contain. It is a real widening of the payload, not a
neutral one, and the honest summary is that it buys the ability to tell whether a
performance fix landed at the cost of a value that is not quite as inert as a
bucketed duration.

### Where it does not run

- **The iOS keyboard extension reports nothing and cannot.** The whole
  `VocaPhoneApp/Telemetry` directory is compiled into the containing app only,
  so the keyboard binary has no reporting code in it and its
  `PrivacyInfo.xcprivacy` keeps an empty `NSPrivacyCollectedDataTypes`. The
  Android IME holds the same line for parity.
- **The F-Droid flavour cannot report.** `BuildConfig.TELEMETRY` is a constant
  `false` there, so R8 strips the sender, the host, the app key and every
  control that could switch reporting on. Scanning the release APK's dex finds
  no host, no ingest path, no credential header and no switch; what remains is
  an unreachable queue wired to a no-op sink.
- **Debug and source builds never transmit**, whatever the default says.

### Checking it rather than trusting it

Settings → Privacy → Usage reporting → "See exactly what's sent" renders the literal JSON
that the next flush would POST, `systemProps` included — not a summary of it. If
a field is ever added to the payload, it appears on that screen without anyone
having to remember to describe it.

The same screen shows content-free delivery counters — how many events were
recorded, how many were sent, and what the last attempt did. They carry counts
and an outcome, never an event name or a property value. They exist because the
delivery path swallows every failure by design, which is right in production and
leaves nobody — user or developer — able to tell "delivered" from "never
recorded" when something looks wrong.

Note what that line does **not** claim. Aptabase's ingest answers `200` to any
well-formed batch, including one carrying an unknown app key, so a successful
send means the server accepted the request and not that it stored anything. The
dashboard is the only authority on that, and the wording on screen says so.

Turning reporting off sends one final `telemetry_disabled` event before the
switch takes effect, then discards the queue. That is stated next to the switch:
an opt-out event discovered by packet capture would be worse than not knowing the
opt-out rate.

### On the server

By design: the reverse proxy passes the client address because Aptabase needs it
to compute the daily rotating hash, the ingest path's access logs do not retain
it, and events age out on a ClickHouse TTL.

By design is not the same as verified, and the difference is the entire reason
this backend is self-hosted. These are claims about infrastructure rather than
about code in this repository, so no amount of reading this tree establishes
them — and a claim nobody has checked is exactly the vendor promise self-hosting
was meant to replace. Each is listed below with what would establish it and
whether that has been done. The table is meant to be uncomfortable to read while
it still says "not yet verified".

| Claim | What establishes it | Status |
| --- | --- | --- |
| Aptabase receives the client address but persists no raw IP | Inspect the ClickHouse events schema and a sample row; confirm no column holds an address | Not yet verified |
| The ingest path's access logs do not record addresses | Read the proxy configuration for the ingest location | Not yet verified |
| Events age out on a ClickHouse TTL | Read the `TTL` clause off the events table. The intended retention is 180 days | Not yet verified |
| The ingest path is rate limited | Read the proxy configuration | Not in place yet |

`telemetry/README.md` carries the exact commands for each row. When one is done,
replace its status with the date it was checked — a date is the only form of
this claim that means anything.

The ingest key compiled into the apps (`A-SH-…`) is deliberately not a secret.
It can append events and nothing else — it cannot read the dashboard, change an
app, or reach any other endpoint — and it ships inside every binary, so it is
extractable from any store download. Keeping it out of the repository would hide
it from contributors and from nobody else. The exposure it does create is
someone posting junk events to skew the beta numbers, which is a data-quality
problem rather than a privacy one. The answer to it is rate limiting the ingest
path at the proxy, which is not in place yet, and rotating the key if it is ever
abused. It is unrelated
to the gateway bearer token, which is a real secret and lives in the iOS
Keychain and the Android Keystore.

## Usage statistics (iOS)

Counters for the Stats screen in Settings: total words, total dictations, total
recorded seconds, a current and best streak, and words, sessions, and recorded
time for each of the last seven active days. The screen fills quiet dates into
its seven-calendar-day chart without storing additional events.

- **Counts, not words.** No transcript text and no audio is stored. A dictation
  contributes a number, and the number cannot be turned back into what was said.
- **Never leaves the device.** Nothing here is sent to a gateway, reported as
  telemetry, or included in the diagnostics export.
- **Written where the dictation lands.** The keyboard extension appends one
  small file per inserted dictation to the App Group; the app folds those into a
  summary when it is opened. The summary keeps the random IDs of up to about
  200 recent dictations, so that none is counted twice.
- **Outside transcript retention, deliberately.** The files live in `usage/`,
  beside `sessions/` rather than inside it, so deleting your transcripts — or
  running a 7- or 30-day retention setting — keeps your lifetime totals. The
  reverse also holds: resetting statistics does not touch your transcripts.
- **Reset at any time**, from the Stats screen. This deletes the summary and any
  pending events permanently.

Only dictations that were actually inserted are counted. A transcript that is
produced and then abandoned never becomes a statistic.

## Exporting and importing settings

Settings › Export and Import (iOS) and Settings › Export and import (Android)
write one JSON file the user can open on a new phone or after reinstalling,
on either platform. The format is in
[settings-backup.md](settings-backup.md).

- **Where it goes.** Only where the user chooses: Android's system file picker
  (Storage Access Framework, `CreateDocument` / `OpenDocument`) and iOS's
  `fileExporter` / `fileImporter`. The app writes no copy of its own, keeps
  none, uses no network for it, and asks for no storage permission: the picker
  grants access to the one file chosen. Where the file ends up next (a cloud
  drive, a message, a USB stick) is the user's decision, and it is not
  encrypted, so it should be treated like any personal note.
- **What it holds.** Custom words, the personal dictionary (Android) or learned
  words (iOS), blocked suggestions, learned typing fixes as (typed, fixed)
  pairs, replacements, snippets, the id of the selected voice model, and the
  dictation and keyboard settings listed in the format document.
- **What it never holds.** The gateway address, its bearer token or anything
  the gateway reported; transcripts, History or recordings; the clipboard
  history; usage statistics, telemetry consent or diagnostics; onboarding
  state; the microphone choice; and the voice model files themselves. A test
  on each platform fails if an export ever carries a gateway address.
- **Importing.** The file is checked before anything changes: it must say it is
  a VocaPhone settings file, with a schema version this app understands, and
  is capped at 2 MB. Import merges: words, replacements, snippets and typing
  fixes are added and nothing on the phone is removed; each setting the file
  names replaces the phone's, and settings or keys the app does not know are
  ignored. A voice model named in the file is selected but not downloaded; the
  page says which model to download. A file from a phone that used a gateway
  leaves the voice model alone, and the user sets the gateway up again.

## Diagnostics export

The authenticated WebUI Settings tab and `uv run vocaphone-diagnostics` can export a
redacted snapshot for a bug report: version, engine/model status, hardware and
dependency detection, setup checklist, in-memory operational counters, and
persistent configuration. Filesystem paths under the operator's home directory are
rewritten to `~`. It never includes the bearer token, recording audio, transcript
text, or session identifiers — see `app/diagnostics.py`.

## Remaining threats before distribution

- Review model and FFmpeg supply-chain provenance.
- Add dependency vulnerability and secret scanning in CI.
- Confirm tailnet ACLs restrict gateway access to the user's devices.
- Revisit transcript retention and lock-screen exposure with the user.
