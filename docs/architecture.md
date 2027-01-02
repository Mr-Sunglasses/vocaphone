# Architecture

## Component boundary

```text
target app text field
  ↕ UITextDocumentProxy
vocaphone keyboard extension
  ↕ atomic App Group JSON + revision numbers
vocaphone containing app
  ↕ bearer-authenticated HTTP/HTTPS through LAN, VPN, or reverse proxy
FastAPI gateway (VocaHQ/vocagateway submodule at gateway/)
  on macOS or Linux (native or multi-architecture container)
  → bounded temporary audio → FFmpeg mono 16 kHz WAV
  → TranscriptionEngine adapter → VocaMac, Handy, MLX Audio, WhisperKit,
                                  sherpa-onnx, faster-whisper, Moonshine,
                                  or whisper.cpp
```

On the gateway route the keyboard can also record a dictation itself and talk
to the gateway directly; see [Keyboard recording](#keyboard-recording-ios).

The gateway implementation and its ops docs live in
[vocagateway](https://github.com/VocaHQ/vocagateway); this repository vendors a
pinned revision under `gateway/`.

The App Group record is the source of truth. Polling is a wake-up strategy, not
the data store. Audio references are opaque filenames; tokens, transcripts, and
absolute paths are never written to ordinary logs.

Every record write takes a short advisory lock beside the sessions directory and
moves the stored revision forward, even when the writer's copy is stale. The
containing app writes after an await — the microphone warming, a socket, a
model — so its writes are conditional: it re-reads the record and writes only if
the session has not ended, with a compare-and-swap against that revision. A
Cancel or expiry the keyboard wrote during the wait therefore stands, and the
app stops the capture it started instead of flipping the session back to
recording. The lock is never held across an await, and a lock that cannot be
taken within half a second is skipped rather than waited on.

### When iOS ends vocaphone mid-dictation

While the app records or transcribes a session it touches
`sessions/<session>.alive` every two seconds, from a queue of its own, so a
busy main actor, a slow model load or a long decode does not stop it. The file
is empty, and saving the session in a state nobody works in deletes it.

A visible keyboard showing an app session in `recording`, `finalizing`,
`uploading` or `transcribing` treats the app as gone when the last beat is more
than 30 seconds old **and** stays the last for six more seconds of watching
(`AppSessionWatch`; the second look covers a phone that has just woken, and
starts over when the keyboard goes away). It then
moves the session, with a compare-and-swap, to a recoverable failure, so the
keys come back with Retry above them. With no audio on disk the session
expires instead. With no heartbeat file there is no evidence, and
`SessionExpiryPolicy` decides as before. A session with a live heartbeat is not
expired, but an app that has been in one state for 12 minutes of recording, or
30 of anything else, counts as hung and is treated as gone. A relaunched app
does the same at once for a session it is not working on
(`AbandonedSession.isLeftover`), except an `uploading` one with a recent
`SessionRecord.retryRequestedAt`: the Retry it was opened for. The app clears
that mark as it takes the Retry up.

Each takeover raises `SessionRecord.recoveryCount`. An app that was only
suspended compares it with the number it started from (`SessionClaim`): its
writes are refused even after Retry has put the state back to `uploading`, and
it stops quietly, closing the recording and keeping it.

### When two dictations meet

The app has one recorder, one gateway stream, one early decoder and one session
on screen. `DictationDesk` decides who has them, and every caller asks it:

| The other session is | a Retry | a new recording | what becomes of the other |
| --- | --- | --- | --- |
| starting | refused | refused | nothing |
| recording | refused | refused | nothing |
| stopping, uploading, transcribing | refused | starts, and takes the capture | goes on from its own file; back to Retry if it is still going when the new one is transcribed |
| ready, failed or ended | starts | starts | nothing |

- A refused Retry writes nothing. The keyboard waiting for it offers it again.
- `StreamingAudioBridge` knows whose words it carries and answers nobody else,
  and a pipeline deletes only its own session's recording
  (`DictationDesk.mayDelete`). So a WAV goes only once a transcript of that WAV
  is saved, or it is found to hold no speech.
- The time limit, Finish and Cancel act on the session at work, and a keyboard
  that opens adopts a running recording over anything written since
  (`AbandonedSession.sessionToAdopt`). A microphone test is passed over.
- Each session has its own heartbeat, its own account of what its recording
  lost (`CaptureOutcome`, taken as the recorder stops) and its own say in the
  status line (`StatusLine`), so a newer one starting, ending or being
  cancelled changes none of them.
- A request from Siri or the Action button has no link. vocaphone looks for it
  as it comes to the front, before the session at work
  (`DictationDesk.requestToStart`).
- A recording its keyboard has ended is stopped before a new one starts, and
  again if that start comes to nothing (`DictationDesk.endOfRecording`).
  Until the recorder stops, every signal and poll asks the same, whichever
  session is on screen. A cancelled or expired one goes with its audio, one that
  Retry can use keeps it.

`AVAudioFile` writes a WAV's sizes only on closing, so a killed process leaves
a file that reads as empty although the samples are there. `RecordingWAV`
fills the sizes in before a Retry reads the file, in the app and the keyboard.
If it cannot, the file is not transcribed, since it would pass for silence and
be deleted: the session stays a Retry.

`SessionRecord.processingLocation` is optional and additive. It is how the
keyboard and the Live Activity name the place transcription is happening without
asking the app, and its absence is a real state — a record written before the
field existed, or a session interrupted before the app claimed it. Every reader
answers that with neutral wording ("Transcribing") rather than guessing a route,
and version-1 records without the field continue to decode unchanged. Nothing on
the gateway wire format changed.

`SessionRecord.targetFingerprint` and `SessionRecord.insertionInterrupted` are
optional and additive in the same way; records without them decode unchanged
and keep the earlier behaviour. The keyboard writes `targetFingerprint` when it
creates a session: the first 64 bits of a SHA-256 over the session ID and the
text within 24 characters either side of the cursor. Only the hash is stored,
never the text, and the session ID salt keeps equal text in two sessions from
producing equal values. A keyboard that adopts the session in a later
appearance — after an app switch or an extension relaunch, where document
identifiers are reissued and cannot be compared — computes the same value for
the field it is in. A mismatch parks the transcript as `targetContextChanged`
("Insert here") instead of inserting it automatically, so a dictation
started in one app does not land in another. A field iOS has not answered for
yet is not evidence either way: the transcript waits behind Insert. Two fields
with the same text around the cursor, such as two empty fields, are
indistinguishable, and the transcript follows the cursor there as it did
before. `insertionInterrupted` is described under step 9.

Only recording and the wait for its transcript (`launchingApp` through
`transcribing`) take the keys away. A transcript waiting for a tap, a changed
field and every failure are drawn in the status bar above the keys, because a
session is adopted by every keyboard appearance in every app. Dismissing a
waiting transcript cancels the session; the transcript stays in Transcripts
like any other. Failures use a short keyboard line keyed by `SessionFailure.code`
(`DictationFailure`); the app's full message stays in the app.

Two App Group values support that. The app writes
`localTranscriptionSelectedModelUnavailable` whenever it re-reads setup, so
Dictate can say "Voice model needed" before creating a session it could only
fail. The keyboard writes `keyboardAcknowledgedEndedSession`, a session ID and
nothing else, once it has reported a session that ended without being asked
to — the microphone would not start, a hand-off timed out, no speech was
heard — so that a fresh extension instance reports it once and the next does
not repeat it. An empty transcript, on device or `empty_transcript` /
`silent_audio` from the gateway, ends the session as
`transcriptionFailedPermanent` with code `no_speech` and its audio is deleted:
retrying the same audio cannot change the answer.

The keyboard's language switch (`FavouriteLanguages`, both platforms) uses
the same split. Voice model's "Keyboard languages" stores two or three
`language:model` pairs (`favouriteDictationLanguages` in the App Group;
`favourite_languages` in Android's DataStore). Once there are two, the idle
strip shows the current language code beside the mic, and a tap writes the
next pair's language and model together. On iOS the app also writes
`downloadedLocalModelIDs` whenever it re-reads setup, because the keyboard
cannot see model files; a favourite whose model is not on the phone opens
Voice model (`vocaphone://voice-model`) instead of switching. The keyboard
never loads a model: the app reads the new language and model when it next
records. Nothing here is sent anywhere.

The Live Activity's Cancel is a `LiveActivityIntent` that writes `canceled`
to the shared record, the same way Finish writes `finalizing`; the app tears
down through the shared-state signal exactly as for the keyboard's Cancel.

## Recorded request flow

### Gateway work during recording (Android)

On a gateway route, Android keeps writing the authoritative mono 16 kHz PCM16
WAV while a separate IO consumer sends captured frames. A recently checked
batch-only model skips WebSocket negotiation; otherwise the authenticated
socket negotiates incremental transcription. Unsupported or failed negotiation
opens a streamed HTTP PUT to the existing session audio endpoint after readiness
and session creation, while capture continues.

The HTTP body uses unknown-size RIFF/data fields and closes at Finish. The
client requests `?finish=true` so a supporting gateway normalizes the actual
bytes through EOF and returns the batch transcript in the upload response,
removing the separate Finish round trip. An older gateway returns `uploaded`;
the client then calls `/finish` once without replaying the audio. This overlaps
upload with speech for Whisper. A 64 KiB pipe and the existing 96-frame capture queue
(roughly ten seconds) bound transport memory. A stalled writer fails within
eight seconds; dropped frames, an incomplete handshake, or a failed transport
use the complete local file. Cancel stops the dictation's upload child and
aborts the HTTP/socket request. On-device dictation opens no audio transport.
Cancelling it during transcription asks whisper.cpp to abort at its next
encoder or decoder step and deletes the recording, as a cancel while listening
does; it is not recorded as a failure or kept for Retry. Cancelling a Retry
leaves the recording history already holds.

Completed-file uploads and retries encode the capture WAV to temporary mono
16 kHz AAC/M4A at 48 kbps with Android's MediaCodec and MediaMuxer on an IO
worker. The encoder drains its end-of-stream packets before the file is used.
Only a smaller, nonempty copy is uploaded with `audio/mp4`; unsupported WAVs,
unavailable codecs, disk errors, or container overhead retain the original
upload. Temporary copies live in the app's private cache and are removed after
success, failure, or cancellation. The recoverable WAV is deleted only after
the existing successful transcript flow.

A dictation stops by itself at the length chosen under Settings › Dictation ›
Maximum recording length (1, 2, 5 or 10 minutes; 5 by default), counted from
"Listening". On a gateway route the stop is the shorter of that and the
`maximum_duration_seconds` the gateway reported in `/health`, persisted at each
connection test and assumed to be 120 s when the gateway does not report it.
The gateway limit is reduced by one second because the WAV starts when the
microphone opens, before the start cue ends, and the gateway tolerates only a
quarter of a second over its limit. Ten minutes is the longest option because
it is what the buffers are sized for: the Sherpa incremental frame queue, the
streamed upload's call deadline, and the 19.2 MB of PCM16 it produces, which
stays under the gateway's 25 MiB upload limit. A one-minute warning is shown in
the bubble, the Dictate screen and the notification only when the limit is
over two minutes.

The client switches from Uploading to Transcribing when the last body bytes
are sent, before the gateway's response arrives. Upload-completed and
transcription-started diagnostics use that same boundary.

Complete-file fallback and retry uploads request the same combined finalization
and accept the older response too. The HTTP response timeout includes the normal
upload and transcription budgets; the live call deadline also covers the full
capture window plus those budgets. Bounded buffering and eight-second write
deadlines still apply.

On-device WhisperKit transcription uses sequential VAD windows of at most
30 seconds. VocaPhone propagates a failed window rather than accepting a partial
transcript; the existing failure state retains the recording for retry. See
[the model review](local-model-review.md) for the pinned-runtime behavior and
verification limits.

**TinyASR.** It is in the catalog as a sherpa family, because the windows,
pauses, overlaps and recovery around its decode are the same, but the decode
itself is Telegram's own Rust library, built from `native/tinyasr` into both
apps (`TinyAsrEngine.kt` through a JNI bridge, `TinyAsrEngine.swift` through the
C header). Each decode is given the languages the user may be speaking
(`candidateLanguages`): the one they picked, or on Automatic those of the phone,
its keyboards and vocaphone's own layouts that the model has. The shared layer
splits the audio at pauses, hears each stretch's language among them, and
decodes it in that one. All of it runs on the phone. Its model files are
downloaded as gzips from the pinned Hugging Face revision, checked, unpacked and
checked again. The `fdroid` flavor does not build it, and the iOS keyboard does
not link it.

**Window seams.** The sherpa families decode a recording longer than twelve
seconds in windows of ten to fourteen seconds (`SherpaLongAudio`, both
platforms), cut where a 300 ms quiet run is found or, failing that, at ten
seconds. Both sides of a cut are decoded as if they were the whole recording,
so a cut made inside running speech used to come back as "…move the meeting.
To Friday." The chunker now reports, for every cut, whether it was made in
speech: no quiet run was found and the audio at the cut is not at least 10 dB
quieter than the second around it (`SeamRepair.isPause`). A pause the speech
detector heard, and a found quiet run, are never cuts in speech, and neither
is the end of the recording. The transcript merger mends a cut in speech
after it removes the repeated overlap words (`SeamRepair.mend`): when the
right side opens with a capitalized continuation word ("and", "the", "to",
"was" and so on, VocaMac's list) and the left ends in a plain full stop, a
letter, a digit or a comma, the stop goes and the word is lowercased. Never a
"?" or "!", an ellipsis, the dot of an abbreviation or initialism ("etc.",
"U.S."), "I", a name, or a fully capitalized word, and only for text
`TranscriptRepair.isEnglish` accepts as English with the language the engine
reported (SenseVoice) or Automatic, so short or non-English text is joined as
it decoded. The midpoint of the empty-window recovery split is treated as a
cut too. Shared fixtures: `assets/dictation/seams.json`.

On iOS the same mend applies between WhisperKit's thirty-second windows
(`WhisperTranscription.mendSeam`), whose `VADAudioChunker` cuts in the middle
of the longest quiet run in each window's second half and only with no quiet
frame there at all cuts blind at thirty seconds. Only a cut the 10 dB probe
does not call a pause is mended, and the results are replaced rather than
changed, because the same objects sit in the window cache. Android passes the
whole recording to whisper.cpp in one call: its own seek loop starts each
thirty-second window at the last timestamp Whisper decoded, so there is no cut
the app makes or knows about, and nothing to mend. With Transcribe while
recording on, Android cuts a long dictation into chunks itself, but only inside
a pause the speech detector heard (below), so there is nothing to mend there
either.

### On-device work during the recording (iOS)

An on-device dictation does most of its decoding before Finish. While the
microphone is open, the app streams the capture, in memory, to a per-dictation
session for the selected engine (`SherpaIncrementalSession` or
`WhisperIncrementalSession`):

- **The model loads when recording starts**, for Whisper as it always has for
  sherpa, so a cold load overlaps the speech instead of following it.
- **A voice activity detector marks the pauses.** Silero VAD (MIT, 644 KB,
  `assets/vad/silero_vad.onnx`, shared with Android) runs through the sherpa-onnx
  runtime the app already links. It ships in the app bundle, so it works with
  every downloaded model, and it runs on the capture in memory only.
- **Each pause starts an early decode** of everything not yet committed, up to
  0.4 s after the last word. Whisper's decoded windows go into a per-dictation
  cache keyed by their place in the recording, their language and the levelling
  gain; sherpa keeps the one result.
- **At Finish, the trailing pause is trimmed**, but only where the detector
  heard no speech *and* nothing in it rises above the room's own noise floor for
  150 ms or more, so a quiet last word the detector missed is kept. A detector
  that heard no speech at all trims nothing. When nothing was said
  after the last early decode, the trimmed recording is exactly the audio that
  decode read, and its result is used as is: Finish decodes nothing. Anything
  else decodes again, so the early decode can make a dictation faster, never
  different.

Each early decode is also a preview. With Show words while speaking on (off by
default), the app writes the text decoded so far to
`<session>.live` beside the session record — kept apart from the record, like
the meter, so a stale write from the app cannot overwrite the keyboard's Finish
or Cancel — and the keyboard shows the latest words under the waveform while
recording. Saving the record in any state but `recording` deletes the file.

The WAV file is still written and stays authoritative: if the capture queue
refused a chunk, the finish path decodes the file as before. Retries of a
preserved recording also decode the file. `localTranscriptionTimed` in the
diagnostics export records the wait, whether it was decoded early, and how much
was trimmed.

### On-device work during the recording (Android)

Android has always decoded sherpa dictations in windows during the recording
(`SherpaIncrementalSession`: twelve-second windows, and a split at any pause
the level test finds after the first three seconds). Whisper was decoded whole
after Stop. **Transcribe while recording** (Settings › Recording, shown with an
on-device model in the `full` and `x` builds) adds what iOS does. Until the user
chooses, `transcribesWhileRecordingByDefault` decides: on for Whisper Tiny and
Base on a phone with 8 GB of RAM and four cores at 2.2 GHz or more, and for
Whisper Small if it also declares media performance class 31; off for
everything else, for Accurate, and for a translation. That is a capacity
estimate and has not been measured on phones:

- **Silero VAD** (`SileroSpeechDetector`, the same `assets/vad/silero_vad.onnx`,
  merged into the `full` and `x` APKs only) runs through the sherpa-onnx JNI
  those flavors already ship (`com.k2fsa.sherpa.onnx.Vad`, copied verbatim
  from sherpa-onnx v2.0.4 like the other bindings). Bundled rather than
  downloaded: it is small, MIT, and every model needs it, Whisper included.
  It is pinned by size and SHA-256 to the sherpa-onnx `asr-models` release
  asset (`SileroSpeechDetector.SHA256`, checked by `SpeechActivityTest`). The
  `fdroid` flavor has no sherpa-onnx, so no detector and no setting; it decodes
  as before.
- **Whisper decodes at each pause** (`WhisperIncrementalSession`): everything
  not yet committed, up to 0.4 s past the last word, levelled as the WAV path
  levels a whole recording. At Stop the recording is trimmed after its last
  word the same way (`SpeechActivity.trimmedEnd`, the iOS rule), and when
  nothing was said after the last pause, that decode is the answer: Stop
  decodes nothing. Once twenty seconds are waiting, the decode at the next
  pause is committed as a chunk and its audio let go, so a long dictation
  leaves only its last chunk for Stop. The app runs whisper.cpp with
  `no_context`, so its own thirty-second windows never carried text across
  either; a chunk is cut at a pause instead of wherever thirty seconds fell.
  Chunks after the first are decoded in the language the first was heard in, as
  whisper.cpp detects once per recording, and levelled with the running gain; a drift over
  6 dB, an empty chunk or a failed decode sends the dictation to the WAV.
- **Sherpa also splits at the pauses the detector hears**, where the level
  test finds none (a room loud enough to sit over its bar), and only where the
  audio at the cut is also 10 dB under the second around it
  (`SeamRepair.isPause`). The pause after the last word is left out of the
  last window.
- **A remainder that is only the pause after earlier speech** -- the seconds of
  room tone before a tap on Stop, after a chunk or window already took the
  last word -- is left out whole on the same level test, rather than levelled
  up and decoded on its own.
- **The hallucination guard** is wired for on-device Whisper, as on iOS (see
  Transcript post-processing).

Frames captured under the start cue reach the detector as silence and both
engines' decodes as audio (the WAV path keeps them too); the level is measured
after them. Sherpa never decodes a window in which only the cue is audible: a
lone chime reads as "Yeah". The WAV stays authoritative: a refused frame or an
unsafe result decodes it as before, and sherpa stops decoding at the first thing
that makes its result unsafe. If the WAV itself is cut short (full storage), a
session or gateway stream that heard everything is used instead; with neither,
the dictation fails with Retry for the part that was saved. Diagnostics add two content-free timing markers,
`local_early_decode_reused` and `local_trailing_pause_trimmed`.

### Loading and unloading the on-device model (Android)

A dictation loads the model it needs. To spare it that wait, the model is also
loaded ahead (`LocalModelManager.warmAhead`), on the on-device route only: when
the keyboard has been up for 0.4 s in a field that takes dictation (never a
password), when the Dictate screen resumes, and when a model is chosen.

- **Nothing is loaded ahead** when the phone is short of memory
  (`hasRoomToWarm`), or for a user who chose to unload Immediately or after 30
  seconds.
- **What allows it is asked twice** (`EngineOccupancy.loadAhead`): again under
  the engine lock right before the load, so one that waited cannot replace the
  engine of a dictation, or load what is no longer selected.
- **A model loaded ahead goes after five minutes** if no dictation uses it. The
  keyboard coming up again does not renew that; it can lengthen the hold after
  a dictation once.
- **The keyboard backs off** (`EngineResidency`): five minutes after Android
  took the memory back, and ten more minutes for each load in a row that no
  dictation used, up to an hour. A dictation clears the second.
- **After a dictation** the model stays for the "Keep model loaded" time: by
  default ten minutes with 8 GB of RAM or more, two on other phones. Weights
  cost memory, not CPU: no wake lock is held and the phone can sleep.
- **Releasing is one step** (`releaseAndForget`): a dictation that starts while
  the memory is being freed cannot leave the manager holding a freed engine.

1. The keyboard creates a UUID session and atomically writes `launchingApp`.
2. If a nonexpired Quick Dictation marker exists, the already-running app sees
   the request while its background input is active. Otherwise the keyboard
   opens `vocaphone://dictate?session=<uuid>` after a short fallback delay.
3. The app validates the session, claims it, and resolves which speech-to-text
   route the session will take — `onDevice` or `gateway` — writing that
   `processingLocation` into the record before any audio moves. It then switches
   its persistent audio input from discarding buffers to writing a WAV
   recording, and writes `recording` plus bounded meter updates. The audio graph
   is not rebuilt between dictations.
4. The user manually returns to the original app.
5. While recording on a gateway route, the app negotiates incremental decoding
   on the authenticated WebSocket, unless cached model capabilities rule it
   out. A ready streaming model receives float32 buffers. With a batch-only
   model or failed WebSocket negotiation, the app checks readiness, creates the
   idempotent session, and opens a streamed HTTP PUT to the existing audio
   endpoint. The body is a mono 16 kHz PCM16 WAV with unknown-size RIFF/data
   headers; EOF determines its actual length. URLSession's bound stream holds
   at most 64 KiB and the capture queue holds roughly five seconds. No audio
   transport opens on an on-device route.
6. Finish changes shared state to `finalizing`.
7. Finish closes capture, drains accepted chunks in order, and closes the upload.
   With `?finish=true`, a supporting gateway returns the completed batch
   transcript in that same response. Older gateways return `uploaded`, so the
   client calls `/finish` once without sending the audio again. Whisper receives most
   audio before Finish without needing incremental decoding. A dropped chunk,
   stalled writer, disconnect, unsupported proxy, or incomplete negotiation
   abandons this path and uses the complete local file instead.
   For this fallback, the iPhone encodes its mono 16 kHz WAV to a temporary
   48 kbps AAC/M4A on a worker task. It sends the smaller file with the matching
   content type; failed encoding or container overhead on a short recording
   falls back to WAV. The temporary copy is deleted after the upload attempt,
   while the session WAV remains available for retry. The gateway already
   accepts M4A and normalizes it through FFmpeg before inference.
   Complete-file fallback and retries request the same combined finalization.
   Upload progress switches the session and Live Activity to Transcribing when
   the body is fully sent, before waiting for the transcript. Diagnostics use
   that same boundary. Response timeouts allow both upload and transcription
   budgets, while the live request's total deadline also covers capture.
   Bounded buffering and the
   eight-second write deadline remain in place.
8. The app writes `readyToInsert` and deletes its audio only after success.
9. The keyboard verifies its session context, persists `inserting`, calls
   `insertText`, then persists `inserted` and `completed`. The text it inserts
   is fitted to the sentence at the cursor first (Insertion fit, under
   Transcript post-processing), from the `documentContextBeforeInput` /
   `documentContextAfterInput` window it already reads for spacing.

A recording finishes by itself at its length cap, exactly as if Finish had been
tapped. The cap is read when capture starts. On the on-device route it is the
user's **Maximum recording length** (Settings → Dictation: 1, 2, 5 or 10
minutes; 5 by default). On the gateway route it is the smaller of that and the
gateway's own limit, which `GET /health` reports as `maximum_duration_seconds`.
The app keeps the last value each gateway address reported, refreshed on every
health check and kept through a failed one. A gateway that has not reported a
limit is an older one and is treated as accepting 120 seconds, so it never
receives a recording it would refuse for its length. When the gateway's limit
is the shorter one, Settings says so under the choice. The keyboard's expiry
for a live recording covers the longest choice plus two minutes, because the
keyboard does not know which cap the app applied. The keyboard's recording
surface and the Live Activity (Lock Screen, and the compact Dynamic Island in
place of "REC") show the elapsed time with a system-ticked
`Text(timerInterval:)`; nothing counts down to the cap.

"Start dictation" from Shortcuts, Siri or the Action button writes the same
`launchingApp` record from inside the app, with `sourceDocumentID` set to
`shortcut` and `startedInContainingApp` set, so there is no swipe-back screen.
It gets a Live Activity like any other dictation. The keyboard adopts its
transcript in the next field it appears in but never inserts it automatically:
a session started with no field has no field to match, so it waits behind
Insert.

After Finish, the app can rearm a Quick Dictation window without
tearing down its `AVAudioEngine`. The window length is a preference — 10
minutes, 20 minutes, or "until I close vocaphone", which takes a short lease the
standby heartbeat keeps renewing so a killed process cannot leave a marker that
never expires. The same input tap writes buffers only while a dictation is
active and deliberately discards every standby buffer. The shared availability
file contains only activation and expiry timestamps. It is cleared before active
recording, on expiry, on audio failure, when the user turns the feature off, and
when the Live Activity's Pause button ends the current window. Pausing sets a
flag that the next foreground clears; only the Settings toggle is durable.
An audio interruption — a call, Siri — clears the window like any other audio
failure. When it ends with iOS's `shouldResume` option, the app re-arms the
window, in the background too, but only if standby or a dictation was running
when the interruption began; without `shouldResume` it stays off.
When the window will come back by itself, the Live Activity is kept through the
interruption and says "Waiting for the microphone" instead of ending: ActivityKit
starts a Live Activity only for an app in the foreground, so one ended during
the call could not be requested again when standby re-armed in the background,
and iOS showed its generic microphone in the Dynamic Island instead. Re-arming
takes the kept activity over; if standby does not come back, it ends then.

Persisting `inserting` before touching the document intentionally favors
avoiding duplicate text if the extension terminates at the worst moment. A
keyboard that later finds a record still `inserting`, more than two seconds old
and not its own, moves it back to `readyToInsert` with `insertionInterrupted`
set. That transcript is offered behind Insert and Cancel with "Insertion may
have been interrupted" and is never inserted automatically, since the text may
already be in the field. It is not parked by its target fingerprint either: the
interrupted insertion may itself have changed the text around the cursor, so
the warning takes precedence over "Insert here". `inserting` also expires after 30 seconds, and only
counts as having an active writer within that window, so delete, Delete all and
storage pruning can reclaim a record no keyboard came back for.

## Keyboard recording (iOS)

A keyboard extension may not open the microphone (`audiomxd` refuses a bundle
without the record-audio entitlement), but WebKit's media capture runs in its
own process under the containing app's permission. `KeyboardMicrophoneCapture`
loads a one-page `WKWebView` on a secure origin, calls `getUserMedia` with
echo cancellation, noise suppression and gain control off, and posts 16-bit
PCM chunks to Swift. `KeyboardRecordingFile` resamples them to mono 16 kHz and
writes a WAV to the App Group's `pending-audio`, named after the session.

`KeyboardDictation` transcribes what it records on the gateway, or with
Apple's speech recognition (below). It takes a Dictate tap for the gateway
when all of these hold:

- the gateway is the route (`LocalTranscriptionPreferences.enabled` is off);
- Quick Dictation is not standing by (its streaming path is faster);
- **Record in the keyboard** is on (`KeyboardGatewayAccess.enabled`);
- vocaphone already has microphone permission;
- the app has shared the gateway: `KeyboardGatewayAccess.baseURL` (mirrored by
  the app whenever it loads, saves or checks the gateway, cleared when the
  gateway or token goes away) and the token in the App Group keychain access
  group (`KeychainStore.loadSharedToken`). Older builds kept the token in the
  app's own access group; the app moves it on its next read.

Otherwise it takes it for Apple's speech recognition (iOS 26 and later) when
all of these hold:

- **Apple** is the speech-to-text source (`AppleSpeechRoute.isActive`, a
  third route stored beside `LocalTranscriptionPreferences.enabled`, which
  keeps the choice between the other two; off by default);
- Quick Dictation is not standing by (the app records then, and transcribes
  with Apple too), and vocaphone has microphone permission;
- the app has Apple's model for the dictation language. The app downloads it
  (`AppleSpeechModels`) when it becomes active or the language changes, and
  marks the language ready in the App Group (`AppleSpeechRoute.isReady`),
  which the keyboard reads at the tap: a language not marked ready (not
  downloaded yet, or one Apple lacks) opens vocaphone. Apple tracks
  reservations per process, so the keyboard then registers that model for
  itself (`KeyboardDictation.refreshAppleSpeech`, and at Finish if needed),
  which iOS serves from the copy on the iPhone; it never fetches one. Under
  Apple, the language list is Apple's own (`AppleSpeechRoute.languages`), not
  the gateway's;
- at least 12 MB of the keyboard's memory is free (`os_proc_available_memory`).
  The recording is read and converted for the analyzer a second at a time,
  so a long dictation never sits in memory whole.

Anything else opens vocaphone through the hand-off below, unchanged.
`AppleSpeechLanguage.resolve` picks the locale: vocaphone's language in the
iPhone's own regions first (Apple's models are regional), Automatic as the
iPhone's languages in order; `SpeechTranscriber` where Apple has it, else
`DictationTranscriber`. Such a record has `processingLocation = onDevice`;
after Finish it goes `finalizing` → `uploading` → `transcribing`, the WAV is
converted to `SpeechAnalyzer.bestAvailableAudioFormat` (16-bit 16 kHz is
refused) and read in one pass with custom vocabulary and cursor words as
context, and the joined final results run through the same
`DictatedTranscript.finished` as the app's on-device route. Retry transcribes
the saved WAV again. Apple's models run in a system process, so the keyboard
holds only the audio; the simulator has none, so this is checked on a phone.

On the app side the Apple route reports `processingLocation = onDevice` and
runs through `finalizeLocally`, with `RecordingCoordinator.transcribeWithAppleSpeech`
in place of `LocalModelManager` (downloading Apple's model first if it is
missing); no vocaphone model is loaded or warmed, no gateway stream is opened,
and shared audio files take the same path. `TranscriptionSourceStatus.usesAppleSpeech`
makes the readiness card follow `AppleSpeechModels`.

While the microphone opens, the surface says "Starting" with Dictate off and
Cancel on; another Start is ignored, and Cancel leaves nothing behind.

The session record is saved only once audio flows, straight from `idle` to
`recording`, with `capturedInKeyboard`, `processingLocation` (`gateway`, or
`onDevice` for Apple's speech recognition) and the
WAV as `localAudioReference`. A web view that fails or stays silent for four
seconds leaves nothing behind and opens vocaphone instead. The page stays
loaded between dictations while the keyboard is on screen, so only the first
dictation pays for starting WebKit; it is dropped when the keyboard leaves the
screen or runs low on memory.

While the user speaks, the keyboard streams to the gateway exactly as the app
does, through the app's own `StreamingAudioBridge` and `GatewayClient` (the
four `VocaPhoneApp/Networking` files are compiled into the keyboard target):
the incremental WebSocket when the model decodes as it hears, otherwise the
streamed WAV PUT with `?finish=true`. The transport opens at the Dictate tap,
alongside the microphone starting, and audio waits in the stream until it is
ready. Which one is decided per dictation by
`GatewayClient.negotiatedRecordingTransport`: the health request the upload
needs anyway also says whether the loaded model streams, so a batch model
skips the WebSocket attempt it would refuse, and a model changed on the
gateway is followed by the next dictation — nothing is cached. A gateway too
old to say tries the socket first, as before. Finish therefore only closes the
stream; the gateway already has the audio. The keyboard buffers at most about 30 seconds of audio
for a slow network, then abandons the stream for the file, as does any stream
failure. The transport opens once the microphone has started, so a short
dictation can end before its handshake does; Finish then waits up to three
seconds for it (`StreamingAudioBridge.waitUntilOpen`), since sending buffered
samples on an open stream is far quicker than the file. When the stream is
abandoned the keyboard closes the WAV, creates the session (idempotent),
uploads it as compressed M4A with `?finish=true`, and calls `/finish` only for
an older gateway: the app's complete-file fallback.

Either way the keyboard runs `DictatedTranscript.finished` with the cursor
terms it kept in memory, deletes the WAV and writes `readyToInsert`; insertion
is the ordinary keyboard path. The keyboard and the app both write
`gatewayTranscriptionTimed` (Finish to transcript, and whether the audio was
streamed) so the two paths can be compared, and the keyboard writes
`keyboardCaptureStarted` with how long the microphone took to start. The
app's figure starts when it begins finishing, so it leaves out the moment the
keyboard's Finish takes to reach it.

The app never claims, finalizes or uploads a `capturedInKeyboard` session and
shows no swipe-back screen for one; its own Retry of such a session clears the
flag and takes it over. In the keyboard, one `KeyboardDictation` serves the
whole process, so a controller iOS recreates mid-dictation picks the session
up instead of mistaking it for abandoned. Across processes — a keyboard in
another app — the owner touches `keyboard-dictation-<session>.alive` in the
App Group every two seconds (a file, not a lock: iOS terminates a suspended
process holding a lock in a shared container). A keyboard that finds such a
session in `recording`, `finalizing`, `uploading` or `transcribing` with no
owner in its process and no heartbeat for eight seconds turns it into a
recoverable failure, and Retry resends the saved WAV from the keyboard; a
transcript that arrives after that still lands. Records are written with a
compare-and-swap, the WAV is deleted only once the transcript is saved, and a
keyboard session cancelled, expired or put away from any keyboard has its WAV
deleted there too. The keyboard does not recycle its process while it is
recording or sending, and a keyboard hidden while its microphone is still
starting stops it rather than record off screen.

## Shortcuts and hardware-key dictation (iOS)

`ToggleDictationIntent` and `CancelDictationIntent` run without opening the
app. A press writes a `shortcut`-origin session record. While Quick Dictation
stands by, the containing app claims the record from the store's Darwin
signal, just as it claims the keyboard's Dictate. Without standby the intent
continues in the foreground through the `dictate` deep link. A finished
transcript is also copied to the clipboard (local only). On iPad a user binds
the intent to a key combination with Full Keyboard Access. Details, limits and
what is still unverified are in [ipad-hardware-keyboard.md](ipad-hardware-keyboard.md).

## Shared audio files

An audio file shared to the app takes the dictation path from the WAV onwards.

| | Android | iOS |
| --- | --- | --- |
| Entry | `SharedAudioActivity` (`ACTION_SEND` / `ACTION_VIEW`, `audio/*`, `application/ogg`) | `CFBundleDocumentTypes` (`public.audio`, `org.xiph.ogg-audio`), `onOpenURL` → `SharedAudioView` |
| Decode | `SharedAudioDecoder`: `MediaExtractor` + `MediaCodec`, then `StreamingResampler` (windowed sinc) to 16 kHz mono | `SharedAudioFile.decode`: `AVAudioFile` + `AVAudioConverter` (downmix, max quality) |
| Engine | `LocalModelManager.transcribe` on the WAV (the same long-audio windows), or the gateway's batch upload | `LocalModelManager.transcribe(audioURL:)`, or the gateway's batch upload |
| Finish | `DictatedTranscript.finished` with the dictation settings, no cursor context | same |
| Cleanup | `SharedAudioScratch.withTemporaryWAV` | `SharedAudioFile.withTemporaryWAV` |

One shared file is transcribed at a time. On iOS a dictation in progress
refuses it rather than reloading the engine underneath; the idle release does
not run while a shared file holds the model. Retention is in
[privacy.md](privacy.md#shared-audio-files-both-apps).

## Transcript post-processing

Every transcript, from every route, goes through one funnel before it is
stored for insertion: `DictatedTranscript.finished` on both platforms
(`android/.../core/DictatedTranscript.kt`, `ios/VocaPhoneShared/DictatedTranscript.swift`).
The order is load-bearing, and the two files' comments say why each step sits
where it does:

1. **Sanitize** model annotations such as `[BLANK_AUDIO]`. Then the
   **hallucination guard** (`HallucinationGuard`): a transcript that is
   nothing but a stock phrase a model writes over silence ("Thank you.",
   "Thanks for watching!", the same in the other languages Whisper writes
   them in) is dropped when the recording held no speech, and the dictation
   ends as "Didn't catch any speech". Speech that was heard is never touched,
   and nor is a transcript with anything more in it ("Thank you, Priya.").
   Only for on-device Whisper dictations, on positive evidence
   of silence: the Silero voice activity detector that already listens to
   them closed no region of speech, *and* the capture is a second or more
   with every 50 ms frame under about −54 dBFS and nothing standing out from
   the room's floor for 150 ms (`SpeechActivity.isNearSilence`). The detector
   needs 250 ms of speech, so its silence alone could be a short or whispered
   "Bye"; that reply breaks the level test, and is kept. Sherpa models, the gateway route, the keyboard's own recordings
   and a capture that lost a chunk are left alone. Android applies the same
   rule to on-device Whisper dictations Silero listened to (Transcribe while
   recording); with the setting off, or in the F-Droid build, nothing listens,
   and the input level alone cannot tell a quiet "Thank you" from a silent
   room, so nothing is dropped. Every style,
   Raw included. VocaMac's phrase lists; cases in
   `assets/dictation/hallucinations.json`.
2. **Chinese script**, when Traditional characters are chosen. Every route and
   style.
   Then **spoken punctuation** (`SpokenPunctuation`), when the user turns it
   on (off by default): "comma", "period" / "full stop", "question mark",
   "exclamation mark", "colon" and "semicolon" are written as the mark, and
   "new line" / "new paragraph" as a line break or a blank line. English only,
   not for Raw. Each name is also an ordinary word, so a name is a mark only
   when its neighbours say so: never after a determiner ("the period"), after
   a word it forms a noun with ("trial period", "the Jurassic period", "the
   Oxford comma") or before one ("comma separated", "new line of thinking"),
   and a mark the engine already wrote beside it is replaced, not doubled.
   Nothing inside quotes or brackets is a command (`He wrote "milk comma
   eggs"`). Written before repair, so repair counts the sentences the speaker
   named; a dictated break splits the text into lines, and repair, grammar and
   style each finish every line on its own, keeping a comma, colon or
   semicolon a line ends on before a break ("Dear Sam,", "Items:"). A named
   mark is never rewritten: once repair, grammar and style have run, each one
   is put back on the word it went on, as named (`SpokenPunctuation.reassert`),
   so "is it ready period" stays "Is it ready." and "Items colon" stays
   "Items:" in every style, with Clean up speech on or off. That includes a
   stop pause-stop repair (3b) would join: "I stayed home period because the
   server was down" keeps its full stop. A mark
   named after a hesitation goes on the word before it ("hello um comma
   there" is "Hello, there."). Two breaks in a row make a blank line. With the setting on, insertion keeps a break the dictation opens or
   closes with (`TextInsertion`, `keepsEdgeBreaks`), so "hello new line" ends
   its line and a dictation of only "new paragraph" inserts a blank line;
   with it off, a transcript is trimmed as before. The insertion fit does not
   reach across a dictated break: text after one starts a new line and text
   before one ends its line. In a one-line field breaks are not kept: the fit
   flattens them and the edges are trimmed. Cases in
   `assets/dictation/spoken_punctuation.json`.
   Then **spoken lists and commands** (`SpokenLists`), when the user turns on
   "Format spoken lists and commands" (off by default). Rules only, English
   only, not for Raw, every route (the iOS keyboard's gateway route included).
   A "scratch that" or "delete that" that stands as its own clause removes the
   sentence before it in the same dictation, and itself. Two or more list
   markers in sequence ("first … second …", "one, … two, …", "number one …
   number two …") become a numbered list, and two or more "bullet point …" /
   "new bullet …" a list of "- " items, one per line after the words that
   introduce it (which end on a colon). A single "First, I want to say…" stays
   as spoken, and a marker that a neighbouring word makes part of the sentence
   ("the first time", "came second", "number one priority") is not a marker.
   The items are split into lines here, so repair, grammar and style finish
   each one on its own; they are numbered or bulleted last, just before
   snippets expand. Cases, many of them ordinary speech that must not change,
   in `assets/dictation/spoken_lists.json`.
3. **Repair** (Clean up speech): hesitation sounds, false starts, missing
   sentence punctuation. Not for Raw. Every route, gateway text included.
   It starts with **spoken self-corrections** (`SpokenCorrections`, English
   only): "let's do it tomorrow, oh, no, Wednesday" becomes "let's do it
   Wednesday" when both values are the same kind of thing (a day, a month, a
   number or time) and an explicit cue sits between them. Cues that are
   everyday words ("no", "wait") count only when punctuation sets them off;
   a question before the cue, a negative clause (read past the full stop of
   an abbreviation such as "5 p.m."), a line break, or a value that is only
   part of a larger number ("1,200", "two hundred and fifty") leaves the text
   alone. A preposition and a day modifier carry over separately: "by Monday,
   no, next Tuesday" is "by next Tuesday". A unit or time of day the
   replacement leaves out carries over ("15 minutes, no, 20" is "20 minutes",
   "5 pm, no, 6" is "6 pm"), unless it would need another form ("1 minute,
   no, 2" stays as said). VocaMac's `SpokenCorrectionResolver`, not its looser
   `ChangeOfMindResolver` ("send it to John, no, Mary" stays as spoken).
   Before filler removal, which would take the commas that set the cue off.
   Cases in `assets/dictation/spoken_corrections.json`.
   - **3b. Pause stops** (English only, between tidying the marks and adding
     missing ones; `FalseStopRepair`): a full stop the engine wrote at a
     thinking pause is taken back when the words prove it wrong. After a word
     no sentence ends on ("check the. Logs" → "check the logs"); before a lone
     dependent clause ("I stayed home. Because the server was down." → "…home
     because…", a comma before "although" and "whereas"), when the tagger
     shows no main clause follows it ("Because of the rain we stayed inside."
     stays); before a phrase with
     no verb that opens with "and", "but", "or" or a preposition, after a
     sentence of three words or more ("this week. But not today." → "this
     week, but not today."). Never across "?" or "!", never after an
     abbreviation or a title, never before "Which"; a full clause after "But"
     or "And" stays as spoken. The joined word keeps its capital when it is a
     name: not in the English word list, one of the user's words, a word such
     as "May" or "Monday", or a proper noun to the tagger. The verb, clause and
     name questions go to the bundled part-of-speech tagger
     (`assets/keyboard/en-pos.bin`, the one Writing check uses), loaded only
     when a rule needs it and released with the transcript; without it only
     the first rule runs. No system language model, so it also
     runs in the iOS keyboard for keyboard-recorded gateway dictations. A
     hidden default turns it off (`dictationPauseStopRepair` in the App Group
     defaults on iOS, `dictation_pause_stop_repair` in the settings store on
     Android); there is no row in Settings. Shared cases:
     `assets/dictation/false_stops.json`.
4. **Grammar** (Fix grammar (English), off by default): the on-device
   MindType tagger. On-device transcripts in English only, not for Raw, and
   never a custom vocabulary word, a learned word (iOS: typed three times, or
   added from Writing check) or a snippet trigger. A phrase's function words
   ("of" in "Bank of America") are not kept. Fails safe to the text it was given. See
   [tools/grammar-eval](../tools/grammar-eval/README.md) for the recipe.
5. **Style**, for on-device transcripts only: a gateway has already styled its
   own. A capital is never added after a full stop that belongs to its word:
   "etc.", "vs.", "approx.", titles such as "Dr.", initialisms such as "p.m."
   and "e.g.", and an ellipsis (`SentenceAbbreviations`); a capital the engine
   wrote there stays. The pronoun "I" only in English, on either route
   ("i ragazzi" stays in Italian). Gateway text in English gets one thing from
   this stage: the pronoun "I" (`PronounCasing`), except in Raw and Very
   casual.
6. **Replacements, then custom vocabulary, then the terms from around the
   cursor** (exact letter matches only). Not for Raw. See below.
7. **Spoken emoji**, when on. Not for Raw. A line break a dictation asked
   for survives it: between two glyphs and after the last one.
8. **Digits**, when on. With **Spell out one to nine** (off by default,
   shown under Write numbers as digits), newspaper style as VocaMac's
   `NumberWriting.automatic` writes prose (`NumberWriting`): one to nine stay
   words ("two ideas") unless a unit, a numbering word or a number of ten or
   more beside them makes them a figure ("5 pm", "version 2", "between 5 and
   12"); everything else is digits ("23 chairs"). In English text, not Raw, a
   lone figure from one to nine that the engine itself wrote ("2 ideas") is
   spelled out on the same terms, never in a decimal, time ("5 p.m."),
   amount, code, list number (also inline: "bring: 1) milk, 2) bread") or
   after a name or date, or before a month ("5 June"), and without a capital
   in Very casual. At a sentence start the capital the styler gave the next
   word moves to the number ("2 Ideas came up" → "Two ideas came up") only
   when the text had that word in lowercase before styling and it is not a
   custom word ("2 English books", "2 Paris hotels" keep theirs). A partner
   number is read whole, said or written ("twenty three or 5" keeps the 5).
   Snippet triggers are masked through both number passes, so a saved "2
   ideas" or "two ideas" still expands. Cases in
   `assets/dictation/numbers.json`.
9. **Serbian in Latin letters** (`SerbianLatin`), when that is on. Every route and
   style. After every stage that tells languages apart by their letters; words
   saved in Latin letters are looked for again in the converted part.
10. **Snippet expansion**, last.

**Insertion fit** (`InsertionFit`, `core/InsertionFit.kt` and
`ios/VocaPhoneShared/InsertionFit.swift`, checked by
`assets/dictation/insertion_fit.json`) runs after the funnel, at insertion,
because the field can change while the user speaks. From the text either side
of the cursor (at most 200 characters before, 8 after) and the kind of field:

- Mid-sentence (after a letter, a digit, a comma, a semicolon or a dot that
  belongs to its word, per `SentenceAbbreviations`), the first word loses its
  capital only when it is on a closed list of everyday English words that are
  never names ("That", "And", "We"). A name, "I", an acronym and the user's
  snippets, vocabulary and replacements keep theirs. English only, and only in
  styles that capitalize.
- Before text that goes on in lowercase, a one-sentence dictation's closing
  full stop goes; "?", "!", an ellipsis and an abbreviation's dot stay.
- A one-line field (Android: a text field without the multi-line flags; iOS:
  a search, go or next return key, or a web-search, URL or email keyboard)
  gets no line breaks, and a single sentence loses its full stop.

Raw is never fitted. The language is the one the text is written in: a
translation's target, not the language that was spoken (Android
`translationTarget`; iOS `SessionRecord.transcriptLanguage`). A dot that
belongs to its word ("Dr.", "e.g.") ends no sentence, and the user's protected
text is compared with its line breaks flattened in a one-line field. No context (iOS withheld it, the Android read was refused
or late) means a new sentence, as before. A field showing only its
placeholder is empty: an `InputConnection` and an iOS document proxy never
return a placeholder, and the floating mic's `TextInsertion.fieldContents`
already drops one. It is VocaMac's rule set without its chat-register
mirroring and its tagger.

The grammar model runs in the containing app only. Android reaches the
`libonnxruntime.so` that ships for sherpa-onnx through a small JNI bridge
(`android/app/src/main/cpp/grammar`); iOS reaches the ONNX Runtime that
sherpa-onnx links through `GrammarOnnxBridge.c`. Neither adds a second
runtime, and the F-Droid flavor builds neither.

## Custom vocabulary after decoding

Step 6 above runs on every route, after styling so the user's spelling is the
last word on a term:

- **Replacements** (`WordReplacements`, `core/WordReplacement.kt` and
  `ios/VocaPhoneShared/WordReplacement.swift`): "heard → written" pairs the user
  enters, one written form for one or more heard forms ("get hub, git hub" →
  GitHub). Whole words, ignoring case, longest heard form first, one pass, in
  any language. Chinese, Japanese and Korean put no space around a word in
  another script, so a change to or from their letters ends a word too
  ("我用open code寫的"); between two of them none is assumed. Snippet triggers
  follow the same rule. A snippet trigger is never replaced, and what a replacement
  wrote is protected from the vocabulary pass after it. Stored next to the
  vocabulary: `localTranscriptionReplacements` (JSON) in the App Group
  defaults on iOS, `replacements` (JSON) in the settings DataStore on Android.
- **Vocabulary correction** (`VocabularyCorrection`): exact matches once
  spacing and case are gone ("whisper kit" → WhisperKit) in any language; in
  English only, near misses within an edit budget. A spelling that sounds
  like the term (Double Metaphone, Soundex where Metaphone cannot key) gets a
  wider budget, but only when a word in the span is not on the shipped word
  list. Two or three words whose joined letters share a term's primary
  Metaphone key ("cooper netties" → Kubernetes) are joined only with evidence
  the engine misheard them: a word it decoded below 0.6 probability every time
  it was heard, or, from an engine that reports no confidence, a word not on
  the list. A single ordinary word is never respelled. These are VocaMac's
  rules, except that the list never overrules an engine that reports
  confidence.
- **Confidence** (`RecognitionConfidence`): WhisperKit and whisper.cpp give
  each token's log probability as part of decoding; a word is the geometric
  mean of its tokens (WhisperKit's own word probability, without turning on
  word timestamps, whose alignment pass costs a decoder run). On iOS the
  sherpa-onnx transducers (Parakeet, Zipformer) fill `ys_log_probs`, which the
  bridge passes on per token; a word is its least sure token. Every other
  sherpa family, and every sherpa model on Android (the prebuilt JNI's result
  has no log probabilities), reports nothing, and a run of real words is then
  left as heard. A gateway reports nothing either.

## Custom vocabulary while decoding

Step 6 above spells close misses the user's way on every route. Three kinds of
on-device model can also be steered toward the words while they decode, and all
get them from one builder, `RecognitionHints` on both platforms
(`android/.../core/RecognitionHints.kt`, `ios/VocaPhoneShared/RecognitionHints.swift`):

- **The list.** `RecognitionHints.terms` orders the hints least important
  first: terms from the text around the cursor, then replacement targets, then
  the user's custom vocabulary, each source with its first-ranked term last.
  Replacement targets are the written forms that read like a term
  (`isHintableReplacement`: not an address, a link or a sentence). The
  cursor's terms come from a keyboard dictation (see
  [Text around the cursor](#text-around-the-cursor)). Every engine that has to shorten the
  list cuts from the front, so the user's own words, and among them the ones
  written first, are the last to go. What an engine keeps it writes most
  important first, which for the vocabulary alone is the order the user wrote. The list stays on the phone and in memory
  for the one dictation; nothing about it is logged or sent anywhere.
- **Whisper** (WhisperKit, whisper.cpp) gets a decoder prompt, the terms as a
  comma-separated list, cut to 48 tokens on iOS (WhisperKit decodes each prompt
  token on every window) and 640 characters on Android. A window or recording
  that decodes to nothing with the prompt is decoded once more without it, so
  a prompt can never turn speech into "no speech".
- **Qwen3-ASR** gets the last 20 terms, at most 200 characters, as the
  `hotwords` option on each sherpa-onnx stream. sherpa-onnx writes them
  into the system turn of Qwen3-ASR's chat prompt. They are set per stream:
  the recognizer's `createStream(hotwords)` is the transducer contextual-biasing
  path, and every other family answers it by exiting the process.
- **Parakeet Unified and v2** get the last 64 terms as transducer hotwords,
  one phrase each, "/"-separated, on each sherpa-onnx stream. Their beam
  search (`modified_beam_search`, beam 4) boosts each word piece of a hotword
  by 2.0 while it searches. sherpa-onnx needs a BPE vocabulary to split the
  words into the model's pieces; the pinned exports have none, so the app
  bundles one per model, `assets/speech/<model id>.bpe.vocab` (12 KB each),
  derived from NVIDIA's checkpoint by `tools/model-pins/bpe_vocab.py` and
  checked against the pinned `tokens.txt` by `check_catalogs.py`. v2 is a TDT
  model, whose beam search dropped whole sentences before sherpa-onnx 2.0.2
  (#4084); it joined Unified once the runtime moved to 2.0.3. A user with
  no custom words keeps greedy search, so the beam costs them nothing; adding
  or clearing the list rebuilds the recognizer once, releasing the old one
  first, so two are never resident. Only the copy of the vocabulary leaves
  the APK on Android, to app-private storage, because sherpa-onnx opens it by
  path. "/", ":", "#" and "@" are removed from the terms, because sherpa-onnx
  reads them as syntax. A window whose hotword decode left audible speech
  after its last token, or typed a hotword twice in a row, is decoded once
  more without hotwords (`SherpaHotwordCheck`): sherpa-onnx 1.13.8's beam
  search could hold on to a half-finished hotword and drop the rest of the
  window, and could loop on a finished one. 2.0.2 fixed the first (#4084),
  and on 2.0.3 the check has not fired in any measured run, so it stays as
  a backstop that costs one loudness scan per window.
- **Every other sherpa model** (Parakeet v3 and 110M, Canary, SenseVoice,
  GigaAM and the rest) takes no hint. Parakeet v3 is a TDT model too, but on
  2.0.3 its beam search with a long list still drops clauses from long
  dictations (docs/local-model-review.md), so it stays greedy. GigaAM has
  not been measured with hotwords; the rest are CTC or non-autoregressive
  models that condition on audio alone. Settings says so under Custom words
  when one of them is selected.

A gateway decodes with whatever its engine does; the vocabulary is not sent to
it.

## Text around the cursor

A dictation started from the keyboard can borrow names and identifiers from
the field it is dictating into, as VocaMac does from the focused field through
Accessibility. Settings › Use nearby text for spelling, on by default.
`ContextTerms` (`android/.../core/ContextTerms.kt`,
`ios/VocaPhoneShared/ContextTerms.swift`) is a port of VocaMac's
`ScreenContextTerms` plus one shape it lacks, words that start with two
capitals (CUDA, OAuth):

```text
iOS
  keyboard: Dictate tap
    -> TypingFieldPolicy allows typing intelligence? setting on?
    -> documentContextBefore/AfterInput (the snapshot the tap already read),
       at most 1,000 characters each side
    -> ContextTerms.extract (word list already loaded; until then shapes only)
    -> SharedStore.saveCursorContextTerms: sessions/<id>.context, terms only
    -> session record saved (launchingApp)
  app: RecordingCoordinator claims the session
    -> SharedStore.takeCursorContextTerms (read + delete)
    -> held in memory for that session ID only
    -> WhisperDictationSettings / LocalModelManager.sherpaHotwords
       (RecognitionHints.terms(contextTerms:))
    -> DictatedTranscript.finished(contextTerms:)
    -> forgotten when the session is finished, fails or is cancelled

Android (one process)
  IME: Dictate tap
    -> ImeInputPolicy.allowsContextRead (dictation offered, no
       IME_FLAG_NO_PERSONALIZED_LEARNING, no secret-named hint or id)
    -> DictationController.offerCursorText(reader); nothing read yet
  DictationController.runDictation (setting on), beside the microphone
  starting rather than ahead of it
    -> reader on Dispatchers.IO, 300 ms: getTextBefore/AfterCursor(1,000)
    -> ContextTerms.extract on Dispatchers.Default with the en.txt word list
    -> text dropped; terms in a Deferred local to that dictation
    -> sherpaHotwords at the first incremental decode; whisperPrompt and
       sherpaHotwords in transcribe after Finish
    -> DictatedTranscript.finished(contextTerms:)
```

Ranking is VocaMac's: shown more often (up to three times), then nearest the
cursor, then first shown; at most 100, which is all `RecognitionHints` takes.
They are the least important hints, so the user's own words always go into a
short Whisper prompt or Qwen3-ASR's 20 hotwords first. Parakeet Unified and
v2 are different: the cursor's terms never switch them into beam search. Whether the recognizer is built for hotwords stays the
user's lists' decision alone (a warm-up asks for it before the field is read,
and a mismatch would load the 660 MB model twice). When the user's lists
already have it in hotword search, the cursor's terms join its 64 hotwords
after the user's; with no list of the user's, the model gets them only through
the spelling pass below
(`RecognitionHints.sherpaHotwords(for:vocabulary:replacementTargets:contextTerms:)`).

The spelling pass (`ContextTerms.correct`) runs after `VocabularyCorrection`
and is deliberately narrower: only a run of words whose letters and digits
equal a term's, ignoring case and spaces ("git hub" → GitHub); never a near
miss; never a single word in the English word list; an identifier-shaped term
(camelCase, `_`, `-`, `.`, digits) only ever replaces one word, so "set up" is
never `setUp`; and a term with the same letters as one of the user's own words
is dropped so their spelling stands. It runs on every route, gateway included,
on the phone; the gateway is never sent the terms.

## Writing check

A Grammarly-style checker for typed text, English only, entirely on the phone.
One pure engine, ported line for line and tested against one set of cases
(`assets/grammar/writing_fixtures.json`): `android/.../writing/` and
`ios/VocaPhoneShared/Writing/`.

```
text ─▶ WritingText (words, sentences, UTF-16 offsets)
          ├─ rules (writing-rules.json) ─────────────┐
          ├─ agreement (en-pos.bin tagger) ──────────┤
          ├─ spelling dictionary (en-spelling.txt) ──┤
          └─ per sentence: grammar model ─▶ ModelEdits (diff + ERRANT-style kind)
                                                      ▼
                       WritingCheck: merge (no conflicts; correctness first,
                       rules, then the model, then the dictionary), typed-text
                       filters, long sentences, overused words
                       ─▶ suggestions + tone + stats
```

- **Suggestions** carry a range, a replacement (none for information only),
  one of 24 kinds in Grammarly's four groups (correctness, clarity,
  engagement, delivery), a title and a one-sentence reason.
  `WritingCheck.rebase` moves them with an edit elsewhere in the text and
  `apply` refuses one whose words have changed.
- **Rules** are generated by `tools/writing-rules/build_rules.py` (never edit
  the JSON): confused words in context, verb forms after modals and "did",
  double negatives, comparisons, gerunds, pronoun case, word order, countable
  nouns, plural apostrophes, common misspellings
  and missing apostrophes, wordiness, redundancy, passive voice, weak
  intensifiers, hedging, and the tone lexicon. Gated by `WritingCleanTextTest`
  and `WritingCleanTextTests`: at most 2% of `tools/grammar-eval/clean_en.jsonl`
  may get a correctness suggestion.
- **Spelling** (`WritingSpelling`) looks up every word the rules did not fix
  in `assets/keyboard/en-spelling.txt` (SCOWL size 60, US, British, Canadian
  and Australian spellings, generated by `tools/writing-rules/build_spelling.py`)
  and offers the likeliest word within two edits, scored by a keyboard-aware
  Damerau–Levenshtein distance and by `en.txt` frequency. Sorted byte arrays
  per word length: about 0.4 MB in memory, so it runs in the iOS extension.
  Names, acronyms, words with capitals inside, the user's own words and
  hyphenated parts are left alone.
- **Agreement** (`WritingAgreement`) tags each sentence with a small
  part-of-speech tagger (`PosTagger`, `assets/keyboard/en-pos.bin`: an
  averaged perceptron trained on the Universal Dependencies English Web
  Treebank by `tools/writing-tagger/`, a 2 MB file and 0.7 MB in memory, so it runs in the
  iOS extension). It finds each present-tense verb's subject, through "of"
  phrases ("the price of the tickets have") and "and" ("mom and dad is"), and
  the noun after "there is" or "where is"; a subject whose number is unsure
  (collective nouns, names ending in "s", amounts, relative clauses) is left
  alone. It also puts a lone present verb in the past when the sentence ends
  on "yesterday", "last week" or "ago", gives any verb its base form after a
  modal or "to" ("can sings", "want to goes"), and adds the comma after an
  opening "if"/"when" clause ("If you need anything, let me know"), except in
  text typed in lower case. The same tags end a question typed with a full
  stop ("Can you help me." → "?"), split a comma splice ("It was late, we
  went home"; not in lower-case text), and drop a space before a comma.
- **The model** is the Fix grammar tagger, asked a sentence at a time and
  cached per field and per tier; its edits are diffed word by word and
  classified. A check the user asked for (the Writing check button, the
  Writing check screen) runs it at the thorough KEEP bias, 1; everything else
  at Balanced, 3.
- **The benchmark** (`WritingBenchmarkTest`, see `tools/grammar-eval/README.md`)
  runs the whole check on the eval sets and fails a change that fixes fewer
  error lines or flags more correct ones. What it catches per kind of mistake
  (agreement, word order, run-ons and twelve more) is in
  [writing-check-coverage.md](writing-check-coverage.md).

Where it runs:

- **Android keyboard** (`ime/WritingCheckSession.kt`, `WritingCheckUi.kt`):
  after a 700 ms pause, one `getSurroundingText` read of up to 2,000
  characters each side, checked on `Dispatchers.Default`. The strip leads with
  a count badge and up to three chips; the badge opens a panel over the keys.
  A suggestion anywhere in the field is applied with `setSelection` +
  `commitText` after re-reading the field, and the cursor is put back.
- **iOS keyboard** (`WritingCheckClient.swift`, `WritingCheckPanel.swift`): the
  rules and the spelling dictionary run in the extension (+0.4 MB each).
  Sentences the model has not seen go to the app as a batch
  (`TypedGrammarRequest` schema 2, with the tier) and the answers come back
  per sentence; the report is rebuilt when they land. Applying moves the cursor
  to the suggestion with `adjustTextPosition` (UTF-16 steps), deletes its
  characters, inserts the replacement and moves back.
- **Android spell checker** (`spell/VocaSpellCheckerService.kt`): correctness
  only, as the framework's typo and grammar spans; see `SpellCheckSpans`.
- **Writing check screen** (`ui/WritingCheckScreen.kt`,
  `App/WritingCheckView.swift`): underlines, cards, score, readability, tone;
  on Android also the target of `ACTION_PROCESS_TEXT` and `ACTION_SEND`. On
  iOS it also adds Apple's checkers (`App/AppleProofreading.swift`): the
  system grammar check on iOS 27 (`UITextChecker.requestGrammarChecking`,
  compiled only with an iOS 27 SDK), and Deep check, an `@Generable` edit
  list from the on-device Apple Intelligence model when the user taps for it.
  Their suggestions join where they clash with nothing already found, never
  on the user's own words, and only small edits on words that are in the text.

## Typing intelligence (iOS keyboard)

Completion, correction and next-word prediction run entirely inside the keyboard
extension. Nothing about them touches the gateway, the App Group session record,
or the network. (Writing check is separate; see [Writing check](#writing-check).)

```
keystroke ─▶ WordComposer ─▶ TypingEngine ─▶ TypingCandidates ─▶ TypingStripView
                  ▲               │
     documentContextBeforeInput   ├─ UITextChecker (system dictionaries)
        (reconcile only)          ├─ UILexicon (the user's own replacements)
                                  ├─ TypingWordList (shipped, frequency-ordered)
                                  └─ LearnedWords (App Group, capped at 2 000)
```

Three constraints shape the design:

1. **There is no composing region.** `UITextDocumentProxy` has no marked-text
   API, so replacing a word is *n* × `deleteBackward()` plus one `insertText`,
   applied in a single run loop turn and never while a dictation insertion is in
   flight. `WordComposer` is the keyboard's own record of the current word;
   `documentContextBeforeInput` only ever *reconciles* it, because that window is
   bounded and can be `nil` while the keyboard loads.
2. **`UITextChecker` is main-actor.** The SDK marks it `NS_SWIFT_UI_ACTOR`, so it
   cannot be pushed onto a background queue. Keystrokes stay unblocked by
   ordering instead: text is inserted synchronously on touch-up and the
   computation is enqueued as a separate main-actor task, which a generation
   counter cancels if the user has typed on, and a 64-entry LRU cache usually
   skips entirely. `TypingWordList` provides a pure-Swift fallback that *can*
   leave the main actor if device measurement ever demands it.
3. **The extension has a hard memory ceiling.** One checker, one word list, a
   bounded cache and a capped learned-word store. While visible, the keyboard
   checks available process memory every second and before system dictionary
   work. Below 25 MiB of headroom, or on a UIKit memory warning, it releases
   the system checker, suggestion cache and hidden key planes. Cleanup is
   silent and preserves the visible plane, basic typing, bundled suggestions
   and correction undo. The emoji page's pictures go too.
   System dictionary work resumes lazily after five consecutive one-second
   samples with at least 35 MiB available. These are conservative policy
   thresholds, not platform limits or a measured guarantee. iOS can still terminate an
   extension without delivering a warning; these checks cannot guarantee survival.

   Some memory never comes back while the process lives. Every emoji drawn
   with the system's font leaves about 50 KB in Core Text's glyph cache. So the
   iPhone's emoji page (`EmojiRenderer`) draws with a font of its own, made
   from the system emoji font's file and thrown away every 60 emoji, and the
   cache goes with it. Scrolled through every category on an iPhone 14 Pro
   (iOS 27.3), the keyboard stayed between 27 and 39 MB. If the file cannot be
   opened, the system's font is used. A
   keyboard that leaves the screen at 60% or more of its limit (footprint plus
   available) records `keyboardRecycled` and ends its own process. The next
   field gets a cold start instead of a kill while the user is typing. Session
   state lives in the App Group, so a recreated keyboard adopts it the same way
   it does after a jetsam kill.

Keyboard behaviours brought over from Hex's iPhone keyboard (both platforms
unless noted):

- **Key clicks (iOS).** The root view is a `UIInputView` subclass that adopts
  `UIInputViewAudioFeedback`; with the protocol only on the controller,
  `playInputClick()` was silent.
- **Learned fixes.** `LearnedWords.noteFix` counts (typed, fixed) pairs from
  strip corrections and from deleting into a word and retyping a near spelling
  (`TypingEngine.isSlip`). A pair seen twice and never contradicted becomes
  `Context.learnedFix`, applied on space unless the typed word is a word.
  Taking a correction back still learns the typed word, so a turned-down
  correction never returns.
- **Tap-aware ranking.** `KeyGridView` records each letter's tap offset in its
  key; `TypingEngine` keeps one per composed character and
  `TapSpatialScore.adjustment` adds a Gaussian-likelihood term (σ 0.35 key,
  bounded ±0.6 edits per letter) to `TypingCandidates.correctionCost` for
  candidates of the same length, next to the existing bigram and frequency
  terms.
- **Never-suggest list.** `assets/keyboard/never-suggest.tsv` (`*` and `en`
  rows) filters every suggestion source except the user's own words, swipe
  readings included, and refuses to correct a blocked word typed in full.
- **Strip dead zone.** For 0.25 s after a key goes down or up, the lower half
  of a compact strip types the top-row key below (`KeyGridView.isTypingNow`).
- **Delete slide.** Holding Delete and sliding left deletes a word per key
  width; sliding back types them back (`DeleteWordSlide`).
- **Trackpad.** A still 0.35 s hold on space arms it; a slide before that is
  still a space. Up and down move between rows of the text the field shared
  (`CursorLineMove`, rows estimated from the keyboard width).
- **Quick accents.** Optional: a held letter opens on its main accent.
- **Empty-field chips (iOS).** `FieldOffer`: Apple's keyboard for one-time
  codes and saved logins. Paste is in More.
- **Emoji page (iOS).** iOS gives a keyboard no way to open Apple's, so the
  smiley key opens `EmojiPageView`, laid out as Apple's. A keyboard has no
  keyboard for a field of its own: while the page searches, the controller
  sends the letter keys to `typeIntoEmojiSearch`, never to the app's field.
- **Push to talk (iOS).** A still 0.35 s hold on Dictate starts at once and
  lifting finishes; sliding opens the styles. Only where dictation does not
  leave the field.
- **Transcript offers (iOS).** A finished transcript inserts itself only
  within 30 s (`PendingTranscriptPolicy.autoInsertWindow`) and is offered for
  10 minutes (`SessionExpiryPolicy.transcriptOfferWindow`).
- **Dictating over a selection (iOS).** `SessionRecord.selectionFingerprint`:
  the transcript replaces that selection only; another one waits for a tap.
- **Strip animation (iOS).** Words cross-fade only once the keyboard is on
  screen, so the field's traits landing never visibly rolls "the" to "The".

Field traits and smaller typing tools on iOS:

- **Field traits.** `TypingFieldPolicy` also reads `autocorrectionType`: a
  field that sets `.no` gets no strip, no autocorrect and no learning, as with
  Apple's keyboard, while swipe and the Writing check button still work.
  Swipe typing follows the secret-field rule (passwords, one-time codes, card
  numbers, number pads), and Dictate is shown disabled in secure, password
  and card-number fields; starting a session there is refused. A
  one-time-code field keeps Dictate (apps put that type on chat boxes for
  code AutoFill) but stays secret otherwise. Each refusal logs
  `dictationOffInField` with the field trait, never its text.
- **Swipe language.** `TypingWordList.language` is `en`, the only shipped
  list, and `KeyGridView` swipes only when the list serves the layout. Other
  layouts type nothing on a slide rather than an English word.
- **Blocked words.** Holding a word chip (or VoiceOver's "Don't suggest this
  word") stores it in `LearnedWords.blocked` in the same App Group file as
  learned words, at most 500, oldest dropped first. A blocked word is filtered
  from every source, swipe readings included, and never corrected to. Settings
  shows a count and a reset; "Reset learned words" leaves blocked words alone.
- **Autocorrect strength.** `KeyboardPreferences.autocorrectStrength` (Mild,
  Normal, Aggressive) scales the general correction path's edit limit, cost
  margin and minimum length. Normal is the earlier rule unchanged; text
  replacements, snippets and learned fixes apply at every strength.
- **Snippets while typing.** One-word snippet triggers join the `UILexicon`
  path: the expansion is offered while the trigger is typed and applied on
  space, revertible with Delete, exactly as a text replacement.
- **Shift over a selection.** Cycles Sentence case, ALL CAPS, lower, then the
  original (`CaseCycle`, the Android rule). A keyboard cannot re-select text,
  so later taps continue on the spelling still before the cursor.
- **Sums.** `InlineArithmetic` offers the answer to a sum ending in "=" before
  the cursor ("12*4=" → 48) as a chip. Arithmetic only, no units or currency.

On Android the same behaviours live in `ime/AutocorrectMemory.kt` (with
`settings/TypingFixStore.kt`), `ime/TapRanking.kt`, `ime/NeverSuggest.kt`,
`ime/KeyboardTouch.kt` (key clicks, strip dead zone), `DeleteSlide` and
`SpacebarGesture` in the IME, `MicPress` in `MicDictationControl.kt`,
`KeyAccents.preselectIndex`, `DictationSelection` in `DictationCommit.kt` and
`ime/InlineAutofill.kt` (inline autofill chips, API 30+). Android's own
space-bar autocorrect is `ime/Autocorrect.kt`: the strip's scan
(`SuggestionDictionary.autocorrectCandidates`, off the composition thread)
ranks the shipped list's words within two edits by a keyboard-aware edit cost
plus frequency and bigram context, and `.,!?;:` or space apply it only when it
leads the runner-up by the "Autocorrect strength" margin; `TypingCorrector`
applies it at the boundary, offers the typed word back, and a delete right
after reverts it (counted in `AutocorrectMemory`, and the word is left alone
in that field). Learned fixes still come first. A fix is not made when the
letters are likelier the start of another word ("daught" is on its way to
"daughter", not a missed "caught").

What the Android strip offers for the letters typed so far is
`SuggestionDictionary.suggest`: each word's share of ordinary English (from its
place in the list), plus what the next-word table expects after the last one or
two words, plus how often this user types it (`ime/WordUsage.kt`), less the
cost of the slips that explain the letters (`SlipCost` in
`ime/WordRanking.kt`), which is measured against the start of a word, so a
mistyped beginning still completes. Where a tap landed prices a wrong letter
(`ime/TapRanking.kt`). The word's own score does not depend on how much of it
is typed, so completions do not trade places while typing. The walk is in
frequency order and stops once no later word can place, which keeps a longer
list cheap. After a space `next` offers the table's row for the last two words,
then for the last one, then the words that join any two; a sentence start uses
the row `<s>` or a built-in list, and `<*>` stands in for a word without a row.
Contractions are found by their letters ("shel" reaches "she'll"), at a small
cost for the apostrophe skipped, and keep their own rank, so "its" and "it's"
are two words. An apostrophe ends what is being composed, so after one the
strip finishes the whole word and a pick adds only the letters still missing. Rows keyed by two words come from `en-trigrams.txt` when the
build has it. `StripFit` gives each cell the width its word needs; a word that
does not fit whole waits past the edge, one scroll away. When a word ends, the service publishes the
text before the cursor it knows results, and the read 50 ms later confirms it,
so the strip does not first guess from the text without that word.

`SentenceBoundary` and `ShortWordCorrections` are ports
of the iOS tables, and `TypingChips` offers snippet expansions and `12*4=`
results. Words long-pressed off the strip are kept as
`keyboard_blocked_suggestions` in the settings store. Dictation
from the phone microphone requests `AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK`, so
music ducks instead of pausing; a Bluetooth headset microphone keeps exclusive
focus. A focus loss still ends capture.

The word list, the next-word tables (written by `tools/suggestions/build.py`,
see its README for the formats), the emoji catalog and the emoji suggestion
table live once at `assets/keyboard/` in the repository root. The iOS keyboard
target references that directory from `project.yml`; the Android build merges
the same directory through `sourceSets` in `app/build.gradle.kts`. Two
hand-maintained copies would drift, and nothing would notice until the
platforms started suggesting different words.

### Emoji suggestions

Two generated tables, because they answer different questions:

- `suggestions.tsv` is every *name* an emoji has. Spoken emoji looks names up
  there, and autocorrect leaves those words alone.
- `strip.tsv` is what typing offers: a word or phrase to its emoji, best first.
  It comes from the hand-written `tools/emoji-strip.tsv`, then from emoji names
  in full (flamingo, hot dog, Canada). A word here is still corrected as a typo,
  so the table can grow. Nothing newer than Emoji 15.0 is offered.

Both keyboards apply the same rules, held together by
`assets/dictation/emoji_suggestions.json`:

- The longest phrase that ends at the cursor wins. One space and up to three
  closing marks may follow it.
- A `-` line offers nothing ("to book"). Neither does a word after a negation
  ("not happy", "no pizza") or in a sentence with a word such as "died" or "funeral".
- No guessing at typos: once space has corrected the word, its emoji appears
  beside Undo.
- A tap replaces the word the cursor is on. After a space, or for a phrase, the
  emoji is added and the words stay.
- Of the emoji that fit, the one used most recently leads, in the user's skin
  tone.

Android's emoji panel search leads with the same table, then CLDR keywords,
then word endings and near spellings. iOS has no panel.

## Android dictation insertion and service lifetime

The Android keyboard inserts a finished transcript through the current
`InputConnection`. Just before the batch edit that commits it, it reads at
most 200 characters before and 8 after the cursor or selected range
(`InsertionContextRead`, `ime/DictationCommit.kt`): one `getTextBeforeCursor`
and one `getTextAfterCursor` on an IO thread, while the keyboard's thread
suspends (never blocks) for at most 300 ms. Back on the main thread the
keyboard keeps that text only if the editor session, the reported selection
and the composing state are unchanged (`InsertionContextRead.Mark`), and
decides the field, the selection and the target again. It then fits the
transcript to that sentence (`InsertionFit`, below), applies the shared
spacing rule, and calls `commitText` once inside one batch edit, so the
insertion stays one edit and Undo removes exactly what was committed. A
transcript saved to History and inserted later is fitted by the style and
output language it was finished with (`DictationState.insertionFit`), not by
the current settings. The wide read is gated by
`ImeInputPolicy.allowsContextRead` (no password or PIN field, no field that
sets `IME_FLAG_NO_PERSONALIZED_LEARNING`, no field whose hint or id names a
secret), needs Use nearby text on (`ImeInputPolicy.allowsInsertionContextRead`),
and is skipped for Raw; there, or when the read fails or runs late, the
keyboard reads one character either side as before and the transcript goes
in as a new sentence (a one-line field's own rule still applies). These reads happen once per dictation, outside the
typing hot path. Context is used only in memory; unavailable context does not
prevent insertion, and password/sensitive fields remain excluded.

On the `x` flavor (VocaPhoneX) the floating mic replaces the IME as the
dictation surface. `VocaPhoneAccessibilityService` watches focus events, and
`BubbleController` draws an overlay mic (TYPE_APPLICATION_OVERLAY) beside the
screen edge when an eligible editable field gains focus. A tap starts a
dictation whose source is `FLOATING`; the same controller pipeline records,
transcribes on-device or through the gateway, and delivers to
`TextInsertion`, which re-acquires the focused editable node at insertion
time and performs `ACTION_SET_TEXT` on it — cross-app dictation follows the
latest safe target rather than a node that may have died mid-dictation.
Field eligibility (editable, not password/number,
not an excluded package or the app's own UI, and — in the default "Only in
the apps you choose" mode — inside the `FloatingMicApps` allowlist) is decided
once per focus change in `FieldEligibility`/`BubblePolicy`. The allowlist only
decides where the bubble shows; insertion of a dictation already running
checks the field rules and excluded apps, not the allowlist; password and sensitive fields stay
excluded and the bubble dismisses per typing session or by snooze. Undo and
"inserted" confirmation ride the same `lastInsertion` path the keyboard uses.
Because Android only binds one accessibility service per app, insertion never
goes through an `InputConnection` here — the text arrives as one atomic set,
not keystrokes.

An `ACTION_SET_TEXT` that reports success is not taken at its word: the
service reads the field back (twice, 250 ms apart) and only counts the
dictation as inserted when the field changed and the transcript is in it. Some editors accept the
action and keep their old contents (WhatsApp on Samsung, #476). An unconfirmed
write ends in `READY_TO_INSERT`: the transcript is in History, and the bubble
shows a Copy chip that puts it on the clipboard only when tapped.

While a dictation is busy (`DictationPhase.keepsScreenOn`) the keyboard
window, the bubble and the app's own screen set `FLAG_KEEP_SCREEN_ON`, and
every dictation pipeline (service start, voice shortcut or retry) holds its own
partial wake lock until it ends or settles into a repair (`DictationWakeLock`,
bounded at 45 minutes). A screen turned off by hand still finishes: the keyboard's field is
gone by then, so the transcript is saved to History instead of inserted.
Every exit from the recording pipeline stops the capture, which releases a
Bluetooth headset's communication route and audio focus (#306). On iOS the
app sets `isIdleTimerDisabled` while its own session records or transcribes.

A keyboard dictation is only ever inserted into the field it started in. The
IME notes its editor session when the dictation starts (or is retried from the
keyboard) and refuses an insertion once that session has ended. When the field
closes, the input unbinds or the keyboard is destroyed mid-dictation, the IME
calls `finish()` rather than `cancel()`: capture stops, transcription runs, and
the transcript is recorded in History as not inserted (`READY_TO_INSERT`). The
keyboard shows it as "Saved to History" with an explicit Insert action, then
returns to idle after a short linger. A keyboard failure whose recording was
kept offers Retry, which re-sends that recording into the current field.

A permission repair is re-checked rather than only cleared by a speech-source
settings change: a mic tap in the repair state (keyboard or bubble) and the
keyboard reopening both ask `recheckRepair`, which runs the same startup checks
as `start`. If nothing blocks a dictation any more the repair is cleared and the
tap starts one; otherwise the tap opens the app on the page that fixes the
cause (Dictate for permissions, Speech for a gateway, Models for a model).

The recording foreground service observes status for display and waits for the
controller's exact dictation job to complete. This keeps it alive through model
loading, inference and insertion, while ensuring a short capture or cancelled
startup removes the notification even when `StateFlow` skips intermediate
phases. A per-start repair signal releases the microphone service when startup
requires permissions, gateway setup or a model download/preparation; the model
progress job can continue without the recording notification. The signal is
separate from UI state so a previous attempt's repair cannot stop a new recording.
The observer also removes the notification on failure or cancellation. While
the microphone is open the notification is titled "Recording", runs a system
chronometer from capture start, and offers Finish as well as Cancel. It always
offers Copy last (`CopyLastTranscriptReceiver`), which copies the newest
History transcript only when tapped.

Model downloads that fail on the network, a server error or Android's
six-hour foreground limit keep their partial files in the model's staging
folder. Retry continues each file with an HTTP `Range` request; the bytes
already on disk are hashed again first, so the pinned size and SHA-256 checks
cover the whole file exactly as for a fresh download, and a server that ignores
the range sends the file from the start. A checksum or size mismatch, or the
user's own Cancel, deletes the partial files. A staging folder untouched for a
week is reclaimed at launch.

Automatic microphone routing avoids selecting a Bluetooth communication device:
it asks for the phone microphone when a Bluetooth headset is attached. Only an
explicit Bluetooth headset selection enters call mode. Failed or cancelled
capture startup releases audio focus and any communication route it acquired.

Android lets a second app open the microphone and feeds it digital silence, so a
successful start does not mean VocaPhone is being heard. `AudioCapture.start`
asks whether Android has silenced it and, if it still has after 400 ms, ends the
dictation with "Microphone in use" before Listening appears. Android takes a
moment to answer (about 20 ms), and no answer is not taken for a yes. Losing the
microphone while the start cue sounds ends the dictation the same way, except
that 300 ms or more of sound louder than an empty room is transcribed first; losing it
later ends the capture through the recording callback, and what was heard before
that is transcribed. For devices that silence an app without saying so, a
capture that has sent only zeros for a second ends when another app is also
recording from the same input. Zeros alone do not end it, because a headset with a noise gate sends
them too.

## Learning from corrections

VocaMac re-reads a field after it types a dictation and offers the words the
user respelled as Dictionary entries. On a phone the fix is made with the
VocaPhone keyboard, so the keyboard sees it directly:

```
keyboard inserts a dictation
  └─ follows it (≤ 20 s; ends at the next dictation, keyboard hidden, other field)
       each change: text around the cursor ─▶ CorrectionWatch (off the main thread)
            DictatedSpan finds the dictation again by 24-character anchors
            CorrectionLearner keeps spelling fixes only ─▶ pending pairs
  └─ finish ─▶ "heard → corrected" pairs
       Android: CorrectionLearningStore (same process)
       iOS:     App Group learned-corrections/*.json ─▶ app on foreground
                ─▶ CorrectionLearningPreferences
  └─ CorrectionSuggestions: suggest; a name fixed the same way twice is added
       Add ─▶ custom word (+ replacement when the letters differ and the heard
              form is not one ordinary word)
```

- **The learner** (`CorrectionLearner`, `core/CorrectionLearner.kt` and
  `ios/VocaPhoneShared/CorrectionLearner.swift`) is VocaMac's: one changed
  region between the dictation as typed and as it reads now, widened to whole
  words; word substitutions of one to three heard words for one or two
  corrected ones; at most twelve edited words and three fixes. A fix counts when
  it keeps the letters (casing, joining) or changes them a little (same first
  sound, at most 40% edit distance), and not when it swaps ordinary words or
  only capitalizes a sentence start. The phone adds one gate: the dictation must
  be mostly words from the shipped English list, since that list is what tells
  rewording from respelling.
- **Finding the dictation again** (`CorrectionWatch` / `DictatedSpan`). The
  first reading after the insertion is the baseline (on iOS it is built from
  the context the insertion already read; on Android it is the keyboard's read
  just after the commit). It keeps up to 24 characters either side as anchors,
  or marks a side as the field's edge. A later reading must contain both
  anchors, nearest each other, framing text that is still the dictation
  edited (`isStillDictation`); otherwise it is ignored and the last result
  stands, which is what keeps a fix made just before Send.
- **Where the readings come from.** No new read per keystroke. iOS hands over
  the snapshot `handleTextChange` already takes; Android widens the coalesced
  `refreshEditorText` read while a dictation is followed. Both queue the work on
  a background queue in order. Fields are filtered with the keyboards' existing
  policies (`TypingFieldPolicy` on iOS; `CorrectionLearningPolicy` on Android,
  which adds `IME_FLAG_NO_PERSONALIZED_LEARNING` and `FieldClassifier`'s secret
  names to `ImeInputPolicy`).
- **Storage.** Only pairs: Android `correction_learning` DataStore
  (`learn_from_corrections`, `correction_suggestions`, `dismissed_corrections`);
  iOS App Group defaults (`learnFromCorrections`, `correctionSuggestions`,
  `dismissedCorrectionSuggestions`), fed by `LearnedCorrectionBatch` files
  (schema 1). Added words go to the vocabulary dictation already uses: on
  Android the personal dictionary while dictation shares it, else the custom
  words; on iOS the custom words.

## Preview harness (iOS)

Every user-visible state has a `#Preview`, and every preview is built from
`VocaPhoneApp/App/Previews/`. The point is not tidiness: states like "gateway
reachable but token rejected", "model failed its integrity check" and
"transcript ready but the field changed" are expensive enough to reach on a
device that they were never looked at.

Three pieces:

- **`PreviewFixtures`** — canned `SessionRecord`s, `SetupStatus` combinations,
  transcription sources, a transcript library, and named `UserDefaults` stores.
  Stored values go into the *registration* domain, which `UserDefaults` keeps in
  memory, so opening a canvas cannot rewrite the settings of the app installed
  on the same simulator.
- **`PreviewHost` and `PreviewMatrix`** — the environment a screen needs, and the
  four variants every screen has to survive: default, dark, `.accessibility5`,
  and right-to-left.
- **Preview initializers** on `RecordingCoordinator` and `LocalModelManager`.
  Both are live objects whose designated initializers touch audio, the network,
  the keychain and the shared container; the preview ones assign state and stop.
  Both types carry an `isInert` flag that makes their side-effecting entry
  points return early, because a canvas is live — without it a home preview's
  `.task` would overwrite the fixture with the real system state within a frame,
  and Download in a model preview would fetch a gigabyte.

The keyboard's surfaces are all `UIView`s, so they preview through
`KeyboardViewPreview` in the keyboard target, beside the views themselves.

**The `#if DEBUG` boundary is enforced, not assumed.**
`ios/tools/check-preview-isolation.py` fails if a preview-only file has code
outside `#if DEBUG`, or if a preview-only symbol is named from release code. It
runs in `just ios ci` and in the iOS workflow. `just ios release-build` compiles
with DEBUG undefined and is the wider version of the same check.

## Server states

`created → uploaded → transcribing → completed`

Failures move to `failed` while retaining original audio for retry. Repeating
session creation or finishing a completed session returns the same job/result.

## Engine boundary

`TranscriptionEngine` exposes `health()` and `transcribe(path, options)`, while
engines that can identify model files also expose best-effort warmup.
`HandyEngine` can reuse Handy's selected downloaded model, `WhisperKitEngine`
runs Core ML folders through one managed loopback-only WhisperKit service on
Apple silicon, and `WhisperCppEngine` is the portable CLI fallback.
`VocaMacEngine` covers the other optional desktop app: VocaMac exposes no
headless transcription command, so instead of driving the app it reads the model
chosen in VocaMac's preferences, rejects incomplete downloads the way VocaMac's
own asset check does, and hands the Core ML folder and VocaMac's tokenizers to
`WhisperKitEngine`. Both desktop apps are optional and Mac-only — Handy needs
macOS, VocaMac needs Apple silicon — so `app/system.py` holds one table of
per-engine host requirements that drives the WebUI picker contents, the label
shown beside each engine, and the `422` rejection when a host cannot run the
selected engine. The service
keeps the selected model resident and falls back to the one-shot CLI when an
older WhisperKit build cannot serve. `FasterWhisperEngine` owns one persistent
CTranslate2 model and uses CPU INT8 by default. `SherpaOnnxEngine` owns one
portable INT8 recognizer for SenseVoice, Parakeet, GigaAM, Canary, or a
streaming Zipformer model, dispatching on the selected model's catalog
`model_type` for both loading and decoding. `MLXAudioEngine` keeps one
Apple-silicon-native model in unified memory. `MoonshineEngine` owns one
persistent transcriber. Any engine can expose the guarded `/v1/stream` path by
implementing the `StreamingEngine` protocol (`app/models/base.py`):
`supports_streaming`, `streaming_lock`, and `create_stream()` returning an
object with `add_listener`/`add_audio`/`stop`. Currently Moonshine's streaming
architectures and sherpa-onnx's streaming Zipformer model do; `SherpaOnnxEngine`
wraps sherpa-onnx's separate `OnlineRecognizer`/`OnlineStream` API in an adapter
presenting that same surface, so the WebSocket handler itself has no
engine-specific code. Every other model — including every other sherpa-onnx
model — uses the same upload fallback as other batch engines. No
engine-specific field is part of the stable session API
response.

The default Docker image includes OpenBLAS `whisper.cpp`, sherpa-onnx,
faster-whisper, and Moonshine and persists `/data` as a volume. Compose also
provides host-native CPU, NVIDIA CUDA, and Vulkan images. MLX Audio,
WhisperKit, VocaMac, and Handy remain native-macOS-only.

The gateway keeps privacy-safe operational counters in process memory: uptime,
active and queued transcriptions, completed/failed/rejected counts, stage-level
latency, real-time factor, and peak process memory. These counters reset on
restart and never contain audio,
transcripts, session identifiers, or model input text.

Liveness (`/health/live`) is independent of the transcription engine. Readiness
(`/health/ready`) uses a five-second cached engine probe and returns `503` when
the selected model cannot transcribe. Startup schedules a best-effort filesystem
prefetch for the selected model while the HTTP process remains available.

## Deployment boundary

The native macOS gateway can use Apple-platform engines. The container is a
Linux process with persistent CPU engines and optional GPU-specific images;
Docker Desktop cannot pass the macOS MLX, WhisperKit, or Core ML runtime into that
container. Both deployments expose
the same API, WebUI, health semantics, and persistent model-selection behavior.

The canonical container project is `gateway/compose.yaml`. It publishes host
loopback by default, mounts `/data` as the only persistent application volume,
and supplies the bearer token through a Compose secret.
