# Dictation from a hardware keyboard (iPad)

How an iPad user with a Magic Keyboard, Bluetooth or USB keyboard starts and
finishes a vocaphone dictation with a key combination, what iPadOS allows, and
what it does not.

## What ships

- **Toggle dictation** (`ToggleDictationIntent`): one press starts a dictation,
  the next finishes it. **Cancel dictation** (`CancelDictationIntent`) discards
  the recording. Both are App Shortcuts, so they show up in the Shortcuts app
  without setup.
- The user binds a key combination to a Shortcut that runs one of them:
  Settings › Accessibility › Keyboards (iPadOS 26: Keyboards & Typing) › Full
  Keyboard Access › Commands › Shortcuts.
- When the transcript is ready it is copied to the clipboard (local only) and
  the user pastes it with ⌘V. It also waits behind Insert on the vocaphone
  keyboard, as every Shortcuts dictation has.
- Settings › Hardware keyboard explains the setup and holds the two switches it
  depends on: Keep Quick Dictation ready, Copy the transcript, and Start and
  stop sounds.

## How a press works

```text
key combination ─▶ Full Keyboard Access ─▶ Shortcut ─▶ ToggleDictationIntent
                                                         │ writes the shared
                                                         ▼ session record
                  Quick Dictation standby (containing app, background audio)
                  claims it: recording ─▶ finalizing ─▶ transcript
                                                         │
                                         clipboard (local) + Insert on keyboard
```

- **Quick Dictation standing by:** the containing app is already running in
  the background with an active audio session. The intent writes a
  `launchingApp` record (origin `shortcut`). The store's Darwin signal reaches
  `RecordingCoordinator.handleSharedStateSignal`, which claims the record the
  same way it claims the keyboard's Dictate. vocaphone does not open.
- **The second press** moves the recording to `finalizing`, as Finish does
  from the Live Activity, and the usual pipeline runs: on device, Apple speech
  or the user's gateway.
- **Claim check:** the intent waits up to 3 s for the app to claim the request
  (`claimedAt`, written before the microphone warms). Standby can end between
  the check and the claim, for example when its lease runs out or a call takes
  the audio. An unclaimed request is then cancelled, and the press falls back
  to the foreground path below instead of reporting success.
- **No standby:** nothing may start recording in the background, so the intent
  throws `needsToContinueInForegroundError`. Shortcuts asks to continue in
  vocaphone. The request is saved only once the user accepts, so a dismissed
  prompt leaves nothing that a later launch of vocaphone would start. vocaphone
  then opens and records through the `dictate` deep link.
- The rules for each press are in `ShortcutDictation.toggleAction`, which is
  covered by `ShortcutDictationTests`. A press never takes over a session
  something else owns. A dictation that is still transcribing, a keyboard
  hand-off in flight, or a recording the keyboard captured itself makes the
  intent report that it is busy.

## What iPadOS does not allow

| Wanted | Status |
| --- | --- |
| Hold to talk across apps | **Not possible.** No public API sees key-up outside the app's own windows, and Full Keyboard Access runs a command once, on press |
| A key combination registered by the app | **Not possible.** `UIKeyCommand`, `pressesBegan` and `GCKeyboard` only see keys while vocaphone is in the foreground. The binding is made in iOS Settings |
| Typing the transcript into the other app without the vocaphone keyboard | **Not possible.** Only a keyboard extension's `textDocumentProxy` inserts text into another app. iPadOS hides on-screen keyboards, third-party ones included, while a hardware keyboard is attached, so the clipboard is the delivery path |
| Starting a recording from cold in the background | **Not done.** iOS 18's `AudioRecordingIntent` might allow it, but the recorder lives in the containing app's SwiftUI state, out of reach of an intent, and the Live Activity it requires is not available on iPad. It would need its own design and device testing |
| Redirecting Apple's own dictation key (🎤 / fn) | **Not possible** |

Live Activities are iPhone only, so on iPad the only recording indicator is
the system's microphone indicator. Start and stop sounds, a switch on the
Hardware keyboard page, make each press audible.

## Not yet verified on a device

- The latency from a key press to recording, through Full Keyboard Access and
  Shortcuts.
- Whether iPadOS ever shows the vocaphone keyboard with a hardware keyboard
  attached, which would allow Insert.
- Full Keyboard Access with vocaphone running as an iPhone app on iPad (the
  app targets iPhone only: `TARGETED_DEVICE_FAMILY` 1).

## Privacy

- Recording still starts only from an explicit user action: a key combination
  the user bound to vocaphone's intent.
- vocaphone sees no keystrokes. Full Keyboard Access runs the Shortcut and
  vocaphone only learns that its intent ran.
- No new network calls. Audio follows the selected route and is deleted on
  success, as for every dictation.
- The copy is written with `UIPasteboard.OptionsKey.localOnly`, so Universal
  Clipboard never carries it to another device. It can be turned off.
