import Foundation
import Testing

struct LocalModelCatalogTests {
    @Test func omnilingualIsAnOptionalGreedyModelWithExplicitCoverage() throws {
        let model = try #require(LocalModelCatalog.descriptor(for: "omnilingual-300m-ctc"))
        #expect(model.covers("ar"))
        #expect(model.covers("sw"))
        #expect(model.covers("hi"))
        #expect(model.detectsLanguageAutomatically)
        #expect(model.sherpaFamily?.acceptsLanguage == false)
        #expect(model.sherpaFamily?.supportsBeamSearch == false)
        #expect(model.translationTargets.isEmpty)
        #expect(!model.supportsCustomVocabulary)
        #expect(model.minimumRamGB == 6)
        #expect(model.maker == .meta)
        #expect(!LocalModelCatalog.accuracyRanking(for: "hi").contains(model.id))
    }

    @Test func aModelThatIgnoresQualityIsNeverReloadedForIt() throws {
        // The loaded recognizer is remembered by this value. Compared with the
        // raw setting, Fast and Accurate looked like a reload every time.
        let model = try #require(LocalModelCatalog.descriptor(for: "parakeet-tdt-ctc-110m-en"))
        #expect(model.sherpaFamily?.nativeConfigVariesWithQuality == false)
        let built = Set(TranscriptionQuality.allCases.map(model.recognizerQuality))
        #expect(built == [.default])
    }

    @Test func fourierUsesItsPinnedEnglishPack() throws {
        let model = try #require(LocalModelCatalog.descriptor(for: "oruk-fourier-2b"))
        #expect(model.englishOnly && model.maker == .oruk)
        #expect(model.translationTargets.isEmpty)
        // This unhosted test target has no app resources. Decode the same
        // pin file and type the application bundles on the device.
        let manifestURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("VocaPhoneApp/Models/sherpa_model_pins.json")
        let manifest = try JSONDecoder().decode(
            LocalModelIntegrity.SherpaManifest.self, from: Data(contentsOf: manifestURL)
        )
        let pins = try #require(manifest.models[model.id])
        #expect(pins.pathPrefix == "onnx/sherpa-int8")
        #expect(pins.files.count == 11)
        let decoderData = try #require(pins.files.first { $0.path == "decoder.int8.onnx.data" })
        #expect(
            LocalModelIntegrity.remotePath(for: decoderData, pathPrefix: pins.pathPrefix)
                == "onnx/sherpa-int8/decoder.int8.onnx.data"
        )
        let config = try #require(pins.files.last)
        #expect(config.path == "config.json")
        #expect(config.remotePath == "config.json")
        #expect(
            LocalModelIntegrity.remotePath(for: config, pathPrefix: pins.pathPrefix)
                == "config.json"
        )
        let phases = LocalModelIntegrity.downloadPhases(
            for: pins.files,
            pathPrefix: pins.pathPrefix,
            largeFileThreshold: 32 * 1024 * 1024
        )
        #expect(phases.final.map(\.path) == ["config.json"])
        #expect(!phases.small.contains { $0.path == "config.json" })
        #expect(!phases.large.contains { $0.path == "config.json" })
        #expect(phases.small.count + phases.large.count + phases.final.count == pins.files.count)
    }

    @Test func sherpaModelsAreAvailableAlongsideWhisperKit() {
        let sherpa = LocalModelCatalog.all.filter { $0.engine == .sherpaOnnx }
        #expect(sherpa.count == 39)
        #expect(sherpa.allSatisfy { $0.repository != nil && $0.revision != nil })
        #expect(sherpa.allSatisfy { $0.sherpaFamily != nil })
    }

    @Test func sherpaLanguageContractsMatchTheirFamilies() {
        #expect(LocalModelCatalog.descriptor(for: "canary-180m-flash")?.languageCodes == ["en", "de", "es", "fr"])
        #expect(LocalModelCatalog.descriptor(for: "giga-am-v4-ru")?.languageCodes == ["ru"])
        // Detecting the language is not the same as covering every language:
        // Parakeet v3 decides for itself, and knows exactly 25.
        let parakeet = LocalModelCatalog.descriptor(for: "parakeet-tdt-0.6b-ultra")
        #expect(parakeet?.detectsLanguageAutomatically == true)
        #expect(parakeet?.languageCodes.count == 25)
        #expect(parakeet?.languageCodes.contains("ru") == true)
        #expect(parakeet?.languageCodes.contains("hi") == false)
        // SenseVoice takes a language on its sherpa config, so a pick reaches
        // the decoder rather than only the punctuation.
        let senseVoice = LocalModelCatalog.descriptor(for: "sense-voice")
        #expect(senseVoice?.detectsLanguageAutomatically == false)
        #expect(senseVoice?.languageCodes == ["zh", "en", "ja", "ko", "yue"])
    }

    /// The point of declaring Parakeet's coverage: every one of its 25 languages
    /// has to be a row the user can actually reach.
    @Test func everyLanguageAModelCoversHasAPickerEntry() {
        let picker = LocalModelLanguages.picker
        let parakeet = LocalModelCatalog.descriptor(for: "parakeet-tdt-0.6b-ultra")
        #expect(parakeet?.languageCodes.count == 25)
        for model in LocalModelCatalog.all {
            #expect(
                model.languageCodes.isSubset(of: picker),
                "\(model.id) covers codes the picker cannot show: \(model.languageCodes.subtracting(picker))"
            )
        }
    }

    /// Cantonese is language 100. Offering it on a Whisper build that stops at
    /// 99 would not fail, it would silently decode against the wrong token.
    @Test func cantoneseIsOfferedOnlyWhereItDecodes() {
        let small = LocalModelCatalog.descriptor(for: "openai_whisper-small_216MB")
        #expect(small?.selectableLanguageCodes.contains("yue") == false)
        #expect(small?.selectableLanguageCodes.contains("hi") == true)
        let largeV3 = LocalModelCatalog.all.first { $0.id.contains("large-v3") }
        #expect(largeV3?.selectableLanguageCodes.isEmpty == true)
        #expect(
            LocalModelCatalog.descriptor(for: "sense-voice")?
                .selectableLanguageCodes.contains("yue") == true
        )
    }

    /// The lead pick follows the phone's language, and Parakeet leads wherever
    /// the memory holds it rather than a tiny model the phone does not need.
    @Test func recommendationLeadsWithParakeetThenFallsBackByMemory() {
        #expect(
            LocalModelCatalog.recommended(deviceMemoryGB: 4, language: "en").id
                == "parakeet-unified-0.6b-en"
        )
        // The 132 MB Parakeet 110M fits a 2 GB phone as well, so it is the
        // English answer everywhere the 0.6B does not fit.
        #expect(
            LocalModelCatalog.recommended(deviceMemoryGB: 3, language: "en").id
                == "parakeet-tdt-ctc-110m-en"
        )
        #expect(
            LocalModelCatalog.recommended(deviceMemoryGB: 2, language: "en").id
                == "parakeet-tdt-ctc-110m-en"
        )
    }

    /// The list is what makes a 670 MB default acceptable: someone on cellular
    /// can see a small answer to the same question without going hunting through
    /// the catalog.
    @Test func picksCoverAccuracyBreadthAndASmallDownload() {
        let english = LocalModelCatalog.recommendations(deviceMemoryGB: 8, language: "en")
        #expect(english.map(\.role) == [.english, .multilingual, .compact])
        #expect(english[0].model.id == "parakeet-unified-0.6b-en")
        #expect(english[1].model.id == "parakeet-tdt-0.6b-ultra")
        #expect(english[2].model.sizeBytes < english[0].model.sizeBytes)

        // A regional language leads with its own specialist and still sees the
        // multilingual and English answers next to it.
        let russian = LocalModelCatalog.recommendations(deviceMemoryGB: 8, language: "ru")
        #expect(russian[0].role == .regional)
        #expect(russian[0].model.id == "giga-am-v4-ru")
        #expect(russian[1].model.id == "parakeet-tdt-0.6b-ultra")
        #expect(russian.count >= 3)
    }

    /// Two keyboards, one card in first place. It has to be the one that can
    /// hear both of them — the Russian specialist used to lead here, and it
    /// does not transcribe a word of the English keyboard sitting next to it.
    @Test func twoKeyboardLanguagesLeadWithTheModelThatCoversBoth() {
        let spoken = LocalModelCatalog.spokenLanguages(
            device: "en",
            keyboards: ["en-US", "ru-RU"]
        )
        #expect(spoken == ["en", "ru"])
        let picks = LocalModelCatalog.recommendations(deviceMemoryGB: 8, languages: spoken)
        #expect(picks[0].role == .multilingual)
        #expect(picks[0].model.covers("en"))
        #expect(picks[0].model.covers("ru"))
        // The specialists stay, as alternates rather than as the answer.
        #expect(picks.contains { $0.model.id == "giga-am-v4-ru" })
        #expect(picks.contains { $0.model.id == "parakeet-unified-0.6b-en" })
    }

    /// One keyboard language still leads with its specialist: there is nothing
    /// for a multilingual model to cover that the specialist does not.
    @Test func aSingleKeyboardLanguageStillLeadsWithItsSpecialist() {
        let spoken = LocalModelCatalog.spokenLanguages(device: "en", keyboards: ["ru-RU"])
        #expect(spoken == ["ru"])
        let picks = LocalModelCatalog.recommendations(deviceMemoryGB: 8, languages: spoken)
        #expect(picks[0].role == .regional)
        #expect(picks[0].model.id == "giga-am-v4-ru")
    }

    @Test func everyEnabledKeyboardLanguageIsInTheSpokenList() {
        let spoken = LocalModelCatalog.spokenLanguages(
            device: "en",
            keyboards: ["en-US", "zh-Hans", "ja", "ko", "ru-RU"]
        )
        #expect(spoken == ["en", "zh", "ja", "ko", "ru"])
        let picks = LocalModelCatalog.recommendations(deviceMemoryGB: 8, languages: spoken)
        #expect(picks.contains { $0.model.id == "giga-am-v4-ru" })
        #expect(picks.contains { $0.model.id == "sense-voice" })
    }

    @Test func noChineseModelWithoutAChineseKeyboard() {
        let spoken = LocalModelCatalog.spokenLanguages(
            device: "en",
            keyboards: ["en-US", "ru-RU"]
        )
        #expect(spoken == ["en", "ru"])
        let picks = LocalModelCatalog.recommendations(deviceMemoryGB: 8, languages: spoken)
        #expect(!picks.contains { $0.model.id == "sense-voice" })
    }

    /// The phone region and preferred-language list are not keyboards. A
    /// Chinese iPhone with a Russian layout must not get a Chinese model.
    @Test func deviceLanguageDoesNotInventAKeyboard() {
        let spoken = LocalModelCatalog.spokenLanguages(
            device: "zh",
            keyboards: ["en-US", "ru-RU"]
        )
        #expect(spoken == ["en", "ru"])
        #expect(!spoken.contains("zh"))
        let picks = LocalModelCatalog.recommendations(deviceMemoryGB: 8, languages: spoken)
        #expect(picks.contains { $0.model.id == "giga-am-v4-ru" })
        #expect(!picks.contains { $0.model.id == "sense-voice" })
    }

    @Test func emptyKeyboardsFallBackToThePhoneLanguage() {
        let spoken = LocalModelCatalog.spokenLanguages(
            device: "ru",
            keyboards: ["emoji", "com.vocahq.vocaphone.keyboard"]
        )
        #expect(spoken == ["ru"])
    }

    @Test func normalizedLanguageCodeSkipsEmojiDictationAndBundles() {
        #expect(LocalModelCatalog.normalizedLanguageCode("emoji") == nil)
        #expect(LocalModelCatalog.normalizedLanguageCode("dictation") == nil)
        #expect(LocalModelCatalog.normalizedLanguageCode("com.vocahq.vocaphone.keyboard") == nil)
        #expect(LocalModelCatalog.normalizedLanguageCode("ru_RU@sw=Russian") == "ru")
        #expect(LocalModelCatalog.normalizedLanguageCode("zh-Hans") == "zh")
        #expect(LocalModelCatalog.normalizedLanguageCode("yue-Hant") == "yue")
        #expect(LocalModelCatalog.normalizedLanguageCode("en-US") == "en")
        #expect(LocalModelCatalog.normalizedLanguageCode("auto") == nil)
    }

    @Test func multilingualPickCoversEveryLanguageOnThePhone() {
        let pick = LocalModelCatalog.bestMultilingual(
            deviceMemoryGB: 8,
            languages: ["ru", "en"]
        )
        #expect(pick?.id == "parakeet-tdt-0.6b-ultra")
        #expect(pick?.covers("en") == true)
        #expect(pick?.covers("ru") == true)
    }

    /// An English iPhone that also types Hindi. A model covering both used to
    /// lead, which put an Asian-language model above Parakeet — the best
    /// English model this phone can run — under FOR YOU.
    @Test func anEnglishPhoneWithAnIndicKeyboardLeadsWithTheBestEnglishModel() {
        let spoken = LocalModelCatalog.spokenLanguages(
            device: "en",
            keyboards: ["hi-IN", "en-IN"]
        )
        #expect(spoken == ["en", "hi"])
        let picks = LocalModelCatalog.recommendations(deviceMemoryGB: 6, languages: spoken)
        #expect(picks[0].model.id == "parakeet-unified-0.6b-en")
        #expect(picks.contains { $0.model.covers("hi") })
    }

    /// The phone language leads only when it is typed too. Globe order is not
    /// a preference, so a Hindi keyboard listed first must not outrank it.
    @Test func thePhoneLanguageLeadsTheKeyboardsItIsOn() {
        #expect(
            LocalModelCatalog.spokenLanguages(device: "en", keyboards: ["hi-IN", "en-US"])
                == ["en", "hi"]
        )
        #expect(
            LocalModelCatalog.spokenLanguages(device: "en", keyboards: ["hi-IN"]) == ["hi"]
        )
    }

    /// First run offers only the most accurate models. A wide model that
    /// merely covers English stays in More models; the small Parakeet is on the
    /// English accuracy list, so it takes the third card as the one download
    /// that is not 660 MB.
    @Test func onboardingOffersOnlyTheMostAccurateModels() {
        let picks = LocalModelCatalog.onboardingRecommendations(deviceMemoryGB: 6, languages: ["en"])
        #expect(picks.map(\.model.id) == [
            "parakeet-unified-0.6b-en", "parakeet-tdt-0.6b-ultra", "parakeet-tdt-ctc-110m-en",
        ])
        #expect(picks.allSatisfy { LocalModelCatalog.isHighAccuracy($0.model, for: "en") })
    }

    /// A second keyboard earns its own most accurate model, after the phone
    /// language's best.
    @Test func onboardingKeepsTheBestModelForASecondKeyboard() {
        let picks = LocalModelCatalog.onboardingRecommendations(
            deviceMemoryGB: 6,
            languages: ["en", "hi"]
        )
        #expect(picks.count == 3)
        #expect(picks[0].model.id == "parakeet-unified-0.6b-en")
        #expect(picks.contains { $0.model.id == "indic-conformer-hi" })
    }

    /// IndicConformer is the Hindi model where it fits: about a quarter of
    /// Whisper Small's errors on FLEURS Hindi. A phone that cannot hold it
    /// still gets a Hindi model rather than an English one.
    @Test func hindiLeadsWithIndicConformerWhereItFits() {
        #expect(LocalModelCatalog.recommended(deviceMemoryGB: 6, language: "hi").id == "indic-conformer-hi")
        #expect(LocalModelCatalog.recommended(deviceMemoryGB: 3, language: "hi").covers("hi"))
        let choices = LocalModelCatalog.modelChoices(deviceMemoryGB: 6, languages: ["hi"])
        #expect(choices.first?.model.id == "indic-conformer-hi")
        #expect(choices.first { $0.kind == .smaller }?.model.id == "tinyasr-hi-mr-ur")
    }

    /// The page leads with the chosen language's model. A Croatian speaker
    /// with a Hindi keyboard was shown "Asian languages" as FOR YOU, under
    /// "Most accurate for Croatian".
    @Test func onboardingLeadsWithTheChosenLanguagesBestModel() {
        let picks = LocalModelCatalog.onboardingRecommendations(
            deviceMemoryGB: 6,
            languages: ["hr", "en", "hi"]
        )
        #expect(picks.first?.model.id == "tinyasr-bg-sr-hr-sl")
        // The one that hears English too stays on the page.
        let two = LocalModelCatalog.onboardingRecommendations(deviceMemoryGB: 6, languages: ["hr", "en"])
        #expect(two.contains { $0.model.id == "parakeet-tdt-0.6b-ultra" })
    }

    /// Parakeet Unified replaced v2 as the English answer: the same download
    /// and memory, fewer errors. v2 has left the catalog and retires onto it.
    @Test func theEarlierEnglishParakeetHasRetiredOntoUnified() {
        #expect(LocalModelCatalog.descriptor(for: "parakeet-tdt-0.6b-v2-en") == nil)
        #expect(
            RetiredLocalModels.replacement(for: "parakeet-tdt-0.6b-v2-en", deviceMemoryGB: 6)
                == "parakeet-unified-0.6b-en"
        )
    }

    @Test func choicesAreBestSmallerAndWiderForEnglish() {
        let choices = LocalModelCatalog.modelChoices(deviceMemoryGB: 6, languages: ["en"])
        #expect(choices.map(\.kind) == [.best, .smaller, .moreLanguages])
        #expect(choices.map(\.model.id) == [
            "parakeet-unified-0.6b-en", "parakeet-tdt-ctc-110m-en", "parakeet-tdt-0.6b-ultra",
        ])
    }

    /// Foundation rewrites "tl" to "fil" and "no" to "nb". Both are picker
    /// languages, and losing them sent those speakers English models.
    @Test func filipinoAndNorwegianSurviveNormalizing() {
        #expect(LocalModelCatalog.normalizedLanguageCode("tl") == "tl")
        #expect(LocalModelCatalog.normalizedLanguageCode("fil-PH") == "tl")
        #expect(LocalModelCatalog.normalizedLanguageCode("no") == "no")
        #expect(LocalModelCatalog.normalizedLanguageCode("nb-NO") == "no")
    }

    /// Every row covers the language, each model appears once, the smaller
    /// row is a real saving, and the wider row hears more than the best.
    @Test func choicesHoldTheirPromisesForEveryLanguage() {
        for language in TranscriptionLanguage.allCases where language != .automatic {
            for memory in [2, 3, 4, 6, 8] {
                let choices = LocalModelCatalog.modelChoices(
                    deviceMemoryGB: memory,
                    languages: [language.rawValue]
                )
                guard let best = choices.first else { continue }
                #expect(best.kind == .best)
                #expect(Set(choices.map(\.model.id)).count == choices.count)
                for choice in choices {
                    #expect(choice.model.covers(language.rawValue), "\(choice.model.id) for \(language)")
                    #expect(memory >= choice.model.minimumRamGB)
                }
                if let smaller = choices.first(where: { $0.kind == .smaller }) {
                    #expect(
                        smaller.model.plain.accuracy >= LocalModelCatalog.minimumSmallerChoiceAccuracy,
                        "\(smaller.model.id) for \(language)"
                    )
                    #expect(
                        Double(smaller.model.sizeBytes)
                            < Double(best.model.sizeBytes) * LocalModelCatalog.smallerChoiceShare
                    )
                }
                if let wider = choices.first(where: { $0.kind == .moreLanguages }) {
                    #expect(!wider.model.englishOnly)
                    #expect(
                        wider.model.languageCodes.isEmpty
                            || (!best.model.languageCodes.isEmpty
                                && wider.model.languageCodes.count > best.model.languageCodes.count)
                    )
                }
            }
        }
    }

    /// Nothing ranked for Maltese fits in 3 GB, but Whisper does. The page
    /// must offer it rather than say no model understands the language.
    @Test func choicesFallBackToWhatFitsWhenNothingRankedDoes() {
        let choices = LocalModelCatalog.modelChoices(deviceMemoryGB: 3, languages: ["mt"])
        #expect(choices.first?.model.id == "openai_whisper-small_216MB")
        #expect(choices.allSatisfy { $0.model.covers("mt") && $0.model.minimumRamGB <= 3 })
    }

    /// Size never outranks accuracy among the smaller choices. Italian's
    /// ranked list has nothing under the cut, so the choice falls to the
    /// size-ordered list, where Whisper Base comes first and Whisper Small is
    /// the better answer.
    @Test func theSmallerChoiceIsTheMostAccurateSaving() {
        let choices = LocalModelCatalog.modelChoices(deviceMemoryGB: 6, languages: ["it"])
        let smaller = choices.first { $0.kind == .smaller }?.model
        #expect(smaller?.id == "tinyasr-en-es-it-pt")
        // No small model of its own: the size-ordered list, best rated first.
        let maltese = LocalModelCatalog.modelChoices(deviceMemoryGB: 6, languages: ["mt"])
        #expect(maltese.first { $0.kind == .smaller }?.model.id == "openai_whisper-small_216MB")
        let english = LocalModelCatalog.modelChoices(deviceMemoryGB: 6, languages: ["en"])
        #expect(english.first { $0.kind == .smaller }?.model.id == "parakeet-tdt-ctc-110m-en")
    }

    /// No transducer reports a language, so a model with only one names it.
    @Test func aModelForOneLanguageNamesIt() {
        #expect(LocalModelCatalog.descriptor(for: "zipformer-vi")?.soleLanguage == "vi")
        #expect(LocalModelCatalog.descriptor(for: "kanaria-ja")?.soleLanguage == "ja")
        #expect(LocalModelCatalog.descriptor(for: "parakeet-tdt-0.6b-ultra")?.soleLanguage == "")
        #expect(LocalModelCatalog.descriptor(for: "openai_whisper-base")?.soleLanguage == "")
    }

    /// Automatic chooses only among languages the user speaks, and an explicit
    /// language is the only candidate. Mirrors `LocalModelLanguageTest.kt`.
    @Test func tinyAsrIsToldWhichLanguagesToListenFor() throws {
        let model = try #require(LocalModelCatalog.descriptor(for: "tinyasr-en-es-it-pt"))
        #expect(
            model.candidateLanguages(
                requested: "auto", spoken: ["pt-BR", "de-DE", "en-US", "pt", "emoji"]
            ) == ["pt", "en"]
        )
        // None of them: every language the picker lists, and no other in the file.
        let all = ["en", "es", "it", "pt"]
        #expect(model.candidateLanguages(requested: "auto", spoken: ["de-DE"]) == all)
        #expect(model.candidateLanguages(requested: "", spoken: []) == all)
        #expect(model.candidateLanguages(requested: "es", spoken: ["en", "pt"]) == ["es"])
        // One the model lacks is Automatic, as everywhere else.
        #expect(model.candidateLanguages(requested: "de", spoken: ["en", "pt"]) == ["en", "pt"])

        let parakeet = try #require(LocalModelCatalog.descriptor(for: "parakeet-tdt-0.6b-ultra"))
        #expect(parakeet.candidateLanguages(requested: "es", spoken: ["en", "es"]).isEmpty)
    }

    /// Its file holds Lao too, which the picker does not offer.
    @Test func aRowForOneLanguageIsAlwaysToldIt() throws {
        let thai = try #require(LocalModelCatalog.descriptor(for: "tinyasr-th"))
        for requested in ["auto", "th", "en"] {
            #expect(thai.candidateLanguages(requested: requested, spoken: ["en-US"]) == ["th"])
        }
    }

    /// Its measured lead is at least 30% fewer errors; see `tinyAsrLeads`.
    @Test func tinyAsrLeadsWhereItMakesFarFewerErrors() {
        let rows = [
            "lt": "tinyasr-lt-lv", "cs": "tinyasr-pl-cs-sk", "fi": "tinyasr-hu-fi-et",
            "hr": "tinyasr-bg-sr-hr-sl", "el": "tinyasr-el", "th": "tinyasr-th",
        ]
        for (language, id) in rows {
            let choices = LocalModelCatalog.modelChoices(deviceMemoryGB: 6, languages: [language])
            #expect(choices.first?.model.id == id)
            let starts = LocalModelCatalog.recommendations(deviceMemoryGB: 6, language: language)
            #expect(starts.first?.model.id == id)
        }
        // Polish is too close to call, so the larger model keeps it.
        let polish = LocalModelCatalog.modelChoices(deviceMemoryGB: 6, languages: ["pl"])
        #expect(polish.first?.model.id == "parakeet-tdt-0.6b-ultra")
        #expect(polish.first { $0.kind == .smaller }?.model.id == "tinyasr-pl-cs-sk")
    }

    /// Changing the language must not reload the model.
    @Test func tinyAsrIsToldTheLanguagePerDecode() {
        #expect(!SherpaFamily.tinyAsr.acceptsLanguage)
        #expect(SherpaFamily.tinyAsr.choosesAmongLanguages)
    }

    /// Too little memory for the multilingual Parakeet.
    @Test func aSmallPhoneStartsItalianAndPortugueseOnTinyAsr() {
        for language in ["it", "pt"] {
            let choices = LocalModelCatalog.modelChoices(deviceMemoryGB: 3, languages: [language])
            #expect(choices.first?.model.id == "tinyasr-en-es-it-pt")
            let small = LocalModelCatalog.recommendations(deviceMemoryGB: 3, language: language)
            #expect(small.first?.model.id == "tinyasr-en-es-it-pt")
            let larger = LocalModelCatalog.recommendations(deviceMemoryGB: 6, language: language)
            #expect(larger.first?.model.id == "parakeet-tdt-0.6b-ultra")
        }
    }

    /// Whisper Base is far weaker than "a few more mistakes" outside English.
    @Test func hindiIsNotOfferedWhisperBaseAsTheSmallerChoice() {
        let choices = LocalModelCatalog.modelChoices(deviceMemoryGB: 6, languages: ["hi"])
        #expect(!choices.contains { $0.model.id == "openai_whisper-base" })
    }

    @Test func polishIsOfferedTheEuropeanModelFirst() {
        let choices = LocalModelCatalog.modelChoices(deviceMemoryGB: 6, languages: ["pl", "hi"])
        #expect(choices.first?.model.id == "parakeet-tdt-0.6b-ultra")
    }

    /// A phone too small for any of them still gets something to download.
    @Test func onboardingFallsBackWhenNothingAccurateFits() {
        let picks = LocalModelCatalog.onboardingRecommendations(deviceMemoryGB: 1, languages: ["en"])
        #expect(!picks.isEmpty)
    }

    /// Rumble-2-Flash, a Qwen3-ASR fine-tune, is offered, but Whisper large-v3
    /// beats Qwen3-ASR on every multilingual set Qwen publishes, so it leads nowhere.
    @Test func rumbleIsOfferedButNeverRankedFirst() {
        let qwen = LocalModelCatalog.descriptor(for: "rumble-2-flash")
        #expect(qwen?.sherpaFamily == .qwen3Asr)
        #expect(qwen?.detectsLanguageAutomatically == true)
        #expect(qwen?.languageCodes.isSubset(of: LocalModelLanguages.picker) == true)
        for language in TranscriptionLanguage.allCases where language != .automatic {
            #expect(LocalModelCatalog.accuracyRanking(for: language.rawValue).first != "rumble-2-flash")
            let choices = LocalModelCatalog.modelChoices(deviceMemoryGB: 8, languages: [language.rawValue])
            #expect(choices.first?.model.id != "rumble-2-flash", "\(language.rawValue)")
        }
    }

    @Test func everyFamilyHasItsMaker() {
        let maker = { (id: String) in LocalModelCatalog.descriptor(for: id)?.maker }
        #expect(maker("parakeet-unified-0.6b-en") == .nvidia)
        #expect(maker("canary-180m-flash") == .nvidia)
        #expect(maker("openai_whisper-base") == .openAI)
        #expect(maker("parakeet-tdt-ctc-110m-en") == .nvidia)
        #expect(maker("zipformer-vi") == .nextGenKaldi)
        #expect(maker("sense-voice") == .alibaba)
        #expect(maker("rumble-2-flash") == .reson8)
        #expect(maker("kanaria-ja") == .parakeetInc)
        #expect(maker("haas-ja-v1.5") == .thirdIntelligence)
        #expect(maker("giga-am-v4-ru") == .sber)
        #expect(maker("tinyasr-en-es-it-pt") == .telegram)
    }

    @Test func accuracyRankingsOnlyReferenceAvailableModels() {
        for language in TranscriptionLanguage.allCases where language != .automatic {
            for id in LocalModelCatalog.accuracyRanking(for: language.rawValue) {
                #expect(LocalModelCatalog.descriptor(for: id) != nil)
            }
        }
    }

    /// Smallest is smallest first, and never a model built for another
    /// language that merely lists this one.
    @Test func theSmallestChoiceIsOrderedBySizeForTheLanguage() {
        let picks = LocalModelCatalog.onboardingRecommendations(
            deviceMemoryGB: 6,
            languages: ["en"],
            priority: .lighter
        )
        #expect(picks.count == 3)
        #expect(picks.map(\.model.sizeBytes) == picks.map(\.model.sizeBytes).sorted())
        #expect(picks.allSatisfy { $0.model.covers("en") })
    }

    @Test func theManyLanguagesChoiceNeverOffersAnEnglishOnlyModel() {
        let picks = LocalModelCatalog.onboardingRecommendations(
            deviceMemoryGB: 6,
            languages: ["en", "de"],
            priority: .multilingual
        )
        #expect(!picks.isEmpty)
        #expect(picks.allSatisfy { !$0.model.englishOnly })
        #expect(picks[0].model.covers("en") && picks[0].model.covers("de"))
    }

    @Test func spokenLanguagesUsesDeviceWhenItIsNotEnglish() {
        let spoken = LocalModelCatalog.spokenLanguages(
            device: "ru",
            keyboards: ["ru-RU", "en-US"]
        )
        #expect(spoken.first == "ru")
        #expect(spoken.contains("en"))
    }

    @Test func everyPickFitsTheDeviceAndCoversItsLanguage() {
        for language in ["en", "de", "hi", "zh", "yue", "ja", "ru", "it"] {
            for memory in [2, 3, 4, 8] {
                let picks = LocalModelCatalog.recommendations(
                    deviceMemoryGB: memory, language: language
                )
                #expect(!picks.isEmpty, "no picks for \(language) on \(memory) GB")
                #expect(Set(picks.map(\.model.id)).count == picks.count)
                for pick in picks {
                    #expect(
                        memory >= pick.model.minimumRamGB,
                        "\(pick.model.id) does not fit \(memory) GB"
                    )
                }
                // The lead pick covers the phone's language whenever anything
                // that fits does. A 2 GB iPhone has no Italian model at all,
                // and offering the English one is better than offering nothing.
                let anyCovers = LocalModelCatalog.all.contains {
                    memory >= $0.minimumRamGB && $0.covers(language)
                }
                #expect(
                    picks[0].model.covers(language) || !anyCovers,
                    "\(picks[0].model.id) leads for \(language) on \(memory) GB"
                )
            }
        }
    }

    @Test func longAudioStreamingUsesBoundedWindows() {
        let samples = [Float](
            repeating: 0.05,
            count: SherpaLongAudio.sampleRate * 30
        )
        let split = SherpaLongAudio.nextStreamingSplit(samples)

        #expect(split?.endExclusive == SherpaLongAudio.sampleRate * 10)
        #expect(split?.nextStart == SherpaLongAudio.sampleRate * 9 + SherpaLongAudio.sampleRate / 2)
        #expect(!SherpaLongAudio.isEffectivelySilent(samples))
        #expect(SherpaLongAudio.isEffectivelySilent([Float](repeating: 0, count: 16_000)))
    }

    @Test func transcriptMergerSeparatesNonOverlappingChunks() {
        #expect(
            SherpaTranscriptMerger.append(
                existing: "first chunk",
                next: "second chunk",
                deduplicateOverlap: false
            ) == "first chunk second chunk"
        )
        #expect(
            SherpaTranscriptMerger.append(
                existing: "hello there",
                next: "there friend"
            ) == "hello there friend"
        )
    }
}
