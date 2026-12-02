import Foundation
import Testing

/// `assets/dictation/settings_backup.json`, which SettingsBackupTest.kt reads
/// too, so a settings file saved on either platform imports on the other.
struct SettingsBackupTests {
    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("assets/dictation")

    nonisolated(unsafe) static let fixture: [String: Any] = try! JSONSerialization.jsonObject(
        with: Data(contentsOf: root.appendingPathComponent("settings_backup.json"))
    ) as! [String: Any]

    static var expected: [String: Any] { fixture["expected"] as! [String: Any] }

    static var backupData: Data {
        try! JSONSerialization.data(withJSONObject: fixture["backup"]!)
    }

    static func strings(_ value: Any?) -> [String] { value as? [String] ?? [] }
    static func objects(_ value: Any?) -> [[String: Any]] { value as? [[String: Any]] ?? [] }

    /// A throwaway suite, so nothing here reads or writes the real App Group.
    static func freshDefaults() -> UserDefaults {
        let name = "SettingsBackupTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    /// What the fixture's value means as a backup value.
    static func value(_ raw: Any) -> SettingsBackup.Value? {
        if let number = raw as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return .bool(number.boolValue) }
            return .int(number.intValue)
        }
        if let text = raw as? String { return .string(text) }
        if let list = raw as? [String] { return .strings(list) }
        return nil
    }

    @Test func sharedSettingNamesMatchTheFixture() {
        #expect(BackupSettings.sharedNames == Self.strings(Self.fixture["sharedSettings"]))
    }

    @Test func platformOnlyNamesArePrefixed() {
        let shared = Set(BackupSettings.sharedNames)
        for name in BackupSettings.names where !shared.contains(name) {
            #expect(name.hasPrefix("ios."), "\(name)")
        }
    }

    @Test func decodesTheFixtureDroppingEntriesOfTheWrongShape() throws {
        let backup = try SettingsBackup.decode(Self.backupData)
        #expect(backup.version == 1)
        #expect(backup.customWords == Self.strings(Self.expected["customWords"]))
        #expect(backup.keyboardWords == Self.strings(Self.expected["keyboardWords"]))
        #expect(backup.blockedWords == Self.strings(Self.expected["blockedWords"]))
        #expect(backup.typingFixes == Self.objects(Self.expected["typingFixes"]).map {
            SettingsBackup.TypingFix(typed: $0["typed"] as! String, fix: $0["fix"] as! String)
        })
        #expect(backup.replacements == Self.objects(Self.expected["replacements"]).map {
            SettingsBackup.Replacement(heard: $0["heard"] as! String, written: $0["written"] as! String)
        })
        #expect(backup.snippets == Self.objects(Self.expected["snippets"]).map {
            SettingsBackup.SnippetEntry(trigger: $0["trigger"] as! String, expansion: $0["expansion"] as! String)
        })
        let model = Self.expected["voiceModel"] as! [String: Any]
        #expect(backup.voiceModel == .init(onDevice: model["onDevice"] as! Bool, id: model["id"] as! String))
    }

    @Test func turnsAwayWhatIsNotAUsableFile() {
        for c in Self.objects(Self.fixture["rejected"]) {
            let why = c["why"] as! String
            let want: SettingsBackup.Failure = c["error"] as! String == "newerVersion" ? .newerVersion : .notSettingsFile
            #expect(throws: want, "\(why)") {
                try SettingsBackup.decode(Data((c["text"] as! String).utf8))
            }
        }
    }

    @Test func aFileWithOnlyTheRequiredKeysChangesNothing() throws {
        let minimal = Self.fixture["minimal"] as! [String: Any]
        let backup = try SettingsBackup.decode(Data((minimal["text"] as! String).utf8))
        let defaults = Self.freshDefaults()
        var learned = LearnedWords()
        let report = SettingsRestore.restore(backup, defaults: defaults, learned: &learned)
        #expect(report.settingsRestored == 0)
        #expect(report.model == .none)
        #expect(learned == LearnedWords())
    }

    @Test func importingTheFixtureThenExportingGivesTheExpectedSettings() throws {
        let defaults = Self.freshDefaults()
        var learned = LearnedWords()
        let report = SettingsRestore.restore(
            try SettingsBackup.decode(Self.backupData), defaults: defaults, learned: &learned
        )
        let exported = try SettingsBackup.decode(
            SettingsRestore.export(defaults: defaults, learned: learned, appVersion: "test").encoded()
        )
        let after = Self.expected["settingsAfterImport"] as! [String: Any]
        for (name, raw) in after {
            #expect(exported.settings[name] == Self.value(raw), "\(name)")
        }
        let skipped = Self.strings(Self.expected["skippedSettings"])
        #expect(report.settingsSkipped.sorted() == skipped.sorted())
        let original = (Self.fixture["backup"] as! [String: Any])["settings"] as! [String: Any]
        for name in skipped {
            #expect(exported.settings[name] != Self.value(original[name]!), "\(name)")
        }

        #expect(exported.customWords == Self.strings(Self.expected["customWords"]))
        #expect(Set(exported.blockedWords) == Set(Self.strings(Self.expected["blockedWords"])))
        #expect(
            Set(exported.keyboardWords.map { $0.lowercased() })
                == Set(Self.strings(Self.expected["keyboardWords"]).map { $0.lowercased() })
        )
        #expect(
            exported.typingFixes.map { "\($0.typed)>\($0.fix)" }.sorted()
                == Self.objects(Self.expected["typingFixes"]).map { "\($0["typed"]!)>\($0["fix"]!)" }.sorted()
        )
        let model = Self.expected["voiceModel"] as! [String: Any]
        #expect(exported.voiceModel == .init(onDevice: true, id: model["id"] as! String))
        #expect(report.model == .selected(model["id"] as! String))
        #expect(defaults.object(forKey: CorrectionLearningPreferences.enabledKey) as? Bool == false)
        // Names this app does not know are ignored; its own are applied.
        #expect(defaults.bool(forKey: KeyboardPreferences.liveWordsKey))
    }

    @Test func importMergesListsIntoWhatThePhoneHas() throws {
        let merge = Self.fixture["merge"] as! [String: Any]
        let existing = merge["existing"] as! [String: Any]
        let want = merge["expected"] as! [String: Any]
        let defaults = Self.freshDefaults()
        defaults.set(
            Self.strings(existing["customWords"]).joined(separator: "\n"),
            forKey: LocalTranscriptionPreferences.vocabularyKey
        )
        defaults.set(
            WordReplacement.encode(Self.objects(existing["replacements"]).map {
                WordReplacement(heard: $0["heard"] as! String, written: $0["written"] as! String)
            }),
            forKey: LocalTranscriptionPreferences.replacementsKey
        )
        defaults.set(
            try JSONEncoder().encode(Self.objects(existing["snippets"]).map {
                Snippet(trigger: $0["trigger"] as! String, expansion: $0["expansion"] as! String)
            }),
            forKey: SnippetStore.key
        )
        var learned = LearnedWords()
        _ = SettingsRestore.restore(try SettingsBackup.decode(Self.backupData), defaults: defaults, learned: &learned)

        #expect(
            SettingsRestore.vocabularyTerms(defaults.string(forKey: LocalTranscriptionPreferences.vocabularyKey) ?? "")
                == Self.strings(want["customWords"])
        )
        let replacements = WordReplacement.decode(defaults.data(forKey: LocalTranscriptionPreferences.replacementsKey))
        #expect(replacements.map(\.heardForms) == Self.objects(want["replacements"]).map { Self.strings($0["heardForms"]) })
        #expect(replacements.map(\.written) == Self.objects(want["replacements"]).map { $0["written"] as! String })
        let snippets = try JSONDecoder().decode([Snippet].self, from: defaults.data(forKey: SnippetStore.key)!)
        #expect(snippets.map(\.trigger) == Self.objects(want["snippets"]).map { $0["trigger"] as! String })
        #expect(snippets.map(\.expansion) == Self.objects(want["snippets"]).map { $0["expansion"] as! String })
    }

    @Test func anUnknownVoiceModelLeavesTheSelectionAlone() throws {
        let text = #"{"format":"vocaphone-settings","schemaVersion":1,"voiceModel":{"onDevice":true,"id":"no-such-model"}}"#
        let defaults = Self.freshDefaults()
        defaults.set("sense-voice", forKey: LocalTranscriptionPreferences.modelKey)
        var learned = LearnedWords()
        let report = SettingsRestore.restore(try SettingsBackup.decode(Data(text.utf8)), defaults: defaults, learned: &learned)
        #expect(defaults.string(forKey: LocalTranscriptionPreferences.modelKey) == "sense-voice")
        #expect(report.model == .unavailable("no-such-model"))
    }

    @Test func aGatewayPhonesFileDoesNotSwitchThisPhoneToAGateway() throws {
        let text = #"{"format":"vocaphone-settings","schemaVersion":1,"voiceModel":{"onDevice":false,"id":""}}"#
        let defaults = Self.freshDefaults()
        defaults.set(true, forKey: LocalTranscriptionPreferences.enabledKey)
        var learned = LearnedWords()
        let report = SettingsRestore.restore(try SettingsBackup.decode(Data(text.utf8)), defaults: defaults, learned: &learned)
        #expect(defaults.bool(forKey: LocalTranscriptionPreferences.enabledKey))
        #expect(report.model == .gateway)
    }

    @Test func exportNeverCarriesTheGatewayOrItsToken() throws {
        let defaults = Self.freshDefaults()
        defaults.set("https://user:secret@gateway.example:8765", forKey: "gatewayURL")
        let text = String(
            decoding: SettingsRestore.export(defaults: defaults, learned: LearnedWords(), appVersion: "test").encoded(),
            as: UTF8.self
        )
        #expect(!text.contains("gateway.example"))
        let lowered = text.lowercased()
        for fragment in Self.strings(Self.fixture["forbiddenKeyFragments"]) {
            #expect(lowered.range(of: "\"[^\"]*\(fragment)[^\"]*\"\\s*:", options: .regularExpression) == nil, "\(fragment)")
        }
    }

    @Test func aLearnedTypingFixRoundTrips() {
        var learned = LearnedWords()
        for _ in 0..<LearnedWords.fixesBeforeLearning { learned.noteFix(typo: "teh", fix: "the") }
        learned.noteFix(typo: "wierd", fix: "weird")
        #expect(learned.learnedFixes.map { "\($0.typed)>\($0.fix)" } == ["teh>the"])
        #expect(learned.hasFixHistory(for: "Wierd"))
    }

    static func backup(words: String = "", snippets: String = "[]") throws -> SettingsBackup {
        try SettingsBackup.decode(Data(
            #"{"format":"vocaphone-settings","schemaVersion":1,"words":{\#(words)},"snippets":\#(snippets)}"#.utf8
        ))
    }

    @Test func thisPhonesBlocksAndLearnedWordsWinOverTheFile() throws {
        var learned = LearnedWords()
        learned.block("kanishk")
        learned.learn("darn")
        _ = SettingsRestore.restore(
            try Self.backup(words: #""keyboard":["Kanishk","Parakeet"],"blocked":["darn","heck"]"#),
            defaults: Self.freshDefaults(),
            learned: &learned
        )
        #expect(learned.isBlocked("kanishk"))
        #expect(!learned.contains("kanishk"))
        #expect(learned.contains("darn"))
        #expect(!learned.isBlocked("darn"))
        #expect(learned.contains("Parakeet"))
        #expect(learned.isBlocked("heck"))
    }

    @Test func anImportedBlockNeverDeletesThisPhonesTypingFixes() throws {
        var learned = LearnedWords()
        for _ in 0..<LearnedWords.fixesBeforeLearning { learned.noteFix(typo: "teh", fix: "the") }
        let report = SettingsRestore.restore(
            try Self.backup(words: #""blocked":["The","heck"]"#),
            defaults: Self.freshDefaults(),
            learned: &learned
        )
        #expect(learned.learnedFixes.map { "\($0.typed)>\($0.fix)" } == ["teh>the"])
        #expect(!learned.isBlocked("the"))
        #expect(learned.isBlocked("heck"))
        #expect(report.wordsAdded == 1)
    }

    @Test func turningQuickDictationOffInTheFileStopsStandby() {
        typealias Standby = SettingsRestore.Standby
        let on = Standby(enabled: true, duration: .tenMinutes)
        let off = Standby(enabled: false, duration: .tenMinutes)
        #expect(Standby.change(from: on, to: off) == .disable)
        #expect(Standby.change(from: off, to: on) == .enable)
        #expect(Standby.change(from: on, to: on) == .none)
        #expect(Standby.change(from: off, to: Standby(enabled: false, duration: .twentyMinutes)) == .none)
        #expect(Standby.change(from: on, to: Standby(enabled: true, duration: .twentyMinutes)) == .duration(.twentyMinutes))
    }

    @Test func importingQuickDictationOffWritesTheSwitchTheCoordinatorReads() throws {
        let defaults = Self.freshDefaults()
        defaults.set(true, forKey: KeyboardPreferences.quickDictationKey)
        var learned = LearnedWords()
        _ = SettingsRestore.restore(
            try SettingsBackup.decode(Data(
                #"{"format":"vocaphone-settings","schemaVersion":1,"settings":{"ios.quickDictation":false}}"#.utf8
            )),
            defaults: defaults,
            learned: &learned
        )
        #expect(defaults.object(forKey: KeyboardPreferences.quickDictationKey) as? Bool == false)
    }

    @Test func importSaysWhenTheLearnedWordsCouldNotBeSaved() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("settings-backup-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let backup = try Self.backup(words: #""keyboard":["Parakeet"]"#)

        #expect(LearnedWordStore(containerURL: directory).restore { learned in
            _ = SettingsRestore.restore(backup, defaults: Self.freshDefaults(), learned: &learned)
        })
        #expect(LearnedWordStore(containerURL: directory).snapshot().contains("Parakeet"))

        // A folder that is not there stands in for a full disk: the write throws.
        let missing = directory.appendingPathComponent("gone")
        #expect(!LearnedWordStore(containerURL: missing).restore { learned in
            _ = SettingsRestore.restore(backup, defaults: Self.freshDefaults(), learned: &learned)
        })
        #expect(!LearnedWordStore(containerURL: nil).restore { _ in })
        #expect(SettingsBackup.Failure.couldNotSave.errorDescription?.contains("import the file again") == true)
    }

    @Test func aFailedWordSaveStillCountsAsWrittenSettings() throws {
        // The settings land before the learned words are saved, so a failed
        // save must still hand Quick Dictation's new switch to the coordinator.
        let defaults = Self.freshDefaults()
        defaults.set(true, forKey: KeyboardPreferences.quickDictationKey)
        let backup = try SettingsBackup.decode(Data(
            #"{"format":"vocaphone-settings","schemaVersion":1,"settings":{"ios.quickDictation":false}}"#.utf8
        ))
        let saved = LearnedWordStore(containerURL: nil).restore { learned in
            _ = SettingsRestore.restore(backup, defaults: defaults, learned: &learned)
        }
        #expect(!saved)
        #expect(defaults.object(forKey: KeyboardPreferences.quickDictationKey) as? Bool == false)
        #expect(SettingsBackup.Failure.couldNotSave.settingsWereWritten)
        for failure in [SettingsBackup.Failure.notSettingsFile, .newerVersion, .tooLarge, .tooLargeToExport] {
            #expect(!failure.settingsWereWritten)
        }
    }

    @Test func aFullBlockedListKeepsEveryWordItHad() throws {
        var learned = LearnedWords()
        let start = Date(timeIntervalSince1970: 0)
        for n in 0..<LearnedWords.blockedCapacity {
            learned.block("word\(n)", now: start.addingTimeInterval(Double(n)))
        }
        let before = learned.blockedWords
        _ = SettingsRestore.restore(
            try Self.backup(words: #""blocked":["brandnew"]"#),
            defaults: Self.freshDefaults(),
            learned: &learned
        )
        #expect(learned.blockedWords == before)
    }

    @Test func aFullFixMemoryTakesNothingMore() throws {
        var learned = LearnedWords()
        for n in 0..<LearnedWords.fixCapacity { learned.noteFix(typo: "typo\(n)", fix: "fix\(n)") }
        _ = SettingsRestore.restore(
            try Self.backup(words: #""typingFixes":[{"typed":"teh","fix":"the"}]"#),
            defaults: Self.freshDefaults(),
            learned: &learned
        )
        #expect(!learned.hasFixHistory(for: "teh"))
        #expect(learned.fixHistoryCount == LearnedWords.fixCapacity)
    }

    @Test func longSavedTextComesBackWhole() throws {
        let long = String(repeating: "x", count: 50_000)
        let source = Self.freshDefaults()
        source.set(try JSONEncoder().encode([Snippet(trigger: "long one", expansion: long)]), forKey: SnippetStore.key)
        let data = try SettingsRestore.export(defaults: source, learned: LearnedWords(), appVersion: "test")
            .encodedForExport()
        let destination = Self.freshDefaults()
        var learned = LearnedWords()
        _ = SettingsRestore.restore(try SettingsBackup.decode(data), defaults: destination, learned: &learned)
        let snippets = try JSONDecoder().decode([Snippet].self, from: destination.data(forKey: SnippetStore.key)!)
        #expect(snippets.map(\.expansion) == [long])
    }

    @Test func exportRefusesAFileTooLargeToImportAgain() {
        let source = Self.freshDefaults()
        let huge = String(repeating: "x", count: SettingsBackup.maximumBytes)
        source.set(try? JSONEncoder().encode([Snippet(trigger: "huge", expansion: huge)]), forKey: SnippetStore.key)
        let backup = SettingsRestore.export(defaults: source, learned: LearnedWords(), appVersion: "test")
        #expect(throws: SettingsBackup.Failure.tooLargeToExport) { try backup.encodedForExport() }
    }

    @Test func layoutsNeverChosenExportAsTheOnesTheKeyboardShows() {
        let exported = BackupSettings.export(from: Self.freshDefaults())["typingLayouts"]
        #expect(exported == .strings(TypingLayout.forPreferredLanguages().map(\.id)))
        #expect(exported != .strings([]))
    }
}
