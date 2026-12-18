import SwiftUI

/// Dictation from a key combination on a Magic Keyboard, Bluetooth or USB
/// keyboard, through Shortcuts and Full Keyboard Access.
///
/// iPadOS lets no app register a system-wide key, so the binding is made in
/// iOS Settings and this page says how, rather than offering a shortcut
/// recorder that could never work. See docs/ipad-hardware-keyboard.md.
struct HardwareKeyboardSettingsView: View {
    @Environment(RecordingCoordinator.self) private var coordinator
    @AppStorage(
        KeyboardPreferences.copyShortcutTranscriptsKey,
        store: KeyboardPreferences.defaults
    ) private var copyShortcutTranscripts = true
    @AppStorage(
        KeyboardPreferences.quickDictationKey,
        store: KeyboardPreferences.defaults
    ) private var quickDictationEnabled = true
    @AppStorage(
        KeyboardPreferences.recordingSoundsKey,
        store: KeyboardPreferences.defaults
    ) private var recordingSoundsEnabled = false

    var body: some View {
        List {
            Section {
                Text(
                    "Press a key combination in any app to start dictating, and press it again to finish. "
                        + "The transcript is copied, so ⌘V puts it where you are typing."
                )
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }

            Section {
                Toggle(isOn: $quickDictationEnabled) {
                    SettingLabel(
                        "Keep Quick Dictation ready",
                        detail: "Needed to record without opening vocaphone. The orange dot shows while it's on."
                    )
                }
                .onChange(of: quickDictationEnabled) { _, enabled in
                    coordinator.setQuickDictationEnabled(enabled)
                }
                Toggle(isOn: $copyShortcutTranscripts) {
                    SettingLabel(
                        "Copy the transcript",
                        detail: "For dictations from Shortcuts, Siri and key combinations. "
                            + "Stays on this device, never Universal Clipboard."
                    )
                }
                // iPad has no Live Activity, so without a cue the only sign a
                // press worked is the system's microphone indicator.
                Toggle(isOn: $recordingSoundsEnabled) {
                    SettingLabel("Start and stop sounds", detail: "Hear each press take effect.")
                }
            } header: {
                Text("Dictation")
            }

            Section {
                step(1, "Open the Shortcuts app and make a shortcut with vocaphone's **Toggle dictation** action.")
                step(2, "In Settings, open **Accessibility › Keyboards** (or **Keyboards & Typing**) and turn on **Full Keyboard Access**.")
                step(3, "Tap **Commands**, find your shortcut under **Shortcuts** and press a combination, such as **⌃⌥D**.")
                step(4, "Optionally, do the same with **Cancel dictation** on another combination.")
            } header: {
                Text("Set up a key combination")
            } footer: {
                Text(
                    "Full Keyboard Access also lets Tab and the arrow keys move around the screen and shows a "
                        + "focus outline. Pick a combination your apps don't already use."
                )
            }

            Section {
                limitation("Press, don't hold", "iPadOS tells apps nothing about keys released in other apps, "
                    + "so dictation starts and stops with a press each time.")
                limitation("Quick Dictation", "Without it, the first press asks to open vocaphone, "
                    + "which records from there.")
                limitation("Inserting", "Paste with ⌘V. The vocaphone keyboard can insert the transcript too, "
                    + "but iPadOS often hides on-screen keyboards while a hardware keyboard is connected.")
            } header: {
                Text("Good to know")
            }
        }
        .navigationTitle("Hardware keyboard")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func step(_ number: Int, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(number)")
                .font(.subheadline.monospacedDigit().weight(.semibold))
                .foregroundStyle(.secondary)
            Text(text)
        }
    }

    private func limitation(_ title: String, _ detail: String) -> some View {
        SettingLabel(title, detail: detail)
    }
}
