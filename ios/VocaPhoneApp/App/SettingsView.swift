import SwiftUI
import UIKit

/// The settings hub.
///
/// One screen used to hold routine preferences, gateway infrastructure, model
/// downloads, permissions and diagnostics in eleven sections, so finding the
/// writing style meant scrolling past a download manager. Five destinations,
/// grouped by what the person is trying to do rather than by which subsystem
/// owns the switch.
struct SettingsView: View {
    @Environment(RecordingCoordinator.self) private var coordinator
    // The hub's rows carry the values their destinations set, so they have to
    // be read through storage SwiftUI can see. Reading them from
    // `KeyboardPreferences` instead left every row showing the previous value
    // until the coordinator happened to publish something unrelated — which is
    // why the language row appeared to update "eventually" rather than never.
    @AppStorage(
        KeyboardPreferences.keyboardHeightKey,
        store: KeyboardPreferences.defaults
    ) private var keyboardHeightRawValue = KeyboardHeightPreference.standard.rawValue
    @AppStorage(
        KeyboardPreferences.transcriptionLanguageKey,
        store: KeyboardPreferences.defaults
    ) private var transcriptionLanguageRawValue = TranscriptionLanguage.automatic.rawValue
    @AppStorage(
        KeyboardPreferences.writingStyleKey,
        store: KeyboardPreferences.defaults
    ) private var writingStyleRawValue = WritingStyle.casual.rawValue
    @AppStorage(
        SnippetStore.key,
        store: SnippetStore.defaults
    ) private var snippetsData = Data()
    #if DEBUG
    @AppStorage(AttentionCardPreview.storageKey)
    private var attentionPreviewRaw = AttentionCardPreview.off.rawValue
    #endif

    var body: some View {
        List {
            // Grouped by what someone came to do: set up how they dictate,
            // look after what they have made, or check what is kept. Stats
            // is a report, not a setting; it is one line on Home.
            Section("Dictation and keyboard") {
                destination(
                    "Keyboard",
                    detail: keyboardHeight.displayName,
                    symbol: "keyboard"
                ) { KeyboardSettingsView() }

                destination(
                    "Dictation",
                    detail: language.displayName + " · " + writingStyle.displayName,
                    symbol: "mic"
                ) { DictationSettingsView() }

                destination(
                    "Voice model",
                    detail: voiceModelDetail,
                    symbol: "waveform"
                ) { TranscriptionSettingsView() }

                destination(
                    "Hardware keyboard",
                    detail: nil,
                    symbol: "command"
                ) { HardwareKeyboardSettingsView() }
            }

            Section("Your content") {
                destination(
                    "Snippets",
                    detail: snippetCountDetail,
                    symbol: "text.badge.plus"
                ) { SnippetsSettingsView() }

                destination(
                    "Transcripts",
                    detail: nil,
                    symbol: "clock.arrow.circlepath"
                ) { TranscriptHistoryView() }

                destination(
                    "Export and Import",
                    detail: nil,
                    symbol: "square.and.arrow.up.on.square"
                ) { SettingsBackupView() }
            }

            Section("Privacy and help") {
                destination(
                    "Privacy and permissions",
                    detail: nil,
                    symbol: "hand.raised"
                ) { PrivacySettingsView() }

                destination(
                    "Help and diagnostics",
                    detail: nil,
                    symbol: "stethoscope"
                ) { DiagnosticsSettingsView() }
            }
            #if DEBUG
            developerSection
            #endif
        }
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
    }

    #if DEBUG
    /// Attention-card previews and the keyboard lab. Release has neither.
    private var developerSection: some View {
        Section {
            Picker("Attention card", selection: $attentionPreviewRaw) {
                ForEach(AttentionCardPreview.allCases) { preview in
                    Text(preview.settingsLabel).tag(preview.rawValue)
                }
            }
            NavigationLink("Keyboard lab") { KeyboardLabView() }
        } header: {
            Text("Developer")
        } footer: {
            Text("Debug builds only.")
        }
    }
    #endif

    private var keyboardHeight: KeyboardHeightPreference {
        KeyboardHeightPreference(rawValue: keyboardHeightRawValue) ?? .standard
    }

    /// Resolved the same way the Dictation screen resolves it, so the hub never
    /// advertises a language the loaded model has already ruled out.
    private var language: TranscriptionLanguage {
        ModelLanguageSupport.resolve(
            TranscriptionLanguage(rawValue: transcriptionLanguageRawValue) ?? .automatic,
            modelLanguages: KeyboardPreferences.activeModelLanguages
        )
    }

    private var writingStyle: WritingStyle {
        WritingStyle(rawValue: writingStyleRawValue) ?? .casual
    }

    private var snippetCountDetail: String {
        let count = (try? JSONDecoder().decode([Snippet].self, from: snippetsData))?.count ?? 0
        return count == 0 ? "None" : "\(count) snippet\(count == 1 ? "" : "s")"
    }

    /// A row that carries its current value, so the hub answers most questions
    /// without being opened.
    /// The model's plain name, or where speech goes instead. Read beside
    /// `setupStatus`, which changes whenever the model or source does.
    private var voiceModelDetail: String {
        if coordinator.setupStatus.source.usesAppleSpeech { return "Apple" }
        guard coordinator.setupStatus.source.selected == .onDevice else { return "Your gateway" }
        return LocalModelCatalog.descriptor(for: LocalTranscriptionPreferences.modelIdentifier)?
            .plain.title ?? "Not chosen"
    }

    private func destination(
        _ title: String,
        detail: String?,
        symbol: String,
        @ViewBuilder content: @escaping () -> some View
    ) -> some View {
        NavigationLink {
            content()
        } label: {
            LabeledContent {
                if let detail {
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            } label: {
                Label(title, systemImage: symbol)
            }
        }
    }
}

// MARK: - Keyboard

struct KeyboardSettingsView: View {
    @Environment(RecordingCoordinator.self) private var coordinator
    @AppStorage(
        KeyboardPreferences.keyboardHeightKey,
        store: KeyboardPreferences.defaults
    ) private var keyboardHeightRawValue = KeyboardHeightPreference.standard.rawValue
    @AppStorage(
        KeyboardPreferences.typingSuggestionsKey,
        store: KeyboardPreferences.defaults
    ) private var suggestionsEnabled = KeyboardDefaults.typingSuggestions
    @AppStorage(
        KeyboardPreferences.autocorrectKey,
        store: KeyboardPreferences.defaults
    ) private var autocorrectEnabled = KeyboardDefaults.autocorrect
    @AppStorage(
        KeyboardPreferences.autocorrectStrengthKey,
        store: KeyboardPreferences.defaults
    ) private var autocorrectStrengthRawValue = KeyboardDefaults.autocorrectStrength.rawValue
    @AppStorage(
        KeyboardPreferences.nextWordPredictionKey,
        store: KeyboardPreferences.defaults
    ) private var predictionEnabled = KeyboardDefaults.nextWordPrediction
    @AppStorage(
        KeyboardPreferences.learnAsITypeKey,
        store: KeyboardPreferences.defaults
    ) private var learnAsITypeEnabled = KeyboardDefaults.learnAsIType
    @AppStorage(
        KeyboardPreferences.suggestSwearWordsKey,
        store: KeyboardPreferences.defaults
    ) private var suggestSwearWords = KeyboardDefaults.suggestSwearWords
    @AppStorage(
        KeyboardPreferences.quickAccentsKey,
        store: KeyboardPreferences.defaults
    ) private var quickAccentsEnabled = KeyboardDefaults.quickAccents
    @AppStorage(
        KeyboardPreferences.smartPunctuationKey,
        store: KeyboardPreferences.defaults
    ) private var smartPunctuationEnabled = KeyboardDefaults.smartPunctuation
    @AppStorage(
        KeyboardPreferences.autoCapitalizationKey,
        store: KeyboardPreferences.defaults
    ) private var autoCapitalizationEnabled = KeyboardDefaults.autoCapitalization
    @AppStorage(
        KeyboardPreferences.typingHapticsKey,
        store: KeyboardPreferences.defaults
    ) private var typingHapticsEnabled = KeyboardDefaults.typingHaptics
    @AppStorage(
        KeyboardPreferences.emojiSuggestionsKey,
        store: KeyboardPreferences.defaults
    ) private var emojiSuggestionsEnabled = KeyboardDefaults.emojiSuggestions
    @AppStorage(
        KeyboardPreferences.emojiSkinToneKey,
        store: KeyboardPreferences.defaults
    ) private var emojiSkinToneRawValue = KeyboardDefaults.emojiSkinTone.rawValue
    @AppStorage(
        KeyboardPreferences.swipeTypingKey,
        store: KeyboardPreferences.defaults
    ) private var swipeTypingEnabled = KeyboardDefaults.swipeTyping
    @AppStorage(
        KeyboardPreferences.spacebarCursorKey,
        store: KeyboardPreferences.defaults
    ) private var spacebarCursorEnabled = KeyboardDefaults.spacebarCursor
    @AppStorage(
        KeyboardPreferences.shiftChangesSelectionCaseKey,
        store: KeyboardPreferences.defaults
    ) private var shiftChangesSelectionCase = KeyboardDefaults.shiftChangesSelectionCase
    @AppStorage(
        KeyboardPreferences.numberRowKey,
        store: KeyboardPreferences.defaults
    ) private var numberRowEnabled = KeyboardDefaults.numberRow
    @AppStorage(
        KeyboardPreferences.oneHandedKeyboardKey,
        store: KeyboardPreferences.defaults
    ) private var oneHandedRawValue = KeyboardDefaults.oneHandedKeyboard.rawValue
    @AppStorage(
        KeyboardPreferences.clipboardHistoryKey,
        store: KeyboardPreferences.defaults
    ) private var clipboardHistoryEnabled = KeyboardDefaults.clipboardHistory
    @AppStorage(
        KeyboardPreferences.clipboardRetentionKey,
        store: KeyboardPreferences.defaults
    ) private var clipboardRetentionRawValue = KeyboardDefaults.clipboardRetention.rawValue
    @State private var isConfirmingClipboardClear = false

    /// Held rather than read straight from ``KeyboardPreferences`` on every
    /// redraw: the list has to keep its order, and the order is the order the
    /// language key walks through, so it is a value the view owns and writes
    /// back rather than a set it recomputes.
    @State private var enabledLayoutIDs: [String] = KeyboardPreferences
        .enabledTypingLayouts
        .map(\.id)
    @State private var isChoosingLanguages = false

    @State private var learnedStore = LearnedWordStore()
    @State private var learnedCount = 0
    /// Whether the keyboard has counted any words in use, which Reset forgets
    /// too: with no learned word yet there can still be something to forget.
    @State private var hasWordUses = false
    @State private var hasPickedEmoji = false
    @State private var isConfirmingLearnedReset = false
    @State private var blockedCount = 0
    @State private var isConfirmingBlockedReset = false
    @State private var learnMore: LearnMoreTopic?

    @Environment(\.scenePhase) private var scenePhase

    private func readLearnedWords() {
        // Words and typo fixes alike: Reset forgets both.
        let learned = learnedStore.snapshot()
        learnedCount = learned.count + learned.learnedFixCount
        hasWordUses = learned.uses?.isEmpty == false
        hasPickedEmoji = !KeyboardPreferences.suggestedEmojiRecents.isEmpty
        blockedCount = learned.blockedCount
    }

    private var selected: KeyboardHeightPreference {
        KeyboardHeightPreference(rawValue: keyboardHeightRawValue) ?? .standard
    }

    private var autocorrectStrength: AutocorrectStrength {
        AutocorrectStrength(rawValue: autocorrectStrengthRawValue) ?? KeyboardDefaults.autocorrectStrength
    }

    var body: some View {
        List {
            previewSection
            languagesSection
            heightSection
            layoutSection
            feedbackSection
            suggestionsSection
            WritingCheckSettingsSection(
                store: coordinator.grammarModel,
                grammar: coordinator.grammar,
                suggestionsEnabled: suggestionsEnabled,
                learnMore: $learnMore
            )
            learningSection
            typingDetailSection
            clipboardSection
        }
        .navigationTitle("Keyboard")
        .navigationBarTitleDisplayMode(.inline)
        // On the List, not on the section that owns the row. Attached to the
        // section, the first tap opened the sheet and shut it again: tapping
        // changes nothing, but presenting re-renders the list, the section is
        // rebuilt, and the sheet goes down with the modifier it was attached
        // to. The second tap worked because by then the list had settled.
        .sheet(isPresented: $isChoosingLanguages) {
            KeyboardLanguagesSheet(enabledLayoutIDs: $enabledLayoutIDs)
        }
        .sheet(item: $learnMore) { LearnMoreSheet(topic: $0) }
        .task { readLearnedWords() }
        .onChange(of: scenePhase) { _, phase in
            // Back from another app, where the keyboard may have learned more:
            // Reset has to say everything it will forget.
            guard phase == .active else { return }
            learnedStore = LearnedWordStore()
            readLearnedWords()
        }
        .confirmationDialog(
            learnedCount == 0
                ? "Forget the words you use and the emoji you picked?"
                : "Forget \(learnedCount) learned word\(learnedCount == 1 ? "" : "s")?",
            isPresented: $isConfirmingLearnedReset,
            titleVisibility: .visible
        ) {
            Button("Forget them", role: .destructive) {
                learnedStore.removeAll()
                KeyboardPreferences.clearSuggestedEmojiRecents()
                // What the file says now, so a reset that could not be saved
                // does not look like one that was.
                learnedStore = LearnedWordStore()
                readLearnedWords()
            }
            Button("Keep", role: .cancel) {}
        } message: {
            Text(
                "The keyboard will start correcting these words again until it "
                    + "learns them a second time. It also forgets which words you use most "
                    + "and which suggested emoji you picked. Nothing else is affected."
            )
        }
        // A second dialog on the List rather than the row, for the reason the
        // sheets above give.
        .confirmationDialog(
            "Suggest \(blockedCount) blocked word\(blockedCount == 1 ? "" : "s") again?",
            isPresented: $isConfirmingBlockedReset,
            titleVisibility: .visible
        ) {
            Button("Unblock them", role: .destructive) {
                learnedStore.removeAllBlocked()
                blockedCount = 0
            }
            Button("Keep blocked", role: .cancel) {}
        } message: {
            Text("Words you held in the suggestion row can be suggested and corrected to again.")
        }
        // On the List, like the dialog above, so re-rendering the section
        // cannot take it down with it.
        .confirmationDialog(
            "Clear clipboard history?",
            isPresented: $isConfirmingClipboardClear,
            titleVisibility: .visible
        ) {
            Button("Clear", role: .destructive) { ClipboardHistoryStore.shared.removeAll() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Removes every clip the keyboard kept, pinned ones too.")
        }
    }

    /// The real keyboard, at the chosen height, redrawing as the switches move.
    private var previewSection: some View {
        Section {
            KeyboardPreview(
                preference: selected,
                showsSuggestions: suggestionsEnabled,
                numberRow: numberRowEnabled,
                oneHanded: OneHandedKeyboard(rawValue: oneHandedRawValue) ?? .off
            )
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
        }
    }

    private var languagesSection: some View {
        Section {
            Button {
                isChoosingLanguages = true
            } label: {
                HStack {
                    // "Keyboard" rather than "Languages": the header above has
                    // just said that word, and saying it twice was the first
                    // thing wrong with this screen.
                    Text("Keyboard")
                        .foregroundStyle(.primary)
                    Spacer(minLength: VocaMetrics.related)
                    Text(enabledSummary)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        } header: {
            Text("Languages")
        } footer: {
            Text(
                enabledLayoutIDs.count > 1
                    ? "Switch with the key beside 123, or swipe across the space bar."
                    : "Add another to switch from the keyboard itself — a key beside "
                        + "123, or a swipe across the space bar."
            )
        }
    }

    /// Only the space bar gestures that are actually on: the cursor has its own
    /// switch, and the swipe needs a second language to go to.
    private var spaceBarHelp: String? {
        let cursor = spacebarCursorEnabled
            ? "Hold the space bar, then slide to move the cursor." : nil
        let swipe = enabledLayoutIDs.count > 1
            ? "Swipe across it to switch language." : nil
        let parts = [cursor, swipe].compactMap { $0 }
        guard !parts.isEmpty else { return nil }
        if cursor == nil { return "Swipe across the space bar to switch language." }
        return parts.joined(separator: " ")
    }

    /// What the row shows on its right: the language, or the first of them and
    /// how many more. Naming them all turns the row into a paragraph at three,
    /// and the sheet is one tap away for the rest.
    private var enabledSummary: String {
        let names = TypingLayout.catalogue
            .filter { enabledLayoutIDs.contains($0.id) }
            .map(\.displayName)
        guard let first = names.first else { return "" }
        return names.count > 1 ? "\(first) +\(names.count - 1)" : first
    }

    private var heightSection: some View {
        Section {
            Picker("Height", selection: $keyboardHeightRawValue) {
                ForEach(KeyboardHeightPreference.allCases) { preference in
                    Text(preference.displayName).tag(preference.rawValue)
                }
            }
            .pickerStyle(.segmented)
        } header: {
            Text("Height")
        } footer: {
            Text(selected.detail)
        }
    }

    /// The shape of the keys: a number row, and Apple's one-handed keyboard.
    private var layoutSection: some View {
        Section {
            Toggle(isOn: $numberRowEnabled) {
                SettingLabel("Number row", detail: "Digits above the letters. The keyboard gets a row taller.")
            }
            Picker(selection: $oneHandedRawValue) {
                ForEach(OneHandedKeyboard.allCases) { side in
                    Text(side.displayName).tag(side.rawValue)
                }
            } label: {
                SettingLabel("One-handed keyboard", detail: "Keys toward one thumb, iPhone upright.")
            }
        } footer: {
            Text("Switch one-handed from More on the keyboard too. Tap the chevron beside the keys "
                + "to go back to full width.")
        }
    }

    /// Recent clips, kept only when asked for.
    private var clipboardSection: some View {
        Section {
            Toggle(isOn: $clipboardHistoryEnabled) {
                SettingLabel("Clipboard history", detail: "Recent text you copy, in More on the keyboard.")
            }
            .onChange(of: clipboardHistoryEnabled) { _, enabled in
                // Off means nothing kept, pins included.
                if !enabled { ClipboardHistoryStore.shared.removeAll() }
            }
            Picker("Keep clips for", selection: $clipboardRetentionRawValue) {
                ForEach(ClipboardRetention.allCases) { retention in
                    Text(retention.displayName).tag(retention.rawValue)
                }
            }
            .disabled(!clipboardHistoryEnabled)
            Button("Clear clipboard history", role: .destructive) {
                isConfirmingClipboardClear = true
            }
        } header: {
            LearnMoreHeader(title: "Clipboard", topic: SettingsHelp.clipboard, presented: $learnMore)
        } footer: {
            Text("Needs Full Access. Kept only on this iPhone: never synced or backed up. Passwords "
                + "and anything a password manager marks secret are skipped. Pinned clips stay "
                + "until you unpin or clear them.")
        }
    }

    /// Its own section, near the top, under the name iOS gives the same switch
    /// in Settings → General → Keyboard → Keyboard Feedback. Filed as the third
    /// row of "More" it was a switch a tester looked for and did not find.
    private var feedbackSection: some View {
        Section {
            Toggle(isOn: $typingHapticsEnabled) {
                SettingLabel("Haptic feedback", detail: "A light tap as each key types.")
            }
        } header: {
            Text("Feedback")
        } footer: {
            Text("Off by default, like the iPhone keyboard. Needs Full Access. "
                + "Key clicks follow the iPhone's own Sound setting.")
        }
    }

    private var suggestionsSection: some View {
        Section {
            Toggle(isOn: $suggestionsEnabled) {
                // The sentence users fear is "the keyboard now reads what you
                // type", so the answer sits on the switch that turns it on.
                SettingLabel("Suggestions", detail: "Worked out on this iPhone. Nothing you type leaves it.")
            }
            Toggle("Autocorrect", isOn: $autocorrectEnabled)
                .disabled(!suggestionsEnabled)
            Picker(selection: $autocorrectStrengthRawValue) {
                ForEach(AutocorrectStrength.allCases) { strength in
                    Text(strength.displayName).tag(strength.rawValue)
                }
            } label: {
                SettingLabel("Autocorrect strength", detail: autocorrectStrength.detail)
            }
            .disabled(!suggestionsEnabled || !autocorrectEnabled)
            Toggle("Predict the next word", isOn: $predictionEnabled)
                .disabled(!suggestionsEnabled)
            Toggle(isOn: $suggestSwearWords) {
                SettingLabel("Suggest swear words", detail: "Slurs are never suggested.")
            }
            .disabled(!suggestionsEnabled)
        } header: {
            LearnMoreHeader(title: "Typing", topic: SettingsHelp.typing, presented: $learnMore)
        } footer: {
            if !suggestionsEnabled {
                Text("Autocorrect and prediction need suggestions turned on.")
            }
        }
    }

    private var learningSection: some View {
        Section {
            Toggle(isOn: $learnAsITypeEnabled) {
                SettingLabel(
                    "Learn as I type",
                    detail: "Stops correcting words you keep typing, suggests the ones you use first, and fixes a typo the way you fixed it twice."
                )
            }
            Button(role: .destructive) {
                isConfirmingLearnedReset = true
            } label: {
                LabeledContent("Reset learned words", value: "\(learnedCount)")
            }
            // Reset also forgets the words in use and the emoji picked.
            .disabled(learnedCount == 0 && !hasWordUses && !hasPickedEmoji)
            Button(role: .destructive) {
                isConfirmingBlockedReset = true
            } label: {
                LabeledContent("Reset blocked words", value: "\(blockedCount)")
            }
            .disabled(blockedCount == 0)
        } footer: {
            if !learnedStore.isPersistent {
                Text("Full Access is off, so learned words last only until the keyboard closes.")
                    .foregroundStyle(Color.vocaWarning)
            }
        }
    }

    private var typingDetailSection: some View {
        Section {
            Toggle(isOn: $autoCapitalizationEnabled) {
                SettingLabel("Auto-capitalization", detail: "A capital at the start of a sentence.")
            }
            Toggle(isOn: $smartPunctuationEnabled) {
                SettingLabel("Smart punctuation", detail: "Curly quotes, — and ….")
            }
            Toggle(isOn: $emojiSuggestionsEnabled) {
                SettingLabel("Emoji suggestions", detail: "“happy” offers 😊.")
            }
            Picker("Emoji skin tone", selection: $emojiSkinToneRawValue) {
                ForEach(EmojiSkinTone.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
            }
            .disabled(!emojiSuggestionsEnabled)
            Toggle(isOn: $swipeTypingEnabled) {
                SettingLabel("Swipe to type", detail: "Slide from letter to letter. English only.")
            }
            Toggle(isOn: $quickAccentsEnabled) {
                SettingLabel("Quick accents", detail: "Hold a letter to type its main accent: e gives é.")
            }
            Toggle(isOn: $spacebarCursorEnabled) {
                SettingLabel("Space bar cursor", detail: spaceBarHelp)
            }
            Toggle(isOn: $shiftChangesSelectionCase) {
                SettingLabel(
                    "Shift changes selected text\u{2019}s case",
                    detail: "Select a few words and tap Shift: Sentence case, CAPITALS, lowercase."
                )
            }
        } header: {
            LearnMoreHeader(title: "More", topic: SettingsHelp.typing, presented: $learnMore)
        }
    }

}

// MARK: - Dictation

struct DictationSettingsView: View {
    @Environment(RecordingCoordinator.self) private var coordinator
    @AppStorage(
        KeyboardPreferences.autoInsertKey,
        store: KeyboardPreferences.defaults
    ) private var autoInsertTranscripts = true
    @AppStorage(
        KeyboardPreferences.quickDictationKey,
        store: KeyboardPreferences.defaults
    ) private var quickDictationEnabled = true
    @AppStorage(
        KeyboardPreferences.quickDictationDurationKey,
        store: KeyboardPreferences.defaults
    ) private var quickDictationDurationRawValue = QuickDictationDuration.tenMinutes.rawValue
    @AppStorage(
        KeyboardPreferences.writingStyleKey,
        store: KeyboardPreferences.defaults
    ) private var writingStyleRawValue = WritingStyle.casual.rawValue
    // A field kind's own style; "" (or nothing stored) is the global one.
    @AppStorage(
        KeyboardPreferences.writingStyleKey(for: .chat),
        store: KeyboardPreferences.defaults
    ) private var chatStyleRawValue = ""
    @AppStorage(
        KeyboardPreferences.writingStyleKey(for: .search),
        store: KeyboardPreferences.defaults
    ) private var searchStyleRawValue = ""
    @AppStorage(
        KeyboardPreferences.writingStyleKey(for: .address),
        store: KeyboardPreferences.defaults
    ) private var addressStyleRawValue = ""
    @AppStorage(
        KeyboardPreferences.liveWordsKey,
        store: KeyboardPreferences.defaults
    ) private var liveWords = KeyboardDefaults.liveWords
    @AppStorage(
        KeyboardPreferences.numbersAsDigitsKey,
        store: KeyboardPreferences.defaults
    ) private var numbersAsDigits = KeyboardDefaults.numbersAsDigits
    @AppStorage(
        KeyboardPreferences.smallNumbersAsWordsKey,
        store: KeyboardPreferences.defaults
    ) private var smallNumbersAsWords = KeyboardDefaults.smallNumbersAsWords
    @AppStorage(
        KeyboardPreferences.spokenEmojiKey,
        store: KeyboardPreferences.defaults
    ) private var spokenEmoji = KeyboardDefaults.spokenEmoji
    @AppStorage(
        KeyboardPreferences.repairSpeechKey,
        store: KeyboardPreferences.defaults
    ) private var repairSpeech = KeyboardDefaults.repairSpeech
    @AppStorage(
        KeyboardPreferences.spokenPunctuationKey,
        store: KeyboardPreferences.defaults
    ) private var spokenPunctuation = KeyboardDefaults.spokenPunctuation
    @AppStorage(
        KeyboardPreferences.spokenListsKey,
        store: KeyboardPreferences.defaults
    ) private var spokenLists = KeyboardDefaults.spokenLists
    @AppStorage(
        KeyboardPreferences.transcriptionLanguageKey,
        store: KeyboardPreferences.defaults
    ) private var transcriptionLanguageRawValue = TranscriptionLanguage.automatic.rawValue
    @AppStorage(
        KeyboardPreferences.translateToKey,
        store: KeyboardPreferences.defaults
    ) private var translateToRawValue = ModelTranslationSupport.off.rawValue
    @AppStorage(
        KeyboardPreferences.chineseScriptKey,
        store: KeyboardPreferences.defaults
    ) private var chineseScriptRawValue = ChineseScript.unchanged.rawValue
    @AppStorage(
        KeyboardPreferences.hinglishKey,
        store: KeyboardPreferences.defaults
    ) private var hinglish = false
    @AppStorage(
        KeyboardPreferences.serbianLatinKey,
        store: KeyboardPreferences.defaults
    ) private var serbianLatin = false
    @AppStorage(
        KeyboardPreferences.microphonePreferenceKey,
        store: KeyboardPreferences.defaults
    ) private var microphonePreferenceRawValue = MicrophonePreference.default.rawValue
    @AppStorage(
        KeyboardPreferences.recordingSoundsKey,
        store: KeyboardPreferences.defaults
    ) private var recordingSoundsEnabled = false
    @AppStorage(
        KeyboardPreferences.stopAfterPauseKey,
        store: KeyboardPreferences.defaults
    ) private var stopAfterPause = false
    @AppStorage(
        KeyboardPreferences.maximumRecordingLengthKey,
        store: KeyboardPreferences.defaults
    ) private var maximumRecordingLengthRawValue = MaximumRecordingLength.default.rawValue
    @AppStorage(
        LocalTranscriptionPreferences.enabledKey,
        store: UserDefaults(suiteName: AppConfiguration.appGroupIdentifier)
    ) private var localTranscriptionEnabled = false
    @AppStorage(
        KeyboardGatewayAccess.enabledKey,
        store: UserDefaults(suiteName: AppConfiguration.appGroupIdentifier)
    ) private var keyboardRecordsForGateway = true
    @AppStorage(
        AppleSpeechRoute.selectedKey,
        store: UserDefaults(suiteName: AppConfiguration.appGroupIdentifier)
    ) private var appleSpeechRoute = false
    @AppStorage("gatewayURL") private var gatewayURL = ""
    @AppStorage(GatewayStatusPreferences.maximumDurationKey)
    private var gatewayMaximumDuration = 0
    @AppStorage(GatewayStatusPreferences.maximumDurationBaseURLKey)
    private var gatewayMaximumDurationBaseURL = ""
    @AppStorage(
        LocalTranscriptionPreferences.vocabularyKey,
        store: UserDefaults(suiteName: AppConfiguration.appGroupIdentifier)
    ) private var savedCustomVocabulary = ""
    @AppStorage(
        LocalTranscriptionPreferences.nearbyTextKey,
        store: UserDefaults(suiteName: AppConfiguration.appGroupIdentifier)
    ) private var usesNearbyText = true
    @State private var customVocabularyDraft = ""
    @AppStorage(
        LocalTranscriptionPreferences.replacementsKey,
        store: UserDefaults(suiteName: AppConfiguration.appGroupIdentifier)
    ) private var replacementsData = Data()
    @AppStorage(
        CorrectionLearningPreferences.suggestionsKey,
        store: UserDefaults(suiteName: AppConfiguration.appGroupIdentifier)
    ) private var correctionSuggestionsData = Data()
    @AppStorage(
        CorrectionLearningPreferences.enabledKey,
        store: UserDefaults(suiteName: AppConfiguration.appGroupIdentifier)
    ) private var learnsFromCorrections = true
    /// A `List` row re-runs `onAppear` when it scrolls back into view, and
    /// reloading the draft there would throw away a half-typed word.
    @State private var hasLoadedVocabularyDraft = false

    @State private var learnMore: LearnMoreTopic?

    /// Four questions — how your words come out, which language, how
    /// recording behaves, which words to spell your way — instead of ten
    /// sections. Each control says what it does in one line; the rules and
    /// exceptions are behind each section's ⓘ.
    var body: some View {
        List {
            outputSection
            fieldStylesSection
            languageSection
            recordingSection
            customWordsSection
        }
        .navigationTitle("Dictation")
        .navigationBarTitleDisplayMode(.inline)
        // On the List: a presenter on a section is rebuilt with it.
        .sheet(item: $learnMore) { LearnMoreSheet(topic: $0) }
    }

    private var outputSection: some View {
        Section {
            Toggle(isOn: $autoInsertTranscripts) {
                SettingLabel(
                    "Insert automatically",
                    detail: autoInsertTranscripts
                        ? "Text goes in as soon as it's ready."
                        : "The keyboard waits for you to tap Insert."
                )
            }
            Picker(selection: $writingStyleRawValue) {
                ForEach(WritingStyle.allCases) { style in
                    Label(style.displayName, systemImage: style.symbolName)
                        .tag(style.rawValue)
                }
            } label: {
                Text("Writing style")
            }
            // The style shown working rather than described: the sample is
            // the real styler's output for that style.
            Text("“\(selectedWritingStyle.example)”")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel("Sample: \(selectedWritingStyle.example)")
            Toggle(isOn: $repairSpeech) {
                SettingLabel("Clean up speech", detail: "Drops “um”, “uh” and false starts.")
            }
            Toggle(isOn: $spokenPunctuation) {
                SettingLabel("Spoken punctuation", detail: "Say “comma”, “period” or “new line”. English only.")
            }
            Toggle(isOn: $spokenLists) {
                SettingLabel(
                    "Format spoken lists and commands",
                    detail: "“first … second …” becomes a numbered list; “scratch that” removes the last sentence. English only."
                )
            }
            FixGrammarToggle(
                store: coordinator.grammarModel, grammar: coordinator.grammar, style: selectedWritingStyle
            )
            Toggle(isOn: $numbersAsDigits) {
                SettingLabel("Write numbers as digits", detail: "“six pm” becomes “6 pm”. English only.")
            }
            // Hidden rather than disabled while digits are off: it only
            // changes how digits are written.
            if numbersAsDigits {
                Toggle(isOn: $smallNumbersAsWords) {
                    SettingLabel(
                        "Spell out one to nine",
                        detail: "“two ideas” stays as said; “5 pm” and “23 chairs” stay digits."
                    )
                }
            }
            Toggle(isOn: $spokenEmoji) {
                SettingLabel("Spoken emoji", detail: "“crying emoji” becomes 😭.")
            }
        } header: {
            LearnMoreHeader(title: "Output", topic: SettingsHelp.output, presented: $learnMore)
        }
    }

    /// The keyboard's answer to "Casual in chats, Formal elsewhere". iOS does
    /// not tell a keyboard which app it is in, so a style follows the kind of
    /// field instead (``DictationFieldKind``). Nothing set means the one above.
    private var fieldStylesSection: some View {
        Section {
            fieldStylePicker(.chat, selection: $chatStyleRawValue)
            fieldStylePicker(.search, selection: $searchStyleRawValue)
            fieldStylePicker(.address, selection: $addressStyleRawValue)
        } header: {
            Text("Style by field")
        } footer: {
            Text("A field's own style wins over the one above. Choosing a style on the keyboard while in such a field changes that field's style.")
        }
    }

    private func fieldStylePicker(_ kind: DictationFieldKind, selection: Binding<String>) -> some View {
        Picker(selection: selection) {
            Text("Same as everywhere").tag("")
            ForEach(WritingStyle.allCases) { style in
                Label(style.displayName, systemImage: style.symbolName)
                    .tag(style.rawValue)
            }
        } label: {
            SettingLabel(kind.displayName, detail: kind.detail)
        }
    }

    private var selectedQuickDictationDuration: QuickDictationDuration {
        QuickDictationDuration(rawValue: quickDictationDurationRawValue) ?? .tenMinutes
    }

    private var recordingSection: some View {
        Section {
            Toggle(isOn: $quickDictationEnabled) {
                SettingLabel(
                    "Keep Quick Dictation ready",
                    detail: "Dictate starts without opening vocaphone. The orange dot shows while it's on."
                )
            }
            .onChange(of: quickDictationEnabled) { _, enabled in
                coordinator.setQuickDictationEnabled(enabled)
            }
            // Hidden rather than disabled when the feature is off: a greyed-out
            // duration for a window that will never open is noise.
            if quickDictationEnabled {
                Picker("Stay ready for", selection: $quickDictationDurationRawValue) {
                    ForEach(QuickDictationDuration.allCases) { duration in
                        Text(duration.displayName).tag(duration.rawValue)
                    }
                }
                .onChange(of: quickDictationDurationRawValue) { _, rawValue in
                    guard let duration = QuickDictationDuration(rawValue: rawValue) else { return }
                    coordinator.setQuickDictationDuration(duration)
                }
            }
            // Only the gateway route: on-device models do not fit in a keyboard,
            // and Apple's route always records in the keyboard.
            if !localTranscriptionEnabled, !appleSpeechRoute {
                Toggle(isOn: $keyboardRecordsForGateway) {
                    SettingLabel(
                        "Record in the keyboard",
                        detail: "When Quick Dictation isn't ready, the keyboard records and sends "
                            + "your dictation to your gateway without opening vocaphone."
                    )
                }
            }
            Picker("Microphone", selection: $microphonePreferenceRawValue) {
                ForEach(MicrophonePreference.allCases) { preference in
                    Text(preference.displayName).tag(preference.rawValue)
                }
            }
            .disabled(!coordinator.canChangeMicrophone)
            .onChange(of: microphonePreferenceRawValue) { _, rawValue in
                guard let preference = MicrophonePreference(rawValue: rawValue) else { return }
                coordinator.setMicrophonePreference(preference)
            }
            LabeledContent("In use", value: coordinator.microphoneStatusLabel)
            Toggle("Start and stop sounds", isOn: $recordingSoundsEnabled)
            Toggle(isOn: $stopAfterPause) {
                SettingLabel("Stop after a pause", detail: "Finishes after three seconds of quiet.")
            }
            Picker("Maximum recording length", selection: $maximumRecordingLengthRawValue) {
                ForEach(MaximumRecordingLength.allCases) { length in
                    Text(length.displayName).tag(length.rawValue)
                }
            }
            Toggle(isOn: $liveWords) {
                SettingLabel(
                    "Show words while speaking",
                    detail: "The keyboard shows what it heard at each pause. On-device models only."
                )
            }
        } header: {
            LearnMoreHeader(
                title: "Recording",
                topic: SettingsHelp.recording(quickDictation: selectedQuickDictationDuration.settingsFooter),
                presented: $learnMore
            )
        } footer: {
            if let gatewayLengthNote {
                Text(gatewayLengthNote)
            }
        }
    }

    /// Said only when the gateway is the route in use and will stop a
    /// recording before the length chosen above.
    private var gatewayLengthNote: String? {
        guard !localTranscriptionEnabled,
              let url = GatewayEndpoint.validatedURL(from: gatewayURL)
        else { return nil }
        return RecordingLengthLimit.gatewayNote(
            choice: MaximumRecordingLength(rawValue: maximumRecordingLengthRawValue) ?? .default,
            gatewayReportedSeconds: GatewayStatusPreferences.reportedMaximumDuration(
                storedSeconds: gatewayMaximumDuration,
                storedBaseURL: gatewayMaximumDurationBaseURL,
                currentBaseURL: url
            )
        )
    }

    /// One row that pushes to the full list, the way a `Picker` behaves in a
    /// form. Listing every language inline buried every setting below it, and
    /// a `Picker` cannot grey out the ones the loaded model cannot honour.
    private var languageSection: some View {
        Section {
            NavigationLink {
                TranscriptionLanguageList(selection: $transcriptionLanguageRawValue)
            } label: {
                LabeledContent("Language", value: selectedLanguage.displayName)
            }
            // Kept next to Language and never hidden. A row that disappears for
            // most models would leave the question unanswered, and "Not
            // supported by this model" is exactly the answer people arrive
            // looking for. It only pushes when there is something to pick:
            // a list with every row greyed out was a dead end.
            if canTranslate {
                NavigationLink {
                    TranscriptionLanguageList(
                        selection: $translateToRawValue,
                        mode: .translation
                    )
                } label: {
                    translateToRow
                }
            } else {
                translateToRow
            }
            // Only where Chinese can come out: a pinned English speaker has no
            // use for a row about Chinese characters.
            if showsChineseScript {
                Picker(selection: $chineseScriptRawValue) {
                    ForEach(ChineseScript.allCases) { script in
                        Text(script.displayName).tag(script.rawValue)
                    }
                } label: {
                    SettingLabel("Chinese characters", detail: selectedChineseScript.detail)
                }
                .onChange(of: chineseScriptRawValue) { _, rawValue in
                    if ChineseScript(rawValue: rawValue) != .unchanged {
                        TraditionalChinese.warm()
                    }
                }
            }
            if showsSerbianLatin {
                Toggle(isOn: $serbianLatin) {
                    SettingLabel(
                        "Serbian in Latin letters",
                        detail: "\"Добар дан\" comes out as \"Dobar dan\"."
                    )
                }
            }
            if selectedLanguage == .hindi {
                Toggle(isOn: $hinglish) {
                    SettingLabel(
                        "Hinglish",
                        detail: "Hindi in Latin letters, as people text it: \"kal 5 baje milte hain\". English words stay English."
                    )
                }
            }
        } header: {
            Text("Language")
        } footer: {
            VStack(alignment: .leading, spacing: VocaMetrics.related) {
                // Every line of `detail` is about a gateway's model; on this
                // iPhone the language list itself shows what the model hears.
                if !LocalTranscriptionPreferences.enabled {
                    Text(selectedLanguage.detail)
                }
                if !canTranslate, let reason = translationRestriction {
                    Text(reason)
                }
            }
        }
    }

    private var translationTargets: Set<String> {
        KeyboardPreferences.activeModelTranslationTargets
    }

    private var canTranslate: Bool {
        ModelTranslationSupport.isSupported(translationTargets)
    }

    /// Why the row does not open, in one sentence. The full explanation is on
    /// the list itself, which a model that can translate still pushes to.
    private var translationRestriction: String? {
        LocalTranscriptionPreferences.enabled
            ? "This model can't translate. Canary and the multilingual Whisper models can."
            : "Translation needs an on-device model."
    }

    private var translateToRow: some View {
        LabeledContent(
            "Translate to",
            value: ModelTranslationSupport.summary(
                storedTranslateTo,
                targets: translationTargets,
                onDevice: LocalTranscriptionPreferences.enabled,
                needsExplicitSource: KeyboardPreferences.activeModelTranslationNeedsSource,
                sourceIsAutomatic: KeyboardPreferences.effectiveTranscriptionLanguage
                    == .automatic
            )
        )
    }

    /// Saved on request rather than on every keystroke: the terms are parsed at
    /// inference time, and a half-typed name being persisted mid-word is a
    /// spelling nobody asked to be biased toward.
    private var customWordsSection: some View {
        Section {
            TextEditor(text: $customVocabularyDraft)
                .frame(minHeight: 88)
                .font(.body)
            Button("Save words") { savedCustomVocabulary = customVocabularyDraft }
                .disabled(customVocabularyDraft == savedCustomVocabulary)
            NavigationLink {
                ReplacementsSettingsView()
            } label: {
                LabeledContent("Replacements", value: replacementCountDetail)
            }
            Toggle(isOn: $usesNearbyText) {
                SettingLabel(
                    "Use nearby text for spelling",
                    detail: "Names in the text around the cursor are listened for and spelled as written there. Only those names reach vocaphone, and they are forgotten when the dictation ends."
                )
            }
            NavigationLink {
                CorrectionSuggestionsSettingsView()
            } label: {
                LabeledContent("Suggested", value: suggestionCountDetail)
            }
        } header: {
            LearnMoreHeader(title: "Custom words", topic: SettingsHelp.customWords, presented: $learnMore)
        } footer: {
            let terms = CustomVocabulary.terms(customVocabularyDraft)
            if terms.isEmpty {
                Text("Names and jargon to spell your way, one per line.")
            } else if let unsupported = unsupportedVocabularyModel {
                Text("\(terms.count) word\(terms.count == 1 ? "" : "s"). \(unsupported) fixes only close matches.")
            } else {
                Text("\(terms.count) word\(terms.count == 1 ? "" : "s") will be spelled your way.")
            }
        }
        .onAppear {
            guard !hasLoadedVocabularyDraft else { return }
            customVocabularyDraft = savedCustomVocabulary
            hasLoadedVocabularyDraft = true
        }
        // A word added from Suggested lands in the saved list; a draft with no
        // edits of its own follows it, so "Save words" cannot write it away.
        .onChange(of: savedCustomVocabulary) { old, new in
            if customVocabularyDraft == old { customVocabularyDraft = new }
        }
    }

    private var suggestionCountDetail: String {
        guard learnsFromCorrections else { return "Off" }
        let count = CorrectionSuggestion.decode(correctionSuggestionsData).count
        return count == 0 ? "None" : "\(count)"
    }

    private var replacementCountDetail: String {
        let count = WordReplacement.decode(replacementsData).count
        return count == 0 ? "None" : "\(count)"
    }

    /// The selected on-device model when it cannot take a vocabulary, so the
    /// word list can say so instead of silently doing nothing.
    private var unsupportedVocabularyModel: String? {
        guard LocalTranscriptionPreferences.enabled,
              let descriptor = LocalModelCatalog.descriptor(
                  for: LocalTranscriptionPreferences.modelIdentifier
              ),
              !descriptor.supportsCustomVocabulary
        else { return nil }
        return descriptor.displayName
    }

    private var selectedWritingStyle: WritingStyle {
        WritingStyle(rawValue: writingStyleRawValue) ?? .casual
    }

    /// Read back out of the `@AppStorage` value rather than through
    /// `KeyboardPreferences`, exactly as `selectedWritingStyle` is.
    ///
    /// This is not a style preference. SwiftUI invalidates a view from the
    /// dynamic properties its body *reads*, and a static accessor is not one:
    /// `KeyboardPreferences.effectiveTranscriptionLanguage` reaches the same
    /// `UserDefaults` by a route SwiftUI cannot see, so a row that read it kept
    /// showing the previous language until something unrelated redrew the
    /// screen. Passing `$transcriptionLanguageRawValue` to the picker is not a
    /// read — it hands over the projected binding — so the property was written
    /// on every pick and never once observed here.
    private var selectedLanguage: TranscriptionLanguage {
        ModelLanguageSupport.resolve(
            TranscriptionLanguage(rawValue: transcriptionLanguageRawValue) ?? .automatic,
            modelLanguages: KeyboardPreferences.activeModelLanguages
        )
    }

    private var selectedChineseScript: ChineseScript {
        ChineseScript(rawValue: chineseScriptRawValue) ?? .unchanged
    }

    private var showsChineseScript: Bool {
        [.automatic, .mandarinChinese, .cantonese].contains(selectedLanguage)
            || selectedChineseScript != .unchanged
    }

    /// With Automatic, only for someone who has Serbian on this iPhone: nobody
    /// else has a use for the row.
    private var showsSerbianLatin: Bool {
        selectedLanguage == .serbian || serbianLatin
            || (selectedLanguage == .automatic && KeyboardInputLanguages.spoken.contains {
                LocalModelCatalog.normalizedLanguageCode($0) == "sr"
            })
    }

    /// The stored target, before resolving: `ModelTranslationSupport.summary`
    /// does its own resolving, and needs to tell "Off" from a pick the current
    /// model cannot honour.
    private var storedTranslateTo: TranscriptionLanguage {
        TranscriptionLanguage(rawValue: translateToRawValue) ?? ModelTranslationSupport.off
    }

}

// MARK: - Transcription

struct TranscriptionSettingsView: View {
    @Environment(RecordingCoordinator.self) private var coordinator
    @AppStorage("gatewayURL") private var gatewayURL = ""
    @AppStorage(GatewayStatusPreferences.engineKey) private var gatewayEngine = ""
    @AppStorage(GatewayStatusPreferences.engineReadyKey)
    private var gatewayEngineReady = false
    @AppStorage(
        LocalTranscriptionPreferences.enabledKey,
        store: UserDefaults(suiteName: AppConfiguration.appGroupIdentifier)
    ) private var localTranscriptionEnabled = false
    @AppStorage(
        LocalTranscriptionPreferences.qualityKey,
        store: UserDefaults(suiteName: AppConfiguration.appGroupIdentifier)
    ) private var transcriptionQualityRawValue = TranscriptionQuality.default.rawValue
    @AppStorage(
        AppleSpeechRoute.selectedKey,
        store: UserDefaults(suiteName: AppConfiguration.appGroupIdentifier)
    ) private var appleSpeechRoute = false
    @State private var engineReloadTask: Task<Void, Never>?
    @State private var engineReloadError: String?

    private var source: TranscriptionSourceStatus { coordinator.transcriptionSource }

    /// The engine the accuracy control is currently describing. Whisper is the
    /// safe default: it is the engine the setting has always applied to.
    private var selectedLocalEngine: LocalModelEngine {
        LocalTranscriptionPreferences.modelIdentifier
            .flatMap(LocalModelCatalog.descriptor(for:))?
            .engine ?? .whisperKit
    }

    /// Whether changing accuracy would build a different recognizer at all.
    private var selectedLocalEngineVariesWithQuality: Bool {
        guard let descriptor = LocalTranscriptionPreferences.modelIdentifier
            .flatMap(LocalModelCatalog.descriptor(for:))
        else { return true }
        guard descriptor.engine == .sherpaOnnx else { return true }
        return descriptor.sherpaFamily?.nativeConfigVariesWithQuality ?? true
    }

    var body: some View {
        List {
            routeSection
            if route == .apple {
                appleSpeechSection
            } else if localTranscriptionEnabled {
                onDeviceSections
            } else {
                gatewaySection
            }
            Section {
                NavigationLink("How it works") { HowItWorksView() }
            }
        }
        // What the page chooses, rather than the process it configures.
        .navigationTitle("Voice model")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: localTranscriptionEnabled) { _, _ in
            coordinator.refreshSetupStatus()
        }
        .onChange(of: appleSpeechRoute) { _, _ in
            AppleSpeechModels.shared.prepare()
            coordinator.refreshSetupStatus()
        }
        .onChange(of: AppleSpeechModels.shared.status) { _, _ in
            coordinator.refreshSetupStatus()
        }
    }

    /// The three sources. Apple's is stored apart from the other two, so
    /// leaving it returns to whichever of them was chosen before.
    private enum Route: Hashable { case onDevice, gateway, apple }

    private var route: Route {
        if appleSpeechRoute, AppleSpeechRoute.isSupported { return .apple }
        return localTranscriptionEnabled ? .onDevice : .gateway
    }

    private func choose(_ route: Route) {
        switch route {
        case .apple:
            appleSpeechRoute = true
        case .onDevice:
            appleSpeechRoute = false
            localTranscriptionEnabled = true
        case .gateway:
            appleSpeechRoute = false
            localTranscriptionEnabled = false
        }
    }

    /// Apple's model has no choices of its own: only whether it is here.
    private var appleSpeechSection: some View {
        Section {
            Text("Apple's on-device speech recognition transcribes your dictations, in the app and in the "
                + "keyboard. The keyboard dictates with it without opening vocaphone whenever Quick Dictation "
                + "isn't ready. It follows your dictation language; Apple downloads its model when vocaphone "
                + "opens.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        } header: {
            Text("Apple speech recognition")
        }
    }

    /// Switching routes never discards the other one's configuration: the
    /// gateway address and token stay in place, and a downloaded model stays
    /// downloaded, so the switch is reversible in one tap.
    private var routeSection: some View {
        Section {
            Picker(
                "Speech to text",
                selection: Binding(get: { route }, set: { choose($0) })
            ) {
                Text("On this iPhone").tag(Route.onDevice)
                Text("Your gateway").tag(Route.gateway)
                // iOS 26 and later: `SpeechAnalyzer`.
                if AppleSpeechRoute.isSupported {
                    Text("Apple").tag(Route.apple)
                }
            }
            .pickerStyle(.segmented)

            VocaStatusLine(
                status: source.isReady ? .ready : .attention,
                title: source.title,
                detail: source.readinessDetail
            )
            .padding(.vertical, VocaMetrics.tight)
        } header: {
            Text("Source")
        } footer: {
            Text(source.boundaryDetail)
        }
    }

    /// How models run and are checked lives on How it works; the model list's
    /// own footer already says every one runs offline.
    @ViewBuilder private var onDeviceSections: some View {
        LocalModelPicker(
            manager: coordinator.localModels,
            onChange: {
                coordinator.refreshSetupStatus()
            },
            guidanceLanguage: KeyboardPreferences.transcriptionLanguage.rawValue
        )

        // On-device only: a gateway picks its own model, so there is nothing
        // to pair a language with.
        FavouriteLanguagesSection(
            manager: coordinator.localModels,
            onChange: { coordinator.refreshSetupStatus() }
        )

        Section {
            Picker("Accuracy", selection: $transcriptionQualityRawValue) {
                ForEach(TranscriptionQuality.allCases) { quality in
                    Text(quality.displayName).tag(quality.rawValue)
                }
            }
            .pickerStyle(.segmented)
            .onChange(of: transcriptionQualityRawValue) { _, _ in
                // Only where the setting reaches the native config. Rebuilding a
                // several-hundred-megabyte graph to produce a byte-identical one
                // is a long "Loading…" and a peak-memory spike for nothing.
                guard selectedLocalEngineVariesWithQuality else { return }
                reloadLocalEngine()
            }
            if let loading = coordinator.localModels.loadingMessage {
                Text(loading).foregroundStyle(.secondary)
            }
            // Reported rather than swallowed: rebuilding the engine is the one
            // thing this control does, and a silent failure here looks like the
            // setting having no effect.
            if let engineReloadError {
                Text(engineReloadError).foregroundStyle(Color.vocaError)
            }
        } header: {
            Text("Accuracy")
        } footer: {
            Text(selectedTranscriptionQuality.detail(for: selectedLocalEngine))
        }
    }

    private var gatewaySection: some View {
        Section {
            NavigationLink {
                GatewaySetupView()
            } label: {
                LabeledContent {
                    Text(gatewayEngineReady ? "Ready" : "Not ready")
                } label: {
                    Text("Gateway")
                    Text(gatewayURL.isEmpty ? "Not configured" : gatewayURL)
                        .font(.footnote)
                }
            }

            if !gatewayEngine.isEmpty {
                LabeledContent("Speech-to-text model") {
                    Text(gatewayEngine)
                        .font(.footnote.monospaced())
                        .textSelection(.enabled)
                }
            }

            if let dashboardURL = GatewayEndpoint.validatedURL(from: gatewayURL) {
                Link(destination: dashboardURL) {
                    Label("Open web dashboard", systemImage: "arrow.up.right.square")
                }
            }
        } header: {
            Text("Gateway")
        } footer: {
            Text("A server you run yourself. Choose its model in its web dashboard.")
        }
    }

    private var selectedTranscriptionQuality: TranscriptionQuality {
        TranscriptionQuality.fromStored(transcriptionQualityRawValue)
    }

    /// A sherpa engine has its decoding method baked in, so changing the
    /// accuracy rebuilds it — but only one that is already loaded, and never a
    /// Whisper engine, which takes its decoding options per call. See
    /// `LocalModelManager.reloadForAccuracyChange`: this control must not be
    /// what pulls a speech-to-text model into memory.
    private func reloadLocalEngine() {
        engineReloadError = nil
        engineReloadTask?.cancel()
        engineReloadTask = Task { @MainActor in
            do {
                try await coordinator.localModels.reloadForAccuracyChange(
                    language: KeyboardPreferences.effectiveTranscriptionLanguage.rawValue
                )
            } catch is CancellationError {
                // Superseded by a later pick.
            } catch {
                engineReloadError = "The loaded model could not be rebuilt at this "
                    + "accuracy: \(error.localizedDescription). The next dictation "
                    + "will load it again."
            }
            engineReloadTask = nil
        }
    }
}

// MARK: - Privacy and permissions

struct PrivacySettingsView: View {
    @Environment(RecordingCoordinator.self) private var coordinator
    @AppStorage(
        LocalTranscriptionPreferences.transcriptRetentionKey,
        store: UserDefaults(suiteName: AppConfiguration.appGroupIdentifier)
    ) private var retentionRawValue = TranscriptRetention.default.rawValue
    @State private var isConfirmingDeleteAll = false
    @State private var isDeletingAll = false
    @State private var deleteAllError: String?

    private var retention: TranscriptRetention {
        TranscriptRetention.fromStored(retentionRawValue)
    }

    var body: some View {
        List {
            Section {
                VocaStatusLine(
                    status: microphoneStatus,
                    title: "Microphone",
                    detail: coordinator.setupStatus.detail(for: .microphone)
                )
                .padding(.vertical, VocaMetrics.tight)

                switch coordinator.microphoneAccess {
                case .undetermined:
                    Button("Continue") {
                        coordinator.requestMicrophonePermission()
                    }
                case .denied:
                    // iOS shows its permission alert only once, so re-prompting
                    // here would do nothing at all.
                    Button("Open iOS Settings", action: openSystemSettings)
                case .granted:
                    EmptyView()
                }
            } header: {
                Text("Permissions")
            } footer: {
                Text(
                    "Recording always happens in this app. An iOS keyboard extension "
                        + "cannot use the microphone at all."
                )
            }

            Section {
                VocaStatusLine(
                    status: coordinator.setupStatus.keyboard.isReady ? .ready : .attention,
                    title: "Keyboard and Full Access",
                    detail: coordinator.setupStatus.detail(for: .keyboard)
                )
                .padding(.vertical, VocaMetrics.tight)
                Button("Open iOS Settings", action: openSystemSettings)
            } footer: {
                VStack(alignment: .leading, spacing: VocaMetrics.related) {
                    Text(AppConfiguration.fullAccessSettingsPath)
                    Text("Full Access lets the keyboard talk to this app. It can't use the microphone or send what you type.")
                }
            }

            Section {
                LabeledContent(
                    "Audio",
                    value: coordinator.transcriptionSource.selected == .onDevice
                        ? "Never leaves this iPhone"
                        : "Sent to your gateway only"
                )
                Picker("Keep transcripts", selection: $retentionRawValue) {
                    ForEach(TranscriptRetention.allCases) { option in
                        Text(option.displayName).tag(option.rawValue)
                    }
                }
                Button(role: .destructive) {
                    isConfirmingDeleteAll = true
                } label: {
                    Label("Delete all transcripts", systemImage: "trash")
                }
                .disabled(isDeletingAll || !coordinator.canDeleteAllTranscripts)
            } header: {
                Text("What is kept")
            } footer: {
                VStack(alignment: .leading, spacing: VocaMetrics.related) {
                    Text(retention.detail)
                    Text("Audio is deleted once it's transcribed.")
                    if !coordinator.canDeleteAllTranscripts && !isDeletingAll {
                        Text("Finish the current dictation before deleting transcripts.")
                    }
                }
            }

            // Next to "What is kept" rather than under Diagnostics: both answer
            // "what does this app keep or send", which is the question someone
            // is holding when they come looking for either.
            UsageReportingSettingsSection()

            Section {
                LabeledContent("Typing suggestions", value: "On this iPhone")
            } header: {
                Text("What the keyboard sees")
            } footer: {
                // The sentence users fear, answered where the claim is made.
                Text("Nothing you type is sent anywhere, not even to your gateway.")
            }

            // The full technical account, for anyone who wants to check the
            // one-line claims above.
            Section {
                NavigationLink("How it works") { HowItWorksView() }
            }
        }
        .navigationTitle("Privacy")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(
            "Delete every transcript?",
            isPresented: $isConfirmingDeleteAll,
            titleVisibility: .visible
        ) {
            Button("Delete all", role: .destructive) {
                isDeletingAll = true
                Task {
                    defer { isDeletingAll = false }
                    do {
                        try await coordinator.deleteAllTranscripts()
                    } catch SharedStoreError.sessionInProgress {
                        deleteAllError = "Finish the current dictation, then try again."
                    } catch {
                        deleteAllError = "Some transcript files could not be removed. Try again."
                    }
                }
            }
            Button("Keep", role: .cancel) {}
        } message: {
            Text(
                "Every transcript is removed from this iPhone and cannot be "
                    + "recovered. Your settings and downloaded models are not affected."
            )
        }
        .alert(
            "Could not delete all transcripts",
            isPresented: Binding(
                get: { deleteAllError != nil },
                set: { if !$0 { deleteAllError = nil } }
            )
        ) {
            Button("OK", role: .cancel) { deleteAllError = nil }
        } message: {
            Text(deleteAllError ?? "")
        }
    }

    private var microphoneStatus: VocaStatus {
        switch coordinator.microphoneAccess {
        case .granted: .ready
        case .denied: .failed
        case .undetermined: .attention
        }
    }

    private func openSystemSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}

// MARK: - Diagnostics

struct DiagnosticsSettingsView: View {
    @State private var diagnosticExportURL: URL?
    @State private var isSharingDiagnostics = false
    @State private var diagnosticsStatus: String?
    @State private var isConfirmingClear = false

    var body: some View {
        List {
            Section {
                NavigationLink("How it works") { HowItWorksView() }
            }

            Section {
                LabeledContent("Version", value: Self.versionSummary)
            } header: {
                Text("Build")
            }

            Section {
                Button {
                    exportDiagnostics()
                } label: {
                    Label("Export diagnostics", systemImage: "square.and.arrow.up")
                }
            } header: {
                Text("Diagnostics")
            } footer: {
                VStack(alignment: .leading, spacing: VocaMetrics.related) {
                    // What it holds, then what it never does — the second half
                    // is the sentence someone sharing a log needs to see.
                    Text(
                        "Up to seven days of app events and errors. Never transcripts, "
                            + "typing, audio, addresses or credentials."
                    )
                    if let diagnosticsStatus { Text(diagnosticsStatus) }
                }
            }

            // Destructive actions live in their own group at the bottom, away
            // from anything routine, and confirm before they run.
            Section {
                Button(role: .destructive) {
                    isConfirmingClear = true
                } label: {
                    Label("Clear diagnostics", systemImage: "trash")
                }
            } header: {
                Text("Reset")
            } footer: {
                Text("Clearing the diagnostic log cannot be undone. Transcripts are not affected.")
            }
        }
        .navigationTitle("Help and diagnostics")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(
            "Clear the diagnostic log?",
            isPresented: $isConfirmingClear,
            titleVisibility: .visible
        ) {
            Button("Clear diagnostics", role: .destructive) {
                DiagnosticLog.clear()
                diagnosticsStatus = "Diagnostics cleared."
            }
            Button("Keep", role: .cancel) {}
        }
        .sheet(isPresented: $isSharingDiagnostics, onDismiss: removeDiagnosticExport) {
            if let diagnosticExportURL {
                DiagnosticShareSheet(activityItems: [diagnosticExportURL])
            }
        }
    }

    private static var versionSummary: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "—"
        let build = info?["CFBundleVersion"] as? String ?? "—"
        return "\(version) (\(build))"
    }

    private func exportDiagnostics() {
        do {
            diagnosticExportURL = try DiagnosticLog.makeExportFile()
            diagnosticsStatus = nil
            isSharingDiagnostics = true
        } catch {
            DiagnosticLog.record(.operationFailed, metadata: .error(.diagnosticExportFailed))
            diagnosticsStatus = "The diagnostic export could not be prepared."
        }
    }

    private func removeDiagnosticExport() {
        if let diagnosticExportURL {
            try? FileManager.default.removeItem(at: diagnosticExportURL)
        }
        diagnosticExportURL = nil
    }
}

private struct DiagnosticShareSheet: UIViewControllerRepresentable {
    let activityItems: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }

    func updateUIViewController(
        _ uiViewController: UIActivityViewController,
        context: Context
    ) {}
}

/// The full language list, reached from Dictation settings. Search matters at 54
/// entries, and the ones the loaded model cannot honour are grouped at the
/// bottom and greyed rather than hidden: a language that simply disappears reads
/// as unsupported by the app, when the fix is to change the model.
struct TranscriptionLanguageList: View {

    /// Which of the two language questions this list is asking.
    ///
    /// The rows, the search and the greying are identical; what differs is the
    /// title, what the first row means, which languages are selectable and what
    /// the footer says. Keeping them one view is what stops the two questions
    /// drifting apart in the ways that made them look like one setting in the
    /// first place.
    enum Mode {
        /// The language being spoken, which is what a decoder is told.
        case spoken
        /// The language the transcript should come back in.
        case translation
    }

    @Binding var selection: String
    var mode: Mode = .spoken
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var translating: Bool { mode == .translation }
    private var modelLanguages: Set<String> { KeyboardPreferences.activeModelLanguages }
    private var detectsLanguage: Bool { KeyboardPreferences.activeModelDetectsLanguage }
    private var translationTargets: Set<String> {
        KeyboardPreferences.activeModelTranslationTargets
    }

    // Searched against the label actually on the row: "Don't translate" is not
    // findable by typing "automatic", and should not be.
    private func matches(_ language: TranscriptionLanguage) -> Bool {
        ModelTranslationSupport.matchesQuery(query, language: language, translating: translating)
    }

    private func isSelectable(_ language: TranscriptionLanguage) -> Bool {
        translating
            ? ModelTranslationSupport.isSelectable(language, targets: translationTargets)
            : ModelLanguageSupport.isSelectable(language, modelLanguages: modelLanguages)
    }

    /// `.automatic` is the shared enum's way of storing "no choice", and in the
    /// translation list the absence of a choice is not language detection but
    /// no translation at all.
    private func label(_ language: TranscriptionLanguage) -> String {
        translating && language == ModelTranslationSupport.off
            ? ModelTranslationSupport.offLabel
            : language.displayName
    }

    private var footer: String? {
        translating
            ? ModelTranslationSupport.restriction(
                translationTargets,
                onDevice: LocalTranscriptionPreferences.enabled,
                needsExplicitSource: KeyboardPreferences.activeModelTranslationNeedsSource,
                sourceIsAutomatic: KeyboardPreferences.effectiveTranscriptionLanguage == .automatic
            )
            : ModelLanguageSupport.restriction(
                modelLanguages: modelLanguages,
                detectsLanguageAutomatically: detectsLanguage,
                canTranslate: ModelTranslationSupport.isSupported(translationTargets),
                onDevice: LocalTranscriptionPreferences.enabled,
                automaticListensFor: KeyboardPreferences.automaticListensFor(
                    spoken: KeyboardInputLanguages.spoken
                )
            )
    }

    private var checked: TranscriptionLanguage {
        let stored = TranscriptionLanguage(rawValue: selection) ?? .automatic
        return translating
            ? ModelTranslationSupport.resolve(stored, targets: translationTargets)
            : ModelLanguageSupport.resolve(stored, modelLanguages: modelLanguages)
    }

    private var available: [TranscriptionLanguage] {
        TranscriptionLanguage.allCases.filter { matches($0) && isSelectable($0) }
    }

    private var unavailable: [TranscriptionLanguage] {
        TranscriptionLanguage.allCases.filter { matches($0) && !isSelectable($0) }
    }

    var body: some View {
        List {
            if !available.isEmpty {
                Section {
                    ForEach(available) { language in
                        row(language, selectable: true)
                    }
                } footer: {
                    if let footer {
                        Text(footer)
                    }
                }
            }
            if !unavailable.isEmpty {
                Section("Needs a different model") {
                    ForEach(unavailable) { language in
                        row(language, selectable: false)
                    }
                }
            }
            if available.isEmpty && unavailable.isEmpty {
                Text("No language matches “\(query)”.")
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle(translating ? "Translate to" : "Language")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "Search languages")
    }

    private func row(_ language: TranscriptionLanguage, selectable: Bool) -> some View {
        Button {
            selection = language.rawValue
            // Recents feed the keyboard's short spoken-language menu, which a
            // translation target has no place in.
            if !translating {
                KeyboardPreferences.noteTranscriptionLanguageUse(language)
            }
            dismiss()
        } label: {
            HStack {
                Text(label(language))
                    .foregroundStyle(selectable ? .primary : .secondary)
                Spacer()
                // Ticks what is in force, so the mark never sits on a row the
                // loaded model cannot honour.
                if language == checked {
                    Image(systemName: "checkmark")
                        .foregroundStyle(.tint)
                        .accessibilityLabel("Selected")
                }
            }
        }
        .disabled(!selectable)
    }
}

// MARK: - Snippets

/// A trigger typed while dictating that expands into the longer text beside
/// it — a signature, an address, anything worth saying shorter.
struct SnippetsSettingsView: View {
    @State private var snippets: [Snippet] = SnippetStore.snippets
    @State private var isAddingSnippet = false
    @State private var editing: Snippet?
    @State private var starting: SnippetStarter?

    /// The snippets nearly everyone ends up making, offered on an empty list
    /// so the feature explains itself by being one tap from working.
    private struct SnippetStarter: Identifiable {
        let trigger: String
        let example: String
        var id: String { trigger }
    }

    private static let starters = [
        SnippetStarter(trigger: "my email", example: "you@example.com"),
        SnippetStarter(trigger: "my address", example: "1 Market Street, Springfield"),
        SnippetStarter(trigger: "my phone number", example: "+1 555 0100"),
    ]

    var body: some View {
        List {
            if snippets.isEmpty {
                Section {
                    ForEach(Self.starters) { starter in
                        Button {
                            starting = starter
                        } label: {
                            Label("“\(starter.trigger)”", systemImage: "plus.circle")
                        }
                    }
                } header: {
                    Text("Start with one")
                } footer: {
                    Text("Say “my email” while dictating and vocaphone types your address.")
                }
            } else {
                Section {
                    ForEach(snippets) { snippet in
                        SnippetRow(snippet: snippet) { editing = snippet }
                    }
                    .onDelete(perform: delete)
                } footer: {
                    Text(
                        "Say a trigger while dictating and it is replaced by its text. Case does not "
                            + "matter. On the vocaphone keyboard, a one-word trigger typed in full is "
                            + "offered as a suggestion and goes in on space."
                    )
                }
            }
        }
        .navigationTitle("Snippets")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    isAddingSnippet = true
                } label: {
                    Label("Add Snippet", systemImage: "plus")
                }
            }
        }
        .sheet(isPresented: $isAddingSnippet) {
            SnippetEditorView(title: "Add Snippet", confirmation: "Add") { trigger, expansion in
                snippets.append(Snippet(trigger: trigger, expansion: expansion))
                persist()
            }
        }
        .sheet(item: $starting) { starter in
            SnippetEditorView(
                title: "Add Snippet",
                confirmation: "Add",
                trigger: starter.trigger,
                expansionPrompt: starter.example
            ) { trigger, expansion in
                snippets.append(Snippet(trigger: trigger, expansion: expansion))
                persist()
            }
        }
        .sheet(item: $editing) { snippet in
            SnippetEditorView(
                title: "Edit Snippet",
                confirmation: "Save",
                snippet: snippet
            ) { trigger, expansion in
                guard let index = snippets.firstIndex(where: { $0.id == snippet.id }) else { return }
                snippets[index].trigger = trigger
                snippets[index].expansion = expansion
                persist()
            }
        }
    }

    private func delete(at offsets: IndexSet) {
        snippets.remove(atOffsets: offsets)
        persist()
    }

    /// Editing happens behind Cancel and Save, so every row here is already
    /// valid and the whole list is written as-is. Filtering at this point
    /// instead — dropping a row that momentarily failed validation — is what
    /// would make a half-finished edit delete an existing snippet outright.
    private func persist() {
        SnippetStore.snippets = snippets
    }
}

private struct SnippetRow: View {
    let snippet: Snippet
    let onEdit: () -> Void

    var body: some View {
        Button(action: onEdit) {
            HStack {
                VStack(alignment: .leading, spacing: VocaMetrics.tight) {
                    Text(snippet.trigger)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(snippet.expansion)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .accessibilityHint("Edits this snippet")
    }
}

/// Add and edit share one form. Nothing it collects reaches the store until
/// Save, so a trigger cleared halfway through retyping is never mistaken for
/// a snippet the user wanted emptied or removed.
private struct SnippetEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var trigger: String
    @State private var expansion: String
    let title: String
    let confirmation: String
    let expansionPrompt: String
    let onSave: (String, String) -> Void

    init(
        title: String,
        confirmation: String,
        snippet: Snippet? = nil,
        trigger: String? = nil,
        expansionPrompt: String = "Text to insert",
        onSave: @escaping (String, String) -> Void
    ) {
        self.title = title
        self.confirmation = confirmation
        self.expansionPrompt = expansionPrompt
        self.onSave = onSave
        _trigger = State(initialValue: snippet?.trigger ?? trigger ?? "")
        _expansion = State(initialValue: snippet?.expansion ?? "")
    }

    private var trimmedTrigger: String {
        trigger.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Trigger") {
                    TextField("e.g. sig", text: $trigger)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                }
                Section("Expansion") {
                    TextField(text: $expansion, prompt: Text(verbatim: expansionPrompt), axis: .vertical) {
                        Text("Text to insert")
                    }
                        .lineLimit(3...6)
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(confirmation) {
                        // The trigger is what matching keys off, so stray
                        // whitespace around it is noise; the expansion is kept
                        // as typed, since leading or trailing whitespace there
                        // can be exactly what the user wanted.
                        onSave(trimmedTrigger, expansion)
                        dismiss()
                    }
                    .disabled(
                        trimmedTrigger.isEmpty
                            || expansion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    )
                }
            }
        }
    }
}

// MARK: - Replacements

/// "Heard → written" pairs for words a model always hears as something else.
/// Laid out like Snippets: a list, an add button, and one form for add and edit.
struct ReplacementsSettingsView: View {
    @State private var replacements: [WordReplacement] = LocalTranscriptionPreferences.replacements
    @State private var isAdding = false
    @State private var editing: WordReplacement?

    var body: some View {
        List {
            Section {
                if replacements.isEmpty {
                    Button {
                        isAdding = true
                    } label: {
                        Label("Add a replacement", systemImage: "plus.circle")
                    }
                } else {
                    ForEach(replacements) { replacement in
                        ReplacementRow(replacement: replacement) { editing = replacement }
                    }
                    .onDelete(perform: delete)
                }
            } footer: {
                Text("When dictation writes what you say, it types your text instead: "
                    + "\u{201C}get hub\u{201D} becomes GitHub. Case does not matter.")
            }
        }
        .navigationTitle("Replacements")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    isAdding = true
                } label: {
                    Label("Add Replacement", systemImage: "plus")
                }
            }
        }
        .sheet(isPresented: $isAdding) {
            ReplacementEditorView(title: "Add Replacement", confirmation: "Add") { heard, written in
                replacements.append(WordReplacement(heard: heard, written: written))
                persist()
            }
        }
        .sheet(item: $editing) { replacement in
            ReplacementEditorView(
                title: "Edit Replacement", confirmation: "Save", replacement: replacement
            ) { heard, written in
                guard let index = replacements.firstIndex(where: { $0.id == replacement.id }) else { return }
                replacements[index].heard = heard
                replacements[index].written = written
                persist()
            }
        }
    }

    private func delete(at offsets: IndexSet) {
        replacements.remove(atOffsets: offsets)
        persist()
    }

    /// Every row was validated behind Save, so the list is written as it is.
    private func persist() {
        LocalTranscriptionPreferences.replacements = replacements
    }
}

private struct ReplacementRow: View {
    let replacement: WordReplacement
    let onEdit: () -> Void

    var body: some View {
        Button(action: onEdit) {
            HStack {
                VStack(alignment: .leading, spacing: VocaMetrics.tight) {
                    Text(replacement.written)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(replacement.heardForms.joined(separator: ", "))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .accessibilityHint("Edits this replacement")
    }
}

/// Add and edit share one form; nothing reaches the store until the
/// confirmation button.
private struct ReplacementEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var heard: String
    @State private var written: String
    let title: String
    let confirmation: String
    let onSave: (String, String) -> Void

    init(
        title: String,
        confirmation: String,
        replacement: WordReplacement? = nil,
        onSave: @escaping (String, String) -> Void
    ) {
        self.title = title
        self.confirmation = confirmation
        self.onSave = onSave
        _heard = State(initialValue: replacement?.heard ?? "")
        _written = State(initialValue: replacement?.written ?? "")
    }

    private var draft: WordReplacement {
        WordReplacement(heard: heard, written: written.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("e.g. get hub, git hub", text: $heard)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                } header: {
                    Text("Dictation writes")
                } footer: {
                    Text("Separate several with commas.")
                }
                Section("Type instead") {
                    TextField("e.g. GitHub", text: $written)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(confirmation) {
                        let saved = draft
                        onSave(saved.heardForms.joined(separator: ", "), saved.written)
                        dismiss()
                    }
                    .disabled(!draft.isValid)
                }
            }
        }
    }
}

#if DEBUG

// MARK: - Previews

// All five destinations, plus the hub. The hub's rows used to read their value
// as a plain static property, which showed up here as a value that did not
// follow the store the preview supplies — and on device as a row that changed
// only when something unrelated redrew the screen. They read `@AppStorage` now,
// so the preview store is what they show.

#Preview("Settings — hub") {
    PreviewHost(coordinator: .previewIdle()) {
        NavigationStack { SettingsView() }
    }
}

#Preview("Settings — hub, on-device source") {
    PreviewHost(
        coordinator: RecordingCoordinator(
            preview: nil,
            setupStatus: SetupStatus(
                source: PreviewFixtures.onDeviceReady,
                microphone: .granted,
                keyboard: .ready(lastSeenAt: Date()),
                hasDictatedOnce: true
            )
        )
    ) {
        NavigationStack { SettingsView() }
    }
}

#Preview("Settings — keyboard") {
    PreviewHost {
        NavigationStack { KeyboardSettingsView() }
    }
}

#Preview("Settings — snippets") {
    PreviewHost {
        NavigationStack { SnippetsSettingsView() }
    }
}

#Preview("Settings — replacements") {
    PreviewHost {
        NavigationStack { ReplacementsSettingsView() }
    }
}

#Preview("Settings — dictation") {
    PreviewHost(coordinator: .previewIdle()) {
        NavigationStack { DictationSettingsView() }
    }
}

#Preview("Settings — transcription, gateway ready") {
    PreviewHost(coordinator: .previewIdle()) {
        NavigationStack { TranscriptionSettingsView() }
    }
}

#Preview("Settings — transcription, on-device") {
    PreviewHost(
        coordinator: RecordingCoordinator(
            preview: nil,
            setupStatus: SetupStatus(
                source: PreviewFixtures.onDeviceReady,
                microphone: .granted,
                keyboard: .ready(lastSeenAt: Date()),
                hasDictatedOnce: true
            ),
            models: LocalModelManager(preview: [PreviewFixtures.firstModelID])
        )
    ) {
        NavigationStack { TranscriptionSettingsView() }
    }
}

#Preview("Settings — privacy, everything granted") {
    PreviewHost(coordinator: .previewIdle()) {
        NavigationStack { PrivacySettingsView() }
    }
}

/// The recovery wording for a permission iOS will not prompt for a second time.
#Preview("Settings — privacy, microphone denied") {
    PreviewHost(
        coordinator: RecordingCoordinator(
            preview: nil,
            setupStatus: PreviewFixtures.setupMicrophoneDenied
        )
    ) {
        NavigationStack { PrivacySettingsView() }
    }
}

#Preview("Settings — diagnostics") {
    PreviewHost {
        NavigationStack { DiagnosticsSettingsView() }
    }
}

#Preview("Settings — language list") {
    @Previewable @State var selection = TranscriptionLanguage.automatic.rawValue
    return PreviewHost {
        NavigationStack { TranscriptionLanguageList(selection: $selection) }
    }
}

#Preview("Settings — hub matrix", traits: .sizeThatFitsLayout) {
    PreviewMatrix(coordinator: .previewIdle()) {
        NavigationStack { SettingsView() }
    }
}

#Preview("Settings — transcription matrix", traits: .sizeThatFitsLayout) {
    PreviewMatrix(coordinator: .previewIdle()) {
        NavigationStack { TranscriptionSettingsView() }
    }
}
#endif

/// The language picker, as a sheet rather than a pushed screen.
///
/// A list of seven with a search field is something somebody opens, changes and
/// dismisses, and a sheet says exactly that: it comes up over the settings it
/// belongs to and goes away again, with them still visible behind it. A push
/// would file it in the navigation stack as though it were somewhere you go.
struct KeyboardLanguagesSheet: View {
    @Binding var enabledLayoutIDs: [String]
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    private var matches: [TypingLayout] {
        let query = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !query.isEmpty else { return TypingLayout.catalogue }
        // Matched on the id as well as the written name, because somebody
        // looking for Russian may well type "ru" — and somebody whose keyboard
        // is currently Cyrillic cannot type "Русский" to find it.
        // And on the name in the phone's own language, since somebody after
        // German types "German", not "Deutsch".
        return TypingLayout.catalogue.filter {
            $0.displayName.lowercased().contains(query)
                || $0.id.contains(query)
                || (Locale.current.localizedString(forLanguageCode: $0.id)?
                    .lowercased().contains(query) ?? false)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(matches) { layout in
                    Button {
                        toggle(layout)
                    } label: {
                        row(for: layout)
                    }
                    .buttonStyle(.plain)
                    // The last one on cannot be turned off: a keyboard with no
                    // letters is not a narrower keyboard, it is a broken one.
                    .disabled(enabledLayoutIDs == [layout.id])
                }
            }
            // Inset grouped is the settings-sheet default. `.plain` draws a
            // full-width hairline above the first row, under the search field
            // — a separator with nothing above it, which reads as a fault.
            .listStyle(.insetGrouped)
            .searchable(text: $search, prompt: "Search")
            .navigationTitle("Languages")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel("Close")
                }
            }
        }
        .presentationDetents([.large, .medium])
        .presentationDragIndicator(.visible)
    }

    private func row(for layout: TypingLayout) -> some View {
        let isOn = enabledLayoutIDs.contains(layout.id)
        return HStack(spacing: VocaMetrics.related) {
            Text(layout.flag)
                .font(.title2)
            Text(layout.displayName)
                .foregroundStyle(.primary)
            Spacer(minLength: VocaMetrics.related)
            Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                .font(.title2)
                .foregroundStyle(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
        }
        .frame(minHeight: VocaMetrics.minimumTarget)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
    }

    /// Writes straight through to the shared defaults the extension reads.
    ///
    /// The order is rebuilt from the catalogue rather than appended to, so
    /// switching a language off and back on returns it to its place instead of
    /// to the end of the cycle the language key walks.
    private func toggle(_ layout: TypingLayout) {
        var wanted = Set(enabledLayoutIDs)
        if wanted.contains(layout.id) { wanted.remove(layout.id) } else { wanted.insert(layout.id) }
        let resolved = TypingLayout.catalogue.filter { wanted.contains($0.id) }
        guard !resolved.isEmpty else { return }
        KeyboardPreferences.enabledTypingLayouts = resolved
        enabledLayoutIDs = resolved.map(\.id)
    }
}
