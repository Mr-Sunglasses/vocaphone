# Physical iPhone setup and acceptance

Simulator success does not verify custom-keyboard installation, microphone
handoff, background recording, App Group entitlements, or third-party text
insertion. Complete these steps on the actual iPhone.

New to the project? [The README's iPhone setup
section](../README.md#1-configure-and-install-the-iphone-app) covers getting
a build running at all — Simulator first, then a physical device — in
plainer language than this page. Come back here once you have a build on
your iPhone and want to run the full acceptance pass.

## Signing prerequisites

The shipping bundle IDs, keyboard bundle ID, and App Group are final — see
[decisions.md](decisions.md).

### On the VocaHQ team

Nothing to rename.

1. Open `ios/VocaPhone.xcodeproj` (`just ios gen` first if you haven't
   generated it yet) and confirm team `92962VK378` on all three targets — App,
   Keyboard, and Live Activity — in **Signing & Capabilities**.
2. Confirm the same App Group capability (`group.com.vocahq`) is enabled on
   all three. Automatic signing registers it under the team the first time.
3. Connect the iPhone, select it as the run destination, and run VocaPhoneApp,
   or just `just ios device`.

### Under your own Apple ID

Device builds under another team need their own bundle IDs and App Group,
because the shipping ones are registered to VocaHQ. One command sets all of
them:

```sh
just ios local-signing <team-id> <your.reverse.dns>
just ios device
```

It writes `ios/Local.xcconfig` and entitlement copies under `ios/Local/`, both
gitignored, and `project.yml` reads every identifier from that file with the
shipping value as its default. So the generated `VocaPhone.xcodeproj` is
byte-identical either way and no tracked file changes — which is the point:
the previous version of this page asked you to edit the identifiers in
`project.yml`, three `.entitlements` files and `AppConfiguration.swift` and
remember never to commit them, and one `git add -A` duly put a personal App
Group on main.

`just ios local-signing-off` removes both and returns to the shipping identity.

Two things that will waste an afternoon otherwise:

- **The team ID is the OU of your certificate's subject**, not the ten
  characters inside the certificate's own name — that one is the personal
  certificate's, has no Xcode account behind it, and fails with "No Account
  for Team". Print the right one with:

  ```sh
  security find-certificate -c "Apple Development" -p \
    | openssl x509 -noout -subject
  ```

- The **first launch is refused** with "profile has not been explicitly
  trusted" until **Settings → General → VPN & Device Management → Developer
  App → Trust**. The install itself has already succeeded at that point.

The connected iPhone, automatic development signing under a personal team, App
Group provisioning, and on-device installation have been exercised with the
current checkout.

## On-device setup

1. Open vocaphone and grant microphone permission.
2. Leave “Keep Quick Dictation ready” enabled. Confirm the app shows Quick
   Dictation as Ready and iOS displays its microphone indicator. **Stay ready
   for** picks the window: 10 minutes (default), 20 minutes, or until vocaphone
   is closed.
3. Choose a transcription source. Either path completes the step on its own:
   - **On this iPhone** — under **Settings → Transcription**, pick **On this
     iPhone** and download a speech-to-text model. Wait for it to report
     *verified*: downloaded is not the same claim.
   - **Your gateway** — under **Settings → Transcription → Gateway**, enter the
     configured HTTP/HTTPS URL and bearer token. This may be a trusted LAN URL
     such as `http://homelabone:8765/`, a Tailscale Serve URL, or an HTTPS
     VPS/reverse-proxy URL. Or tap **Scan pairing QR code** and scan the gateway
     WebUI Overview card. Approve camera and Local Network access when prompted.
4. Confirm the Transcription screen reports the selected source as **Ready**, and
   that a gateway additionally names the loaded speech-to-text model.
5. Under **Settings → Dictation**, choose Automatic microphone routing or iPhone
   Microphone, connect any AirPods or Bluetooth headset used in normal
   operation, and confirm **Input in use**. **Maximum recording length** sets
   when a recording finishes by itself: 1, 2, 5 (default) or 10 minutes. On the
   gateway route the gateway's own limit applies when it is shorter; a gateway
   that does not report one in `/health` is treated as accepting 2 minutes, and
   Settings shows a note under the choice.
6. Under **Settings → Keyboard**, try each height — Compact, Standard, Tall — in
   a real host app and leave it on the one you want to accept.
7. Open iOS Settings from vocaphone.
8. Under General → Keyboard → Keyboards, add vocaphone.
9. Enable Full Access. It is used for the app's shared session state and for
   reaching the gateway you configured, not to collect unrelated typing.

## Required Phase 1 gate

Repeat this in Notes at least five times:

```text
Notes field → vocaphone keyboard → Start
→ containing app begins recording → manually swipe back
→ keyboard shows active recording → Finish
→ transcript becomes available → Insert
```

Then, while Quick Dictation still shows Ready, repeat:

```text
Notes field → vocaphone keyboard → Dictate
→ Notes remains visible → keyboard changes to Recording → Finish
→ transcript becomes available → Insert
```

Verify that:

- the microphone remains active while returning to Notes;
- later Dictate taps do not foreground vocaphone during the ready window;
- an expired or interrupted ready window falls back to opening vocaphone;
- Finish stops the recorder;
- the App Group state survives app switching;
- text is inserted directly, never via clipboard;
- one session never inserts twice;
- Cancel removes local audio;
- an unreachable gateway produces a recoverable error and Retry reuses the
  recording;
- the keyboard, the app and the Live Activity name the same processing location
  for the same session — "Transcribing on this iPhone" or "Transcribing on your
  gateway", never a guess;
- Formal, Casual, Very Casual, and Excited produce the documented capitalization
  and punctuation behavior without changing dictated words;
- Automatic and iPhone Microphone preferences select the expected input;
- after recording stops, ordinary video/music audio returns to the speaker or
  connected output instead of remaining on the receiver.

Also test Messages, Mail, Safari, WhatsApp, Slack, and ChatGPT where installed.
Secure fields and apps that disable third-party keyboards are expected platform
limitations and must fail without presenting a gateway error.

## Typing gate

Simulator runs prove none of the memory, jetsam, haptic or Full Access
behaviour here. Run these on at least two devices, including the oldest
supported one.

- Compose, complete, correct, revert, assert, learn and predict in Notes,
  Messages, Safari's address bar and one third-party app. No missed keystrokes
  at speed, and no visible lag on the suggestion row.
- Type an obvious typo and press space: it corrects. Press Delete immediately:
  the typed word comes back exactly, with its spacing, and typing it again does
  not correct it a second time.
- Tap the quoted word on the left of the row: what you typed stays, and the
  keyboard stops correcting it.
- Password, new-password, one-time-code and PIN fields: **no suggestion row at
  all**, and nothing learned from them. Check a card-number field too.
- Turn Full Access off. Suggestions, correction and prediction still work;
  learned words stop persisting and the Keyboard settings screen says so;
  keyboard haptics stop working, which is also stated there.
- Type continuously for two minutes in a long document. The keyboard must not
  flicker, reset, or lose the composition — that is what a jetsam looks like.
- After several hours away, open the keyboard in Notes and immediately type
  and swipe. Repeat after switching from the Apple keyboard. Check first-key
  responsiveness and that swipe becomes available without first typing a word.
- With Suggestions and Emoji suggestions enabled, type `happy` or `sad` and
  pause before pressing Space: 😊 or 😢 should appear even on the first word
  after launch. Tap it and verify that it replaces only that word. Switch to
  another keyboard and back with the cursor after `happy`; 😊 should return
  without another keystroke. Turn Emoji suggestions off and repeat: no emoji.
- Type `good night` and tap 🌙: both words stay and the emoji follows them.
  Type `sad`: two emoji share the last cell; tap the second, and it leads the
  next time. Set an Emoji skin tone and type `thanks`: 🙏 has that tone.
  `not happy` offers nothing.
- Type part of a word, immediately switch keyboards or apps, and return to a
  different field. Suggestions and touch prediction must describe the current
  field. Repeat while a dictation finishes: hidden keyboards must not insert;
  returning to vocaphone's keyboard should resume the pending session once.
- Long-press `$`, `-`, `?` for symbol alternates, and `.` in a URL field for
  `.com`.
- Tap the smiley key. The page has Apple's rows, tabs and search field, and the
  keyboard grows by about as much as Apple's does. Pick an emoji, hold a hand
  for its skin tones, and hold Delete. Tap the search field and type `hea`: the
  letters go to the search and nothing to the app's field. Pick a result, tap
  the blue tick, then ABC. A password field and a turned phone work too.
- Swipe a few words with **Settings → Keyboard → Swipe to type** on. Decide
  whether the recogniser has earned being on by default; if not, it ships off.
- VoiceOver: the chips are reachable and activate, candidate changes are *not*
  announced over every keystroke, and the accent alternates are reachable
  through each key's custom actions.
- Confirm the whole dictation matrix below still passes. Typing intelligence
  must not have touched hand-off, Quick Dictation, insertion or undo.

## On-device transcription gate

Transcription on the phone itself has its own checklist, for both platforms:
the model unloading and reloading, finishing from the background or after iOS
closed the app, dictations past thirty seconds, and how to read the
diagnostics export when text goes missing. See
[on-device-transcription-checks.md](on-device-transcription-checks.md).

## Quick Dictation reliability gate

Run these checks on a physical iPhone after changing audio or App Group code:

- Start and finish from the keyboard several times. Recording and transcript
  states should update immediately; the slower polling path is only a fallback.
- Expand the standby Dynamic Island and tap **Pause Quick Dictation**. The
  Live Activity and orange microphone indicator must disappear without opening
  vocaphone, and the next keyboard dictation must open the app. Then reopen
  vocaphone: standby must arm again on its own, and the Settings toggle must
  still read as on — a pause is not a preference change.
- Set **Stay ready for** to *Until I close vocaphone*, background the app, and
  confirm standby is still Ready well past 10 minutes. Force-quit vocaphone and
  confirm the keyboard falls back to opening the app.
- Upgrading with Quick Dictation already off must show the one-time card on
  Home offering to turn it back on, and must not arm the microphone until that
  card is answered. **Not now** has to keep it off and never ask again.
- Force-quit vocaphone while Quick Dictation is ready, wait at least 7 seconds,
  and tap Dictate. The keyboard must treat the heartbeat as stale and open the
  app instead of claiming that standby is ready.
- Force-quit vocaphone while it records a dictation from another app, and again
  while it transcribes. Within about 40 seconds the keys must come back with
  Retry above them, and Retry must transcribe what was said before the quit.
- With the gateway or Apple route and Quick Dictation off, tap Dictate twice
  quickly. It must record once. Then tap Dictate and Cancel at once: nothing
  may record and vocaphone must not open.
- During standby and during an active recording, test a phone call or Siri.
  Readiness must clear while the call has the microphone, and an interrupted
  recording should finish with the audio captured before the interruption.
- During an active recording, connect and then disconnect AirPods (and a car, if
  there is one) while counting aloud, with the microphone set to **iPhone
  Microphone** and again to **Automatic**. The recording must carry on, with at
  most a word missing at each change. In standby, the same changes must leave
  Quick Dictation ready and the Live Activity in place.
- Hold the spacebar until **Cursor control** is announced, then drag left and
  right. The insertion point should move without inserting a space. A normal
  spacebar tap must still insert exactly one space.
- With recording sounds disabled, confirm there are no cues. Enable them in
  vocaphone Settings and confirm the short start/stop cues play but are absent
  from the resulting transcript.
- Disable Full Access and reopen the keyboard. The locked bar must appear with
  the exact manual path (Settings → General → Keyboard → Keyboards → vocaphone →
  Allow Full Access) and a disabled action; re-enable Full Access before
  continuing.
- Long-press `a`, `e`, `o`, `s` and `n` in a real host app. The accent popover
  must open with the key's own letter over the key, in landscape too, follow a
  sliding finger, commit on lift, and cancel cleanly on a plane switch or when
  the keyboard is dismissed. With Shift or
  Caps Lock engaged the alternatives must be uppercase. With VoiceOver running
  the gesture must not fire at all — the accents appear as the key's custom
  actions instead.
- Switch between Compact, Standard and Tall. In each, check that the spacebar
  looks centred, that keys near the gutters and the screen edges still register,
  and that Tall does not cover an unreasonable amount of the host app.
- Watch the Live Activity through one whole dictation. The red recording
  treatment must end when capture ends, not when the transcript arrives, and
  Quick Dictation standby must never look like an active recording.
- Export diagnostics from vocaphone Settings. Confirm the file contains only
  timestamps, build information, process source, finite state/lifecycle events,
  and errors—never dictated or typed text, audio, gateway addresses, tokens, or
  microphone names. Clear diagnostics and confirm a new export has no old rows.

## Android 0.2.2 release checks

Use a physical Android 13+ device with the full flavor. Record the device,
OS, build SHA and exact sequence in the release PR.

- On Android 13, enable VocaPhone and select it in the system picker. Setup
  must show the keyboard ready, then advance to microphone/model setup.
- In a text field, dictate after a sentence-ending dot with no existing space,
  and replace a selected word between other words. Check leading and trailing
  spacing, existing whitespace, and adjacent punctuation.
- With a Bluetooth headset connected and Microphone set to Automatic, repeat
  Start/Finish and Start/Cancel, including immediate taps. Automatic now uses
  the phone microphone when Bluetooth is attached, avoiding headset call mode.
  Playback should retain its quality. Explicit Bluetooth headset remains
  available; test that playback returns to normal after Finish, Cancel, a
  failed start, and leaving/reopening the app.
- While the selected model is downloading or preparing, tap the keyboard mic.
  The microphone-service notification must clear while model progress continues.
  Once the model is ready, a new dictation must retain the notification through
  recording, inference and delivery.
- Start and immediately finish a dictation. The UI and ongoing notification
  must clear without another tap. During a longer on-device transcription the
  notification must remain until inference and delivery finish.

The HeliBoard voice-bar placement report (#270) has a separate open PR (#284).
Check its current status and test that handoff before claiming that report is
resolved in this release.
