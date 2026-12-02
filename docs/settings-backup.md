# Settings file (Export and Import)

Settings › Export and import saves the user's words and settings to one JSON
file, through the system file picker, and reads one back. The same file works
on Android and iPhone. Privacy rules: [privacy.md](privacy.md#exporting-and-importing-settings).

Code: `SettingsBackup.kt`, `BackupSettings.kt`, `SettingsRestore.kt` (Android);
`SettingsBackup.swift` (iOS). Shared fixture, read by both ports' tests:
`assets/dictation/settings_backup.json`.

## Format

```json
{
  "format": "vocaphone-settings",
  "schemaVersion": 1,
  "exportedAt": "2026-12-02T10:00:00Z",
  "exportedFrom": "android",
  "appVersion": "0.2.11",
  "words": {
    "custom": ["Claude Code", "Kanishk"],
    "keyboard": ["vocaphone"],
    "blocked": ["darn"],
    "typingFixes": [{ "typed": "teh", "fix": "the" }]
  },
  "replacements": [{ "heard": "git hub, get hub", "written": "GitHub" }],
  "snippets": [{ "trigger": "my email", "expansion": "me@example.com" }],
  "voiceModel": { "onDevice": true, "id": "parakeet-tdt-ctc-110m-en" },
  "settings": { "language": "en", "writingStyle": "casual", "android.keySound": false }
}
```

| Key | Meaning |
| --- | --- |
| `format`, `schemaVersion` | Required. Import refuses any other `format`, a missing or non-integer version, or a version newer than the app knows. |
| `words.custom` | Dictation's custom words. |
| `words.keyboard` | Android's personal dictionary; iOS's learned words. |
| `words.blocked` | Words long-pressed off the suggestion strip. |
| `words.typingFixes` | Typo → fix pairs the keyboard applies on space. |
| `voiceModel` | `onDevice: false` means the phone used a gateway. The model is never in the file. |
| `settings` | Canonical names, not storage keys. Values are booleans, integers, strings or string lists. |

Shared setting names are listed in the fixture's `sharedSettings`, and each
port's test checks its own list against it. A name only one app has starts
with `android.` or `ios.`; the other app ignores it. `typingLayouts` is always the list the keyboard
shows: a phone that never chose layouts exports the ones it picked from its
languages.

## Import rules

- **Merge, not replace.** List entries are added; an entry the phone already
  has (compared ignoring case) is kept as it is, and nothing is deleted.
  Settings the file names overwrite the phone's.
- **The phone's own choices win.** A word this phone blocks is not learned from
  the file, and a word it learned or keeps in its dictionary is not blocked by
  the file, nor is a word one of its typing fixes produces (blocking it would
  forget that fix). A typo it already has a fix history for keeps it.
- **Applied like the switch.** Settings that act on something running are
  handed on as if changed in Settings: on iPhone, a file that turns Quick
  Dictation off stops standby (and turning it on arms it), and clipboard
  history is held to the imported switch and retention at once; on Android,
  clips older than the imported retention are dropped.
- **Full lists take nothing more.** The learned-word, blocked-word and
  typing-fix stores are capped; when one is full, the imported entries that do
  not fit are skipped rather than pushing out what the phone has.
- **Nothing is shortened.** Entries are never cut to a length. The only limit
  is the 2 MB file size, and export refuses (and says so) rather than save a
  file that import would turn away.
- **Lenient inside.** An entry of the wrong shape, a setting value the app
  cannot take (an unknown enum value, a recording length it does not offer) or
  an unknown key is skipped; the rest still imports. The page says how many
  settings were skipped.
- **No false success.** If the iPhone cannot write its learned words (storage
  full), the page says the import did not finish instead of reporting what it
  added. The settings it had already written still take effect (a file that
  turns Quick Dictation off stops it). Importing the same file again after
  freeing space is safe: it merges.
- **Voice model.** A known id that this build and phone can run (the model
  picker's own test, so no sherpa model in the F-Droid build) is selected,
  and the page offers its download. Any other id (Whisper ids differ between
  platforms) leaves the selection alone. A gateway file leaves the route alone.

## Changing the format

Add a setting by adding a row to `BackupSettings` on each platform it exists on,
and to `sharedSettings` in the fixture when both have it. Readers ignore
unknown keys, so adding keys does not need a new `schemaVersion`. Bump it only
when an existing key changes meaning, and keep reading version 1.
