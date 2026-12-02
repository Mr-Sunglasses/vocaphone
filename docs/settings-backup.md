# Settings file (Export and Import)

Settings › Export and import saves the user's words and settings to one JSON
file, through the system file picker, and reads one back. The same file works
on Android and iPhone. Privacy rules: [privacy.md](privacy.md#exporting-and-importing-settings).

Code: `SettingsBackup.kt`, `BackupSettings.kt`, `SettingsRestore.kt` (Android);
`SettingsBackup.swift` (iOS). Shared fixture, read by both ports' tests:
`assets/backup/settings_backup.json`.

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
with `android.` or `ios.`; the other app ignores it.

## Import rules

- **Merge, not replace.** List entries are added; an entry the phone already
  has (compared ignoring case) is kept as it is, and nothing is deleted.
  Settings the file names overwrite the phone's.
- **Lenient inside.** An entry of the wrong shape, a setting value the app
  cannot take (an unknown enum value, a recording length it does not offer) or
  an unknown key is skipped; the rest still imports. The page says how many
  settings were skipped.
- **Voice model.** A known id is selected, and the page offers its download.
  An unknown id (Whisper ids differ between platforms) leaves the selection
  alone. A gateway file leaves the route alone.

## Changing the format

Add a setting by adding a row to `BackupSettings` on each platform it exists on,
and to `sharedSettings` in the fixture when both have it. Readers ignore
unknown keys, so adding keys does not need a new `schemaVersion`. Bump it only
when an existing key changes meaning, and keep reading version 1.
