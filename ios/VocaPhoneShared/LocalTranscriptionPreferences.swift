import Foundation

/// The local engine preference is shared by the app and keyboard through the
/// App Group. The keyboard never loads a model: it only reads this switch when
/// it creates a session, while the containing app performs the inference.
enum LocalTranscriptionPreferences {
    static let enabledKey = "localTranscriptionEnabled"
    static let modelKey = "localTranscriptionModel"
    static let qualityKey = "localTranscriptionQuality"
    static let vocabularyKey = "localTranscriptionVocabulary"
    static let replacementsKey = "localTranscriptionReplacements"
    static let nearbyTextKey = "dictationUsesNearbyText"
    static let transcriptRetentionKey = "transcriptRetention"

    nonisolated(unsafe) private static let defaults = UserDefaults(
        suiteName: AppConfiguration.appGroupIdentifier
    )

    static var enabled: Bool {
        get { defaults?.bool(forKey: enabledKey) ?? false }
        set { defaults?.set(newValue, forKey: enabledKey) }
    }

    /// Setting it also clears `retiredModelReplacement`: every write except the
    /// migration's is a model the person chose, and "Your voice model was
    /// updated" would be a false explanation if that model later went missing.
    /// The migration writes its marker straight after. `retiredModelLanguage`
    /// goes only with a different model: choosing the replacement again is how
    /// it is downloaded.
    static var modelIdentifier: String? {
        get { defaults?.string(forKey: modelKey) }
        set { defaults.map { chooseModel(newValue, in: $0) } }
    }

    /// A switch of model that is not a choice of one for good: to a favourite,
    /// or to a download that finished later. `retiredModelLanguage` stays for
    /// when the replacement is used again.
    static func switchModel(to id: String) {
        defaults.map { chooseModel(id, forGood: false, in: $0) }
    }

    static func chooseModel(_ id: String?, forGood: Bool = true, in defaults: UserDefaults) {
        if forGood, id != defaults.string(forKey: modelKey) {
            defaults.removeObject(forKey: retiredModelLanguageKey)
        }
        defaults.set(id, forKey: modelKey)
        defaults.removeObject(forKey: retiredModelReplacementKey)
    }

    static let selectedModelUnavailableKey = "localTranscriptionSelectedModelUnavailable"

    /// Whether on-device transcription is selected and its model is not on
    /// this iPhone, as the containing app last found it.
    ///
    /// The keyboard cannot look for model files — they live in the app's own
    /// container — and without this a Dictate tap with no model opened the
    /// app, failed there, and came back as "Transcription failed" with a
    /// button that went round the same loop. The app writes it whenever it
    /// re-reads setup, which includes every download landing or being removed
    /// and every change of model. A missing value reads as available: a stale
    /// "no" must not be able to lock someone out of dictating.
    static var selectedModelUnavailable: Bool {
        get { defaults?.bool(forKey: selectedModelUnavailableKey) ?? false }
        set {
            guard defaults?.bool(forKey: selectedModelUnavailableKey) != newValue else { return }
            defaults?.set(newValue, forKey: selectedModelUnavailableKey)
        }
    }

    /// Dictate would only fail for want of a model. Read by the keyboard as a
    /// Dictate is tapped, so the answer is current to the app's last look.
    static var dictationNeedsVoiceModel: Bool {
        enabled && selectedModelUnavailable
    }

    static let retiredModelReplacementKey = "localTranscriptionRetiredModelReplacement"

    /// The model the retired-model migration moved this iPhone onto, or nil.
    ///
    /// The picker offers it back as a one-tap download while it is still the
    /// selection and not on this iPhone, because the migration can change the
    /// setting but cannot fetch hundreds of megabytes on its own.
    static var retiredModelReplacement: String? {
        get { defaults?.string(forKey: retiredModelReplacementKey) }
        set { defaults?.set(newValue, forKey: retiredModelReplacementKey) }
    }

    static let retiredModelLanguageKey = "localTranscriptionRetiredModelLanguage"

    /// The language a retired single-language model wrote, while the model that
    /// took its place is in use, or nil. It is one the user speaks, whatever the
    /// iPhone says; see `KeyboardInputLanguages.spoken`.
    static var retiredModelLanguage: String? {
        guard modelIdentifier == RetiredLocalModels.listeningReplacement else { return nil }
        return defaults?.string(forKey: retiredModelLanguageKey)
    }

    /// The selection is a replacement the migration chose, not the user.
    static var selectionIsRetiredModelReplacement: Bool {
        guard enabled, let id = modelIdentifier else { return false }
        return id == retiredModelReplacement
    }

    /// How much decoding work the local engines may spend. Read at inference
    /// time rather than passed down, so a change takes effect on the next
    /// dictation without a session needing to carry it.
    static var quality: TranscriptionQuality {
        get { TranscriptionQuality.fromStored(defaults?.string(forKey: qualityKey)) }
        set { defaults?.set(newValue.rawValue, forKey: qualityKey) }
    }

    /// Names and jargon to bias an on-device Whisper model toward, exactly as
    /// the user typed them. `CustomVocabulary` does the parsing, so the text
    /// they see back is the text they wrote.
    /// How long finished transcripts are kept on this iPhone.
    static var transcriptRetention: TranscriptRetention {
        get { TranscriptRetention.fromStored(defaults?.string(forKey: transcriptRetentionKey)) }
        set { defaults?.set(newValue.rawValue, forKey: transcriptRetentionKey) }
    }

    static var customVocabulary: String {
        get { defaults?.string(forKey: vocabularyKey) ?? "" }
        set { defaults?.set(newValue, forKey: vocabularyKey) }
    }

    /// The user's "heard → written" replacements, next to the vocabulary they
    /// work with. JSON, like snippets; unreadable storage is no replacements
    /// rather than a failed dictation. See `WordReplacements`.
    static var replacements: [WordReplacement] {
        get { WordReplacement.decode(defaults?.data(forKey: replacementsKey)) }
        set { defaults?.set(WordReplacement.encode(newValue), forKey: replacementsKey) }
    }

    /// Whether a dictation started from the keyboard takes names and
    /// identifiers from the text around the cursor (`ContextTerms`). On unless
    /// the user turned it off. Read by the keyboard before it extracts
    /// anything and by the app before it uses what it was handed.
    static var usesNearbyText: Bool {
        get { defaults?.object(forKey: nearbyTextKey) as? Bool ?? true }
        set { defaults?.set(newValue, forKey: nearbyTextKey) }
    }
}
