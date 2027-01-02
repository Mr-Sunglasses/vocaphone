import CoreFoundation
import Foundation

/// The file "Export settings" writes and "Import settings" reads: the user's
/// words, replacements, snippets and settings, in one versioned JSON document.
/// Mirrors `SettingsBackup.kt`, and the format is the same on both platforms,
/// so a file saved on an iPhone imports on an Android phone and the other way
/// round (`assets/dictation/settings_backup.json` holds both to it).
///
/// What it never holds: the gateway address or token, transcripts and their
/// history, audio, or the voice models themselves. Only the model's id goes
/// in; the phone that imports it downloads the model again.
///
/// `settings` are canonical names with JSON values, not storage keys, so a
/// rename in either app does not break a file already saved. Each platform
/// reads the names it knows and ignores the rest; names only one platform has
/// are prefixed `android.` or `ios.`. See `docs/settings-backup.md`.
struct SettingsBackup: Equatable, Sendable {
    static let format = "vocaphone-settings"
    static let schemaVersion = 1
    /// A real file is a few kilobytes; this is far past any honest one. The
    /// only limit: entries are never shortened or dropped for length, so what
    /// is saved is what comes back. Export refuses a file past it
    /// (``encodedForExport()``) rather than save one that will not import.
    static let maximumBytes = 2 * 1024 * 1024

    struct TypingFix: Equatable, Sendable { var typed: String; var fix: String }
    struct Replacement: Equatable, Sendable { var heard: String; var written: String }
    struct SnippetEntry: Equatable, Sendable { var trigger: String; var expansion: String }
    /// Which voice model the phone used. `onDevice` false means a gateway.
    struct VoiceModel: Equatable, Sendable { var onDevice: Bool; var id: String }

    enum Value: Equatable, Sendable {
        case bool(Bool)
        case int(Int)
        case string(String)
        case strings([String])

        fileprivate var json: Any {
            switch self {
            case .bool(let value): value
            case .int(let value): value
            case .string(let value): value
            case .strings(let value): value
            }
        }
    }

    /// Why a file was turned away, worded for the person who picked it.
    enum Failure: Error, Equatable, LocalizedError {
        case notSettingsFile
        case newerVersion
        case tooLarge
        case tooLargeToExport
        case couldNotSave

        /// Whether the import had already written its settings when it failed.
        /// Every other failure is found before anything is changed.
        var settingsWereWritten: Bool { self == .couldNotSave }

        var errorDescription: String? {
            switch self {
            case .notSettingsFile: "This file is not a vocaphone settings file."
            case .newerVersion:
                "This file was saved by a newer version of vocaphone. Update the app, then import it again."
            case .tooLarge: "This file is too large to be a vocaphone settings file."
            case .tooLargeToExport:
                "Your words and snippets are too large for one settings file. Nothing was saved."
            case .couldNotSave:
                "Your learned words could not be saved, so the import did not finish. "
                    + "Free up some space on this iPhone, then import the file again."
            }
        }
    }

    var version = SettingsBackup.schemaVersion
    var exportedAt = ""
    var exportedFrom = ""
    var appVersion = ""
    /// Dictation's custom words, as terms.
    var customWords: [String] = []
    /// Words the keyboard learned or was taught.
    var keyboardWords: [String] = []
    /// Words long-pressed off the suggestion strip, lowercase.
    var blockedWords: [String] = []
    /// Typing fixes the keyboard learned (typed → fix).
    var typingFixes: [TypingFix] = []
    var replacements: [Replacement] = []
    var snippets: [SnippetEntry] = []
    var voiceModel: VoiceModel?
    var settings: [String: Value] = [:]

    func encoded() -> Data {
        var root: [String: Any] = [
            "format": Self.format,
            "schemaVersion": version,
            "words": [
                "custom": customWords,
                "keyboard": keyboardWords,
                "blocked": blockedWords,
                "typingFixes": typingFixes.map { ["typed": $0.typed, "fix": $0.fix] },
            ],
            "replacements": replacements.map { ["heard": $0.heard, "written": $0.written] },
            "snippets": snippets.map { ["trigger": $0.trigger, "expansion": $0.expansion] },
            "settings": settings.mapValues(\.json),
        ]
        if !exportedAt.isEmpty { root["exportedAt"] = exportedAt }
        if !exportedFrom.isEmpty { root["exportedFrom"] = exportedFrom }
        if !appVersion.isEmpty { root["appVersion"] = appVersion }
        if let voiceModel { root["voiceModel"] = ["onDevice": voiceModel.onDevice, "id": voiceModel.id] }
        return (try? JSONSerialization.data(
            withJSONObject: root,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        )) ?? Data()
    }

    /// ``encoded()``, or ``Failure/tooLargeToExport`` when the file would be
    /// too large to import again.
    func encodedForExport() throws -> Data {
        let data = encoded()
        guard data.count <= Self.maximumBytes else { throw Failure.tooLargeToExport }
        return data
    }

    /// Reads `data`, or throws a ``Failure``. Strict about what makes it a
    /// VocaPhone file (format, and an integer schema version no newer than
    /// this app's); lenient about the contents, where an entry of the wrong
    /// shape is dropped rather than failing the whole import. Unknown keys
    /// anywhere are ignored.
    static func decode(_ data: Data) throws -> SettingsBackup {
        guard data.count <= maximumBytes else { throw Failure.tooLarge }
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              root["format"] as? String == format
        else { throw Failure.notSettingsFile }
        guard let version = integer(root["schemaVersion"]), version >= 1 else { throw Failure.notSettingsFile }
        guard version <= schemaVersion else { throw Failure.newerVersion }

        let words = root["words"] as? [String: Any]
        var backup = SettingsBackup(version: version)
        backup.exportedAt = root["exportedAt"] as? String ?? ""
        backup.exportedFrom = root["exportedFrom"] as? String ?? ""
        backup.appVersion = root["appVersion"] as? String ?? ""
        backup.customWords = terms(words?["custom"])
        backup.keyboardWords = terms(words?["keyboard"])
        backup.blockedWords = unique(terms(words?["blocked"]).map { $0.lowercased() })
        backup.typingFixes = objects(words?["typingFixes"]).compactMap { entry -> TypingFix? in
            let typed = (entry["typed"] as? String ?? "").trimmed
            let fix = (entry["fix"] as? String ?? "").trimmed
            guard !typed.isEmpty, !fix.isEmpty, typed.lowercased() != fix.lowercased() else { return nil }
            return TypingFix(typed: typed, fix: fix)
        }
        backup.replacements = objects(root["replacements"]).compactMap { entry -> Replacement? in
            let heard = (entry["heard"] as? String ?? "").trimmed
            let written = (entry["written"] as? String ?? "").trimmed
            guard !heard.isEmpty, !written.isEmpty else { return nil }
            return Replacement(heard: heard, written: written)
        }
        backup.snippets = objects(root["snippets"]).compactMap { entry -> SnippetEntry? in
            let trigger = (entry["trigger"] as? String ?? "").trimmed
            let expansion = entry["expansion"] as? String ?? ""
            guard !trigger.isEmpty, !expansion.trimmed.isEmpty else { return nil }
            return SnippetEntry(trigger: trigger, expansion: expansion)
        }
        if let model = root["voiceModel"] as? [String: Any], let onDevice = boolean(model["onDevice"]) {
            backup.voiceModel = VoiceModel(onDevice: onDevice, id: (model["id"] as? String ?? "").trimmed)
        }
        backup.settings = settingValues(root["settings"] as? [String: Any] ?? [:])
        return backup
    }

    // MARK: Merging

    /// `existing` with each of `imported` not already in it, compared ignoring
    /// case. Import adds to a list and never takes anything away.
    static func mergeTerms(_ existing: [String], _ imported: [String]) -> [String] {
        var seen = Set(existing.map { $0.lowercased() })
        return existing + imported.filter { seen.insert($0.lowercased()).inserted }
    }

    /// Each imported heard form the phone does not already replace is added
    /// the way Settings adds one (``WordReplacements/adding(heard:written:to:)``).
    /// A heard form the phone already has keeps the phone's written form.
    static func mergeReplacements(_ existing: [WordReplacement], _ imported: [Replacement]) -> [WordReplacement] {
        var result = existing
        for row in imported {
            for form in WordReplacement(heard: row.heard, written: row.written).heardForms {
                let known = result.contains { $0.heardForms.contains { $0.lowercased() == form.lowercased() } }
                if !known { result = WordReplacements.adding(heard: form, written: row.written, to: result) }
            }
        }
        return result
    }

    /// Imported snippets whose trigger the phone does not have yet, compared ignoring case.
    static func mergeSnippets(_ existing: [Snippet], _ imported: [SnippetEntry]) -> [Snippet] {
        var triggers = Set(existing.map { $0.trigger.lowercased() })
        return existing + imported
            .filter { triggers.insert($0.trigger.lowercased()).inserted }
            .map { Snippet(trigger: $0.trigger, expansion: $0.expansion) }
    }

    // MARK: Reading JSON

    /// `JSONSerialization` hands back `NSNumber` for both `true` and `1`, and
    /// `as? Bool` accepts either; a file that says `1` did not say `true`.
    private static func isBoolean(_ value: Any?) -> Bool {
        guard let number = value as? NSNumber else { return false }
        return CFGetTypeID(number) == CFBooleanGetTypeID()
    }

    private static func boolean(_ value: Any?) -> Bool? {
        isBoolean(value) ? (value as? NSNumber)?.boolValue : nil
    }

    private static func integer(_ value: Any?) -> Int? {
        guard !isBoolean(value), let number = value as? NSNumber,
              CFNumberIsFloatType(number as CFNumber) == false
        else { return nil }
        return number.intValue
    }

    private static func terms(_ value: Any?) -> [String] {
        guard let array = value as? [Any] else { return [] }
        var seen = Set<String>()
        var result: [String] = []
        for case let raw as String in array {
            let term = raw.trimmed
            if !term.isEmpty, seen.insert(term.lowercased()).inserted { result.append(term) }
        }
        return result
    }

    private static func unique(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { seen.insert($0).inserted }
    }

    private static func objects(_ value: Any?) -> [[String: Any]] {
        (value as? [Any])?.compactMap { $0 as? [String: Any] } ?? []
    }

    /// Booleans, integers, strings and string lists; anything else is dropped here.
    private static func settingValues(_ json: [String: Any]) -> [String: Value] {
        var result: [String: Value] = [:]
        for (name, raw) in json {
            if let value = boolean(raw) {
                result[name] = .bool(value)
            } else if let value = integer(raw) {
                result[name] = .int(value)
            } else if let value = raw as? String {
                result[name] = .string(value)
            } else if let array = raw as? [Any] {
                result[name] = .strings(array.compactMap { $0 as? String })
            }
        }
        return result
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

// MARK: - Settings

/// The `settings` section of a ``SettingsBackup``: canonical names and values
/// on one side, App Group defaults on the other. Mirrors `BackupSettings.kt`.
///
/// Deliberately left out: the gateway (address, token and what it last
/// reported), onboarding progress, telemetry consent, clipboard contents, the
/// microphone choice (it names hardware on one phone), and Fix grammar, which
/// would start a download nobody asked for here.
enum BackupSettings {
    fileprivate struct Entry: Sendable {
        let name: String
        let read: @Sendable (UserDefaults) -> SettingsBackup.Value
        /// Writes the value, or returns false when it is not one this setting takes.
        let write: @Sendable (UserDefaults, SettingsBackup.Value) -> Bool
    }

    private static func bool(_ name: String, _ key: String, _ fallback: Bool) -> Entry {
        Entry(
            name: name,
            read: { .bool($0.object(forKey: key) == nil ? fallback : $0.bool(forKey: key)) },
            write: { defaults, value in
                guard case .bool(let flag) = value else { return false }
                defaults.set(flag, forKey: key)
                return true
            }
        )
    }

    /// A string stored as is, accepted only when `valid` says so.
    private static func choice(
        _ name: String, _ key: String, _ fallback: String, valid: @escaping @Sendable (String) -> Bool
    ) -> Entry {
        Entry(
            name: name,
            read: { .string($0.string(forKey: key).flatMap { valid($0) ? $0 : nil } ?? fallback) },
            write: { defaults, value in
                guard case .string(let text) = value, valid(text) else { return false }
                defaults.set(text, forKey: key)
                return true
            }
        )
    }

    private static func choice<T: RawRepresentable>(
        _ name: String, _ key: String, _ fallback: T
    ) -> Entry where T.RawValue == String {
        choice(name, key, fallback.rawValue) { T(rawValue: $0) != nil }
    }

    private static let recordingMinutes: [(MaximumRecordingLength, Int)] = [
        (.oneMinute, 1), (.twoMinutes, 2), (.fiveMinutes, 5), (.tenMinutes, 10),
    ]

    private typealias Keys = KeyboardPreferences
    private typealias Local = LocalTranscriptionPreferences
    private typealias Fallback = KeyboardDefaults

    /// Read and written by both apps; `assets/dictation/settings_backup.json` lists the same names.
    fileprivate static let shared: [Entry] = [
        choice("language", Keys.transcriptionLanguageKey, TranscriptionLanguage.automatic),
        choice("translateTo", Keys.translateToKey, ModelTranslationSupport.off),
        choice("writingStyle", Keys.writingStyleKey, WritingStyle.casual),
        bool("repairSpeech", Keys.repairSpeechKey, Fallback.repairSpeech),
        bool("numbersAsDigits", Keys.numbersAsDigitsKey, Fallback.numbersAsDigits),
        bool("smallNumbersAsWords", Keys.smallNumbersAsWordsKey, Fallback.smallNumbersAsWords),
        bool("spokenEmoji", Keys.spokenEmojiKey, Fallback.spokenEmoji),
        bool("spokenPunctuation", Keys.spokenPunctuationKey, Fallback.spokenPunctuation),
        bool("stopAfterPause", Keys.stopAfterPauseKey, false),
        Entry(
            name: "maximumRecordingMinutes",
            read: { defaults in
                let stored = defaults.string(forKey: Keys.maximumRecordingLengthKey)
                    .flatMap(MaximumRecordingLength.init(rawValue:)) ?? .default
                return .int(recordingMinutes.first { $0.0 == stored }?.1 ?? 5)
            },
            write: { defaults, value in
                guard case .int(let minutes) = value,
                      let length = recordingMinutes.first(where: { $0.1 == minutes })?.0
                else { return false }
                defaults.set(length.rawValue, forKey: Keys.maximumRecordingLengthKey)
                return true
            }
        ),
        choice("chineseScript", Keys.chineseScriptKey, ChineseScript.unchanged),
        bool("serbianLatin", Keys.serbianLatinKey, false),
        bool("useNearbyText", Local.nearbyTextKey, true),
        choice("transcriptionQuality", Local.qualityKey, TranscriptionQuality.default),
        bool("learnFromCorrections", CorrectionLearningPreferences.enabledKey, true),
        bool("grammarSureOnly", Keys.grammarSureOnlyKey, Fallback.grammarSureOnly),
        bool("typingSuggestions", Keys.typingSuggestionsKey, Fallback.typingSuggestions),
        bool("autocorrect", Keys.autocorrectKey, Fallback.autocorrect),
        choice("autocorrectStrength", Keys.autocorrectStrengthKey, Fallback.autocorrectStrength),
        bool("autoCapitalize", Keys.autoCapitalizationKey, Fallback.autoCapitalization),
        bool("swipeTyping", Keys.swipeTypingKey, Fallback.swipeTyping),
        bool("quickAccents", Keys.quickAccentsKey, Fallback.quickAccents),
        bool("emojiSuggestions", Keys.emojiSuggestionsKey, Fallback.emojiSuggestions),
        bool("suggestSwearWords", Keys.suggestSwearWordsKey, Fallback.suggestSwearWords),
        bool("spaceCursor", Keys.spacebarCursorKey, Fallback.spacebarCursor),
        bool("numberRow", Keys.numberRowKey, Fallback.numberRow),
        bool("keyHaptics", Keys.typingHapticsKey, Fallback.typingHaptics),
        choice("keyboardHeight", Keys.keyboardHeightKey, KeyboardHeightPreference.standard),
        choice("oneHandedKeyboard", Keys.oneHandedKeyboardKey, Fallback.oneHandedKeyboard),
        bool("clipboardHistory", Keys.clipboardHistoryKey, Fallback.clipboardHistory),
        choice("clipboardRetention", Keys.clipboardRetentionKey, Fallback.clipboardRetention),
        Entry(
            name: "typingLayouts",
            read: { defaults in
                // Never chosen: the keyboard follows the iPhone's languages,
                // so those are what a new phone should get.
                let stored = (defaults.stringArray(forKey: Keys.enabledTypingLayoutsKey) ?? [])
                    .filter { TypingLayout.layout(id: $0) != nil }
                return .strings(stored.isEmpty ? TypingLayout.forPreferredLanguages().map(\.id) : stored)
            },
            write: { defaults, value in
                // Unknown layouts are dropped, not the list: a file from a
                // newer app may name one this build does not have.
                guard case .strings(let ids) = value else { return false }
                var seen = Set<String>()
                let known = ids.filter { TypingLayout.layout(id: $0) != nil && seen.insert($0).inserted }
                guard !known.isEmpty else { return false }
                defaults.set(known, forKey: Keys.enabledTypingLayoutsKey)
                if let active = defaults.string(forKey: Keys.typingLayoutKey), !known.contains(active) {
                    defaults.removeObject(forKey: Keys.typingLayoutKey)
                }
                return true
            }
        ),
        bool("writingCheck", Keys.typingGrammarKey, Fallback.typingGrammar),
        bool("writingClarity", Keys.writingClarityKey, Fallback.writingClarity),
        bool("writingEngagement", Keys.writingEngagementKey, Fallback.writingEngagement),
        bool("writingDelivery", Keys.writingDeliveryKey, Fallback.writingDelivery),
        bool("writingSerialComma", Keys.writingSerialCommaKey, Fallback.writingSerialComma),
        bool("writingTone", Keys.writingToneKey, Fallback.writingTone),
        bool("typoAutoFix", Keys.typoAutoFixKey, Fallback.typoAutoFix),
    ]

    /// Settings only iOS has. Android ignores them, as iOS ignores `android.` names.
    fileprivate static let iOSOnly: [Entry] = [
        bool("ios.autoInsertTranscripts", Keys.autoInsertKey, true),
        bool("ios.copyShortcutTranscripts", Keys.copyShortcutTranscriptsKey, true),
        bool("ios.quickDictation", Keys.quickDictationKey, true),
        choice("ios.quickDictationDuration", Keys.quickDictationDurationKey, QuickDictationDuration.tenMinutes),
        bool("ios.liveWords", Keys.liveWordsKey, Fallback.liveWords),
        bool("ios.recordingSounds", Keys.recordingSoundsKey, false),
        bool("ios.nextWordPrediction", Keys.nextWordPredictionKey, Fallback.nextWordPrediction),
        bool("ios.learnAsIType", Keys.learnAsITypeKey, Fallback.learnAsIType),
        bool("ios.smartPunctuation", Keys.smartPunctuationKey, Fallback.smartPunctuation),
        choice("ios.emojiSkinTone", Keys.emojiSkinToneKey, Fallback.emojiSkinTone),
        bool("ios.shiftChangesSelectionCase", Keys.shiftChangesSelectionCaseKey, Fallback.shiftChangesSelectionCase),
        choice("ios.keepTranscripts", Local.transcriptRetentionKey, TranscriptRetention.default),
        bool("ios.recordInKeyboard", KeyboardGatewayAccess.enabledKey, true),
        bool("ios.appleSpeechRoute", AppleSpeechRoute.selectedKey, false),
        bool("ios.hinglish", Keys.hinglishKey, false),
    ]

    private static let all = shared + iOSOnly

    static var sharedNames: [String] { shared.map(\.name) }
    static var names: [String] { all.map(\.name) }

    static func export(from defaults: UserDefaults) -> [String: SettingsBackup.Value] {
        Dictionary(uniqueKeysWithValues: all.map { ($0.name, $0.read(defaults)) })
    }

    /// Applies every setting in `values` this app knows. Names it does not
    /// know are ignored; a known name with a value it cannot take leaves that
    /// setting as it was and is returned in `skipped`.
    static func apply(
        _ values: [String: SettingsBackup.Value], to defaults: UserDefaults
    ) -> (restored: Int, skipped: [String]) {
        var restored = 0
        var skipped: [String] = []
        for entry in all {
            guard let value = values[entry.name] else { continue }
            if entry.write(defaults, value) { restored += 1 } else { skipped.append(entry.name) }
        }
        return (restored, skipped)
    }
}

// MARK: - Restore

/// Turns this iPhone's state into a ``SettingsBackup`` and a backup back into
/// state. Takes the App Group defaults and the learned words as arguments, so
/// both directions are tested against the shared fixture without the real
/// App Group.
///
/// Import **merges**: words, replacements, snippets and typing fixes are added
/// to what the iPhone has, an entry it already has is kept as it is, and
/// nothing is removed. Every setting the file names replaces the iPhone's.
enum SettingsRestore {
    enum ModelOutcome: Equatable, Sendable {
        /// The file names no model.
        case none
        /// Selected; the model may still have to be downloaded.
        case selected(String)
        /// This build has no model by that id (another platform's, or retired).
        case unavailable(String)
        /// The other phone used a gateway, which a file never carries.
        case gateway
    }

    /// Quick Dictation's switch and window, read before and after an import.
    /// The import only writes the stored values; standby itself belongs to the
    /// recording coordinator, which this tells what to do so a file that turns
    /// Quick Dictation off really stops the microphone.
    struct Standby: Equatable, Sendable {
        var enabled: Bool
        var duration: QuickDictationDuration

        static var stored: Standby {
            Standby(enabled: KeyboardPreferences.quickDictationEnabled, duration: KeyboardPreferences.quickDictationDuration)
        }

        enum Change: Equatable, Sendable {
            case none
            case enable
            case disable
            case duration(QuickDictationDuration)
        }

        static func change(from before: Standby, to after: Standby) -> Change {
            if before.enabled != after.enabled { return after.enabled ? .enable : .disable }
            if after.enabled && before.duration != after.duration { return .duration(after.duration) }
            return .none
        }
    }

    struct Report: Equatable, Sendable {
        var wordsAdded = 0
        var replacementsAdded = 0
        var snippetsAdded = 0
        var typingFixesAdded = 0
        var settingsRestored = 0
        var settingsSkipped: [String] = []
        var model = ModelOutcome.none

        var summary: String {
            func count(_ n: Int, _ noun: String) -> String { n == 1 ? "1 \(noun)" : "\(n) \(noun)s" }
            let added = [
                count(wordsAdded, "word"), count(replacementsAdded, "replacement"), count(snippetsAdded, "snippet"),
            ].joined(separator: ", ")
            var text = "Added \(added). Restored \(count(settingsRestored, "setting"))."
            if !settingsSkipped.isEmpty {
                text += " \(count(settingsSkipped.count, "setting")) in the file could not be used here."
            }
            return text
        }
    }

    static func export(
        defaults: UserDefaults,
        learned: LearnedWords,
        exportedAt: Date = Date(),
        appVersion: String
    ) -> SettingsBackup {
        var backup = SettingsBackup()
        backup.exportedAt = ISO8601DateFormatter().string(from: exportedAt)
        backup.exportedFrom = "ios"
        backup.appVersion = appVersion
        backup.customWords = vocabularyTerms(defaults.string(forKey: LocalTranscriptionPreferences.vocabularyKey) ?? "")
        backup.keyboardWords = learned.words.sorted { $0.lowercased() < $1.lowercased() }
        backup.blockedWords = learned.blockedWords.sorted()
        backup.typingFixes = learned.learnedFixes
            .map { SettingsBackup.TypingFix(typed: $0.typed, fix: $0.fix) }
        backup.replacements = WordReplacement.decode(defaults.data(forKey: LocalTranscriptionPreferences.replacementsKey))
            .filter(\.isValid)
            .map { SettingsBackup.Replacement(heard: $0.heard, written: $0.written) }
        backup.snippets = snippets(in: defaults).map { SettingsBackup.SnippetEntry(trigger: $0.trigger, expansion: $0.expansion) }
        let onDevice = defaults.bool(forKey: LocalTranscriptionPreferences.enabledKey)
        let model = defaults.string(forKey: LocalTranscriptionPreferences.modelKey) ?? ""
        if !onDevice {
            backup.voiceModel = .init(onDevice: false, id: "")
        } else if !model.isEmpty {
            backup.voiceModel = .init(onDevice: true, id: model)
        }
        backup.settings = BackupSettings.export(from: defaults)
        return backup
    }

    /// Writes `backup` into `defaults` and `learned`. `learned` is changed in
    /// place so the caller can apply it inside ``LearnedWordStore/update(_:)``.
    static func restore(
        _ backup: SettingsBackup,
        defaults: UserDefaults,
        learned: inout LearnedWords,
        now: Date = Date()
    ) -> Report {
        var report = Report()
        let applied = BackupSettings.apply(backup.settings, to: defaults)
        report.settingsRestored = applied.restored
        report.settingsSkipped = applied.skipped

        let vocabularyKey = LocalTranscriptionPreferences.vocabularyKey
        let raw = defaults.string(forKey: vocabularyKey) ?? ""
        let vocabulary = vocabularyTerms(raw)
        let newTerms = Array(SettingsBackup.mergeTerms(vocabulary, backup.customWords).dropFirst(vocabulary.count))
        if !newTerms.isEmpty {
            let kept = raw.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
            defaults.set((kept.isEmpty ? "" : kept + "\n") + newTerms.joined(separator: "\n"), forKey: vocabularyKey)
        }

        // This iPhone's own choices win: a word it blocks is not taught back
        // from the file (learning one unblocks it), a word it learned is not
        // blocked by the file (blocking one forgets it), and a full list takes
        // nothing more rather than evicting what it has.
        let knownWords = Set(learned.words.map { $0.lowercased() })
        var newWords: [String] = []
        for word in backup.keyboardWords
        where !knownWords.contains(word.lowercased()) && !learned.isBlocked(word) {
            guard learned.count < LearnedWords.capacity else { break }
            learned.learn(word, now: now)
            newWords.append(word)
        }
        let learnedNow = Set(learned.words.map { $0.lowercased() })
        var newBlocked: [String] = []
        // Blocking a word also forgets the fixes that produce it, so a word one
        // of this iPhone's own fixes types is left unblocked: the import never
        // deletes what the phone already has.
        for word in backup.blockedWords
        where !learned.isBlocked(word) && !learnedNow.contains(word.lowercased()) && !learned.isFixTarget(word) {
            guard learned.blockedCount < LearnedWords.blockedCapacity else { break }
            learned.block(word, now: now)
            newBlocked.append(word)
        }
        var fixesAdded = 0
        for fix in backup.typingFixes where !learned.hasFixHistory(for: fix.typed) {
            guard learned.fixHistoryCount < LearnedWords.fixCapacity else { break }
            for _ in 0..<LearnedWords.fixesBeforeLearning { learned.noteFix(typo: fix.typed, fix: fix.fix, now: now) }
            fixesAdded += 1
        }

        let replacementsKey = LocalTranscriptionPreferences.replacementsKey
        let replacements = WordReplacement.decode(defaults.data(forKey: replacementsKey))
        let mergedReplacements = SettingsBackup.mergeReplacements(replacements, backup.replacements)
        if mergedReplacements != replacements {
            defaults.set(WordReplacement.encode(mergedReplacements), forKey: replacementsKey)
        }

        let existingSnippets = snippets(in: defaults)
        let mergedSnippets = SettingsBackup.mergeSnippets(existingSnippets, backup.snippets)
        if mergedSnippets.count != existingSnippets.count, let data = try? JSONEncoder().encode(mergedSnippets) {
            defaults.set(data, forKey: SnippetStore.key)
        }

        switch backup.voiceModel {
        case nil:
            report.model = .none
        case let model? where !model.onDevice:
            report.model = .gateway
        case let model?:
            if LocalModelCatalog.descriptor(for: model.id) == nil {
                report.model = .unavailable(model.id)
            } else {
                defaults.set(true, forKey: LocalTranscriptionPreferences.enabledKey)
                if defaults.string(forKey: LocalTranscriptionPreferences.modelKey) != model.id {
                    defaults.set(model.id, forKey: LocalTranscriptionPreferences.modelKey)
                    defaults.removeObject(forKey: LocalTranscriptionPreferences.retiredModelReplacementKey)
                    defaults.removeObject(forKey: LocalTranscriptionPreferences.retiredModelLanguageKey)
                }
                report.model = .selected(model.id)
            }
        }

        report.wordsAdded = newTerms.count + newWords.count + newBlocked.count
        report.replacementsAdded = mergedReplacements.reduce(0) { $0 + $1.heardForms.count }
            - replacements.reduce(0) { $0 + $1.heardForms.count }
        report.snippetsAdded = mergedSnippets.count - existingSnippets.count
        report.typingFixesAdded = fixesAdded
        return report
    }

    /// The dictation word list split the way its editor splits it: on lines
    /// and commas, with no length cap, so a long phrase survives the round trip.
    static func vocabularyTerms(_ raw: String) -> [String] {
        var seen = Set<String>()
        return raw.split(whereSeparator: { $0 == "\n" || $0 == "," })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }

    private static func snippets(in defaults: UserDefaults) -> [Snippet] {
        guard let data = defaults.data(forKey: SnippetStore.key) else { return [] }
        return (try? JSONDecoder().decode([Snippet].self, from: data)) ?? []
    }
}
