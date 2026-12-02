import Foundation
import Testing

/// Mirrors `FavouriteLanguagesTest` on Android.
struct FavouriteLanguagesTests {
    private let english = FavouriteLanguage(language: "en", modelID: "parakeet-tdt-ctc-110m-en")
    private let hindi = FavouriteLanguage(language: "hi", modelID: "indic-conformer-hi")
    private let russian = FavouriteLanguage(language: "ru", modelID: "giga-am-v4-ru")
    private var all: Set<String> { [english.modelID, hindi.modelID, russian.modelID] }
    private let whisperSmall = "openai_whisper-small_216MB"

    @Test func storageRoundTrips() {
        let favourites = [english, hindi, russian]
        #expect(FavouriteLanguages.decode(FavouriteLanguages.encode(favourites)) == favourites)
    }

    @Test func decodeDropsWhatCannotBeSwitchedTo() {
        // Malformed, Automatic, a repeated language, and a fourth entry.
        let stored = "en:parakeet-tdt-ctc-110m-en,garbage,auto:\(whisperSmall),:x,en:openai_whisper-base,"
            + "hi:indic-conformer-hi,ru:giga-am-v4-ru,fr:\(whisperSmall)"
        #expect(FavouriteLanguages.decode(stored) == [english, hindi, russian])
        #expect(FavouriteLanguages.decode(nil).isEmpty)
        #expect(FavouriteLanguages.decode("").isEmpty)
    }

    @Test func hiddenUntilTwoFavouritesOnDevice() {
        #expect(!FavouriteLanguages.isShown([], onDevice: true))
        #expect(!FavouriteLanguages.isShown([english], onDevice: true))
        #expect(FavouriteLanguages.isShown([english, hindi], onDevice: true))
        // A gateway picks its own model: nothing to pair a language with.
        #expect(!FavouriteLanguages.isShown([english, hindi], onDevice: false))
    }

    @Test func nextCyclesInOrderAndWraps() {
        let favourites = [english, hindi, russian]
        #expect(FavouriteLanguages.next(favourites, language: "en", modelID: english.modelID, downloaded: all) == .use(hindi))
        #expect(FavouriteLanguages.next(favourites, language: "hi", modelID: hindi.modelID, downloaded: all) == .use(russian))
        #expect(FavouriteLanguages.next(favourites, language: "ru", modelID: russian.modelID, downloaded: all) == .use(english))
    }

    @Test func settingsThatMatchNoFavouriteStartAtTheFirst() {
        let favourites = [english, hindi]
        // Same language, a different model chosen in Settings: not a favourite.
        #expect(FavouriteLanguages.next(favourites, language: "en", modelID: whisperSmall, downloaded: all) == .use(english))
        #expect(FavouriteLanguages.next(favourites, language: "auto", modelID: nil, downloaded: all) == .use(english))
    }

    @Test func aMissingModelAsksForTheDownloadInsteadOfSwitching() {
        let favourites = [english, hindi]
        #expect(
            FavouriteLanguages.next(favourites, language: "en", modelID: english.modelID, downloaded: [english.modelID])
                == .download(hindi)
        )
        // A model the catalog no longer ships cannot be switched to either.
        let retired = FavouriteLanguage(language: "fr", modelID: "whisper-retired")
        #expect(
            FavouriteLanguages.next(
                [english, retired], language: "en", modelID: english.modelID,
                downloaded: all.union([retired.modelID])
            ) == .download(retired)
        )
    }

    @Test func nothingToSwitchToWithFewerThanTwo() {
        #expect(FavouriteLanguages.next([english], language: "hi", modelID: hindi.modelID, downloaded: all) == nil)
        #expect(FavouriteLanguages.next([], language: "en", modelID: english.modelID, downloaded: all) == nil)
    }

    @Test func labelIsTheLanguageCode() {
        #expect(FavouriteLanguages.label("en") == "EN")
        #expect(FavouriteLanguages.label("yue") == "YUE")
    }

    @Test func modelsOffersOnlyDownloadedModelsThatHearTheLanguage() {
        let downloaded: Set<String> = ["parakeet-tdt-ctc-110m-en", "indic-conformer-hi", whisperSmall]
        let hindiModels = FavouriteLanguages.models(
            for: "hi", downloaded: downloaded, ranking: ["indic-conformer-hi"]
        ).map(\.id)
        // Parakeet English does not hear Hindi; Whisper Small does.
        #expect(hindiModels == ["indic-conformer-hi", whisperSmall])
        #expect(FavouriteLanguages.models(for: "hi", downloaded: [], ranking: ["indic-conformer-hi"]).isEmpty)
    }

    @Test func modelsFollowsTheRanking() {
        let downloaded: Set<String> = ["parakeet-tdt-ctc-110m-en", whisperSmall]
        let ranked = FavouriteLanguages.models(
            for: "en", downloaded: downloaded, ranking: [whisperSmall, "parakeet-tdt-ctc-110m-en"]
        ).map(\.id)
        #expect(ranked == [whisperSmall, "parakeet-tdt-ctc-110m-en"])
    }

    @Test func defaultModelPrefersADownloadAndFallsBackToTheBestChoice() {
        let ranking = ["indic-conformer-hi", whisperSmall]
        #expect(FavouriteLanguages.defaultModel(for: "hi", downloaded: [whisperSmall], ranking: ranking) == whisperSmall)
        #expect(FavouriteLanguages.defaultModel(for: "hi", downloaded: [], ranking: ranking) == "indic-conformer-hi")
        #expect(FavouriteLanguages.defaultModel(for: "hi", downloaded: [], ranking: []) == nil)
    }

    @Test func rankingIsChooseModelsRowsForTheLanguage() {
        #expect(
            FavouriteLanguages.ranking(for: "hi", deviceMemoryGB: 8)
                == LocalModelCatalog.modelChoices(deviceMemoryGB: 8, languages: ["hi"]).map(\.model.id)
        )
    }

    @Test func addableLanguagesNeedAModelOrAChoice() {
        let addable = FavouriteLanguages.addableLanguages(deviceMemoryGB: 8, downloaded: [])
        #expect(addable.contains("en"))
        #expect(addable.contains("hi"))
        #expect(!addable.contains("auto"))
        // Whatever Choose model offers, a downloaded model that hears it counts.
        let viaDownload = FavouriteLanguages.addableLanguages(deviceMemoryGB: 1, downloaded: [whisperSmall])
        for code in TranscriptionLanguage.allCases.map(\.rawValue) where code != "auto" {
            #expect(viaDownload.contains(code) == (LocalModelCatalog.descriptor(for: whisperSmall)!.covers(code)
                || !LocalModelCatalog.modelChoices(deviceMemoryGB: 1, languages: [code]).isEmpty))
        }
    }

    @Test func putReplacesALanguageAndCapsAtThree() {
        let two = [english, hindi]
        let changed = FavouriteLanguages.put(FavouriteLanguage(language: "hi", modelID: whisperSmall), into: two)
        #expect(changed == [english, FavouriteLanguage(language: "hi", modelID: whisperSmall)])
        let three = FavouriteLanguages.put(russian, into: two)
        #expect(three == [english, hindi, russian])
        #expect(FavouriteLanguages.put(FavouriteLanguage(language: "fr", modelID: whisperSmall), into: three) == three)
        #expect(FavouriteLanguages.remove("hi", from: three) == [english, russian])
    }

    /// A favourite only reaches `use` when its model is downloaded, so the
    /// stale "model missing" flag from the previous selection must not keep
    /// blocking Dictate.
    @Test func usingADownloadedFavouriteClearsTheMissingModelFlag() {
        let language = KeyboardPreferences.transcriptionLanguage
        let model = LocalTranscriptionPreferences.modelIdentifier
        let retired = LocalTranscriptionPreferences.retiredModelReplacement
        let unavailable = LocalTranscriptionPreferences.selectedModelUnavailable
        defer {
            KeyboardPreferences.transcriptionLanguage = language
            LocalTranscriptionPreferences.modelIdentifier = model
            LocalTranscriptionPreferences.retiredModelReplacement = retired
            LocalTranscriptionPreferences.selectedModelUnavailable = unavailable
        }
        LocalTranscriptionPreferences.selectedModelUnavailable = true
        FavouriteLanguages.use(hindi)
        #expect(KeyboardPreferences.transcriptionLanguage == .hindi)
        #expect(LocalTranscriptionPreferences.modelIdentifier == hindi.modelID)
        #expect(!LocalTranscriptionPreferences.selectedModelUnavailable)
    }
}
