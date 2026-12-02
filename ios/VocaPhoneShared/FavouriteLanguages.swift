import Foundation

/// One language the keyboard can switch to, with the model that hears it.
struct FavouriteLanguage: Equatable, Hashable, Sendable {
    let language: String
    let modelID: String
}

/// The keyboard's language switch: two or three dictation languages, each
/// paired with a downloaded model, one tap apart (#422, #145).
///
/// A language alone is not enough to switch on. Parakeet does not hear Hindi
/// and IndicConformer does not hear English, so each favourite names the
/// model that will transcribe it, and switching changes both together.
///
/// The keyboard never loads a model: it writes the language and model to the
/// App Group, and the app, which records, reads them for the next dictation.
/// Which models are downloaded comes the other way, from the app
/// (`downloadedModelIDs`), because the keyboard cannot see the model files.
///
/// Hidden until there are `minimumShown` favourites with on-device
/// transcription on. Mirrors `FavouriteLanguages` on Android.
enum FavouriteLanguages {
    static let maximum = 3
    static let minimumShown = 2

    /// What one tap on the switch does.
    enum Step: Equatable {
        /// The model is on this iPhone: change language and model together.
        case use(FavouriteLanguage)
        /// The model is not: open the download instead of switching.
        case download(FavouriteLanguage)

        var favourite: FavouriteLanguage {
            switch self {
            case let .use(favourite), let .download(favourite): favourite
            }
        }
    }

    // MARK: Storage

    static let storageKey = "favouriteDictationLanguages"
    static let downloadedModelsKey = "downloadedLocalModelIDs"

    nonisolated(unsafe) private static let defaults = UserDefaults(
        suiteName: AppConfiguration.appGroupIdentifier
    )

    /// The favourites, in the order the switch cycles them.
    static var stored: [FavouriteLanguage] {
        get { decode(defaults?.string(forKey: storageKey)) }
        set { defaults?.set(encode(newValue), forKey: storageKey) }
    }

    /// The models the app last found on this iPhone. Written by the app
    /// whenever it re-reads setup, which includes every download landing or
    /// being removed; read by the keyboard as the switch is tapped.
    static var downloadedModelIDs: Set<String> {
        get { Set(defaults?.stringArray(forKey: downloadedModelsKey) ?? []) }
        set {
            let sorted = newValue.sorted()
            guard defaults?.stringArray(forKey: downloadedModelsKey) != sorted else { return }
            defaults?.set(sorted, forKey: downloadedModelsKey)
        }
    }

    /// The keyboard's tap: language and model, for the app to read when it
    /// next records. Only for `.use`, whose model the app last found on this
    /// iPhone.
    ///
    /// Also clears `selectedModelUnavailable`. That flag describes the
    /// previous selection; left set after switching to a downloaded model, it
    /// would stop the next Dictate at "Voice model needed" until the app
    /// happened to re-read setup.
    static func use(_ favourite: FavouriteLanguage) {
        guard let language = TranscriptionLanguage(rawValue: favourite.language) else { return }
        KeyboardPreferences.transcriptionLanguage = language
        LocalTranscriptionPreferences.modelIdentifier = favourite.modelID
        LocalTranscriptionPreferences.selectedModelUnavailable = false
    }

    // MARK: Logic

    /// Stored as `en:model-id,hi:model-id`. Unreadable or repeated entries are
    /// dropped rather than failing the list, Automatic is not a favourite (it
    /// names no language to switch to), and anything past `maximum` is ignored.
    static func decode(_ stored: String?) -> [FavouriteLanguage] {
        guard let stored, !stored.isEmpty else { return [] }
        var seen = Set<String>()
        var result: [FavouriteLanguage] = []
        for entry in stored.split(separator: ",", omittingEmptySubsequences: false) {
            guard let colon = entry.firstIndex(of: ":") else { continue }
            let language = entry[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let model = entry[entry.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard !language.isEmpty, language != automatic, !model.isEmpty,
                  seen.insert(language).inserted
            else { continue }
            result.append(FavouriteLanguage(language: language, modelID: model))
        }
        return Array(result.prefix(maximum))
    }

    static func encode(_ favourites: [FavouriteLanguage]) -> String {
        favourites.prefix(maximum).map { "\($0.language):\($0.modelID)" }.joined(separator: ",")
    }

    /// Whether the keyboard shows the switch at all.
    static func isShown(_ favourites: [FavouriteLanguage], onDevice: Bool) -> Bool {
        onDevice && favourites.count >= minimumShown
    }

    /// The favourite in force now, or nil when the settings match none of them.
    static func currentIndex(_ favourites: [FavouriteLanguage], language: String, modelID: String?) -> Int? {
        favourites.firstIndex { $0.language == language && $0.modelID == modelID }
    }

    /// The next favourite after the one in force, wrapping round; the first
    /// one when the settings match none. Nil when there is nothing to switch to.
    static func next(
        _ favourites: [FavouriteLanguage],
        language: String,
        modelID: String?,
        downloaded: Set<String>
    ) -> Step? {
        guard favourites.count >= minimumShown else { return nil }
        let index = currentIndex(favourites, language: language, modelID: modelID).map { $0 + 1 } ?? 0
        let target = favourites[index % favourites.count]
        let ready = downloaded.contains(target.modelID)
            && LocalModelCatalog.descriptor(for: target.modelID) != nil
        return ready ? .use(target) : .download(target)
    }

    /// What the switch shows: the language code, as on a globe key ("EN", "HI").
    static func label(_ language: String) -> String { language.uppercased() }

    /// The downloaded models that hear `language`, in the order Settings
    /// offers them: Choose model's own rows first (`ranking`, best first),
    /// then the rest by accuracy. Only downloaded models: a favourite is for
    /// switching now, not for browsing the catalog.
    static func models(
        for language: String,
        downloaded: Set<String>,
        ranking: [String]
    ) -> [LocalModelDescriptor] {
        func rank(_ model: LocalModelDescriptor) -> Int { ranking.firstIndex(of: model.id) ?? .max }
        return LocalModelCatalog.all
            .filter { downloaded.contains($0.id) && $0.covers(language) }
            .sorted {
                if rank($0) != rank($1) { return rank($0) < rank($1) }
                if $0.plain.accuracy != $1.plain.accuracy { return $0.plain.accuracy > $1.plain.accuracy }
                return $0.id < $1.id
            }
    }

    /// The model a newly added favourite starts with: the best downloaded one
    /// that hears it, or, when none does, Choose model's best, which Settings
    /// then offers to download.
    static func defaultModel(for language: String, downloaded: Set<String>, ranking: [String]) -> String? {
        models(for: language, downloaded: downloaded, ranking: ranking).first?.id ?? ranking.first
    }

    /// The language codes a favourite can be added for: those with a model
    /// already downloaded that hears them, or one Choose model would offer
    /// this iPhone. A language with neither could only be added with no model.
    static func addableLanguages(deviceMemoryGB: Int, downloaded: Set<String>) -> Set<String> {
        Set(TranscriptionLanguage.allCases.map(\.rawValue).filter { code in
            code != automatic
                && defaultModel(
                    for: code,
                    downloaded: downloaded,
                    ranking: ranking(for: code, deviceMemoryGB: deviceMemoryGB)
                ) != nil
        })
    }

    /// Choose model's rows for `language`, best first: the order `models` follows.
    static func ranking(for language: String, deviceMemoryGB: Int) -> [String] {
        LocalModelCatalog.modelChoices(deviceMemoryGB: deviceMemoryGB, languages: [language]).map(\.model.id)
    }

    /// Adds `favourite`, or changes the model of the language already there.
    /// A fourth language is refused: the list is unchanged.
    static func put(_ favourite: FavouriteLanguage, into favourites: [FavouriteLanguage]) -> [FavouriteLanguage] {
        var result = favourites
        if let index = result.firstIndex(where: { $0.language == favourite.language }) {
            result[index] = favourite
        } else if result.count < maximum {
            result.append(favourite)
        }
        return result
    }

    static func remove(_ language: String, from favourites: [FavouriteLanguage]) -> [FavouriteLanguage] {
        favourites.filter { $0.language != language }
    }

    private static let automatic = TranscriptionLanguage.automatic.rawValue
}
