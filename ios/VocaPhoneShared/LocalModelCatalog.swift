import Foundation

enum LocalModelEngine: String, Codable, Sendable {
    case whisperKit
    case sherpaOnnx
}

enum SherpaFamily: String, Codable, Sendable {
    case nemoTransducer
    case senseVoice
    case moonshine
    case dolphinCtc
    case canary
    case nemoCtc
    case paraformer
    /// Moonshine v2: two `.ort` graphs instead of v1's four `.onnx` files.
    /// A separate case rather than a flag, because the file names and the
    /// sherpa-onnx config fields both differ and every switch has to answer.
    case moonshineV2
    case omnilingualCtc
    /// An icefall Zipformer transducer. Three graphs like NeMo's transducer,
    /// but under sherpa-onnx's plain "transducer" type, and its tokens have to
    /// be joined by the bridge: see `SherpaOnnxBridge.c`.
    case zipformerTransducer
    /// Qwen3-ASR: an audio encoder feeding a Qwen3 LLM decoder, which reads a
    /// Hugging Face tokenizer directory instead of a `tokens.txt`. Its
    /// sherpa-onnx config has no language field, so it always detects.
    case qwen3Asr
    /// Telegram's TinyASR, on its own engine (`TinyAsrEngine`) instead of
    /// sherpa-onnx: sherpa's exports hold one language each, and its 2.0.4
    /// decodes four of them. Everything around the decode (windows, pauses,
    /// overlaps, recovery) is shared with the sherpa families, which is why it
    /// is one of them.
    case tinyAsr

    /// Whether this family is told, per decode, which languages the speaker may
    /// be using; see `LocalModelDescriptor.candidateLanguages`. Unlike
    /// `acceptsLanguage`, nothing is rebuilt when the choice changes.
    var choosesAmongLanguages: Bool { self == .tinyAsr }

    /// Whether this family can safely use `modified_beam_search`.
    ///
    /// This is not a preference, and it is false for two separate reasons that
    /// both have to stay written down.
    ///
    /// sherpa-onnx validates the decoding method when the recognizer is built,
    /// and every family except the transducer answers an unsupported one with
    /// `exit(-1)` — not an exception, not an error return, but the process
    /// gone. So the method can never be taken from the user's setting alone.
    ///
    /// NeMo TDT does accept the value, but its implementation before
    /// sherpa-onnx 2.0.2 could intermittently emit empty or hallucinated text
    /// (upstream #3267, fixed by #4084). The pinned 2.0.3 carries the fix,
    /// but beam search as an accuracy setting has not been measured or
    /// exercised on a phone, so the transducer stays false too. Both halves
    /// are load-bearing: restoring the transducer here is only ever safe for
    /// the transducer.
    var supportsBeamSearch: Bool { false }

    /// Tiny feature noise used only where zero dither can collapse valid speech.
    ///
    /// Kaldi's `dither=1` on int16 audio is approximately `1 / 32768` in the
    /// float scale VocaPhone captures at. It is the upstream workaround for
    /// Parakeet returning no tokens on valid audio with an all-zero dither
    /// setting (sherpa-onnx #2258), and matches the Android client exactly.
    ///
    /// Android passes this into `FeatureConfig.dither`. The pinned iOS runtime
    /// (sherpa-onnx 2.0.3) has no `dither` field on `SherpaOnnxFeatureConfig`
    /// at all, so `SherpaFeatureDither` reproduces its effect on the waveform
    /// instead. Move this to `config.feat_config.dither` if a later runtime
    /// grows that field.
    var featureDither: Float { self == .nemoTransducer ? 0.00003 : 0 }

    /// Whether the recognizer config for this family has a language field at all.
    ///
    /// The transducer and CTC families do not: sherpa-onnx exposes no language
    /// on the transducer, Dolphin or NeMo CTC configs, so those models decide
    /// the language from the audio whatever the user picked. The picker still
    /// offers the languages they cover, because the choice governs how the
    /// transcript is punctuated, but nothing here can pin the decoder and this
    /// flag is what keeps a relabelling from rebuilding a 670 MB recognizer.
    var acceptsLanguage: Bool { self == .senseVoice || self == .canary }

    static let greedySearch = "greedy_search"

    /// Whether this family was trained on upper-cased transcripts.
    ///
    /// The icefall recipes normalise their training text to capitals, so the
    /// Vietnamese Zipformer answers "ÂM LƯỢNG TIVI GIẢM". The styler cannot
    /// undo that on its own: it keeps two-to-four letter capitals as acronyms,
    /// and most Vietnamese syllables are exactly that long.
    var transcribesInCapitals: Bool { self == .zipformerTransducer }

    /// `text` in lower case when it has no lower-case letter at all, which is
    /// what a capitals-trained model looks like; anything mixed is left alone.
    /// Scripts without case — the Korean Zipformer's — pass through unchanged.
    static func lowercasingCapitals(_ text: String) -> String {
        let letters = text.unicodeScalars.filter(CharacterSet.letters.contains)
        let hasUpper = letters.contains(where: CharacterSet.uppercaseLetters.contains)
        let hasLower = letters.contains(where: CharacterSet.lowercaseLetters.contains)
        return hasUpper && !hasLower ? text.lowercased() : text
    }

    /// Whether the accuracy setting changes the recognizer this family builds.
    ///
    /// It changes exactly two config fields, and greedy search reads neither:
    /// `decoding_method` is pinned, and `max_active_paths` is the beam width a
    /// beam search would have used. So while `supportsBeamSearch` is false the
    /// three accuracy settings produce a byte-identical recognizer — and
    /// treating quality as part of this family's cached identity rebuilds a
    /// several-hundred-megabyte ONNX graph to arrive at the one already loaded.
    var nativeConfigVariesWithQuality: Bool { supportsBeamSearch }

    /// The quality this family's recognizer is actually built at, so a cache key
    /// cannot record a distinction the native config does not have.
    func effectiveQuality(_ quality: TranscriptionQuality) -> TranscriptionQuality {
        nativeConfigVariesWithQuality ? quality : .default
    }

    /// The only safe way to turn a quality setting into a decoding method.
    func decodingMethod(for quality: TranscriptionQuality) -> String {
        supportsBeamSearch ? quality.sherpaDecodingMethod : Self.greedySearch
    }
}

extension LocalModelDescriptor {
    /// The quality this model's recognizer is built at. Whoever builds one and
    /// whoever asks whether the loaded one still fits must both use this: the
    /// raw setting differs from it on every family that ignores quality.
    func recognizerQuality(_ quality: TranscriptionQuality) -> TranscriptionQuality {
        sherpaFamily?.effectiveQuality(quality) ?? quality
    }

    /// The languages a dictation in `requested` may be in, for a model that is
    /// told them (`SherpaFamily.choosesAmongLanguages`); empty for every other.
    ///
    /// An explicit choice is the only one. Automatic is whatever of `spoken`
    /// (the phone's languages and keyboards, and the user's favourites, in that
    /// order) the model has: a language is never a candidate only because the
    /// model knows it, which would let a Spanish word turn an English sentence
    /// Portuguese. When it has none of them, every language the picker lists for
    /// it: its file may hold more. Mirrors `candidateLanguages` in `TinyAsrEngine.kt`.
    func candidateLanguages(requested: String, spoken: [String]) -> [String] {
        guard sherpaFamily?.choosesAmongLanguages == true else { return [] }
        if let chosen = LocalModelCatalog.normalizedLanguageCode(requested), covers(chosen) {
            return [chosen]
        }
        let heard: [String] = spoken.compactMap(LocalModelCatalog.normalizedLanguageCode)
            .filter(covers)
            .reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
        return heard.isEmpty ? languageCodes.sorted() : heard
    }

    /// What Automatic listens for, as the language picker names it:
    /// `candidateLanguages`. Empty for a model that is not told its languages, and
    /// for one with nothing to choose between.
    func automaticLanguages(spoken: [String]) -> [String] {
        guard sherpaFamily?.choosesAmongLanguages == true, languageCodes.count > 1 else { return [] }
        return candidateLanguages(
            requested: TranscriptionLanguage.automatic.rawValue, spoken: spoken
        )
        .compactMap { TranscriptionLanguage(rawValue: $0)?.displayName }
    }
}

struct LocalModelDescriptor: Identifiable, Codable, Sendable, Equatable {
    let id: String
    let displayName: String
    let engine: LocalModelEngine
    /// WhisperKit resolves the tokenizer from the variant it detects in the
    /// loaded model. Sherpa models carry their own `tokens.txt` file instead.
    let tokenizerRepository: String?
    let repository: String?
    let revision: String?
    let sherpaFamily: SherpaFamily?
    let sizeBytes: Int64
    let minimumRamGB: Int
    let languages: String
    let englishOnly: Bool
    let languageCodesOverride: Set<String>
    /// True when the decoder picks the language from the audio and no request
    /// can pin it. The languages in `languageCodes` are still offered, because
    /// the choice decides how the transcript is punctuated, but the picker says
    /// plainly that it does not steer the decoder.
    let detectsLanguageAutomatically: Bool

    /// Whether a custom word list can reach this model while it decodes.
    ///
    /// Whisper's decoder reads previous text tokens, which is the slot a
    /// vocabulary prompt goes into, Qwen3-ASR is a language model whose chat
    /// prompt takes hotwords, and Parakeet Unified's transducer boosts them
    /// in its beam search (see `RecognitionHints`). The other
    /// sherpa families have no equivalent: the CTC and non-autoregressive ones
    /// condition on audio alone, and the other transducers are left out for
    /// the reasons under `hotwordVocabularyFile`.
    var supportsCustomVocabulary: Bool {
        engine == .whisperKit || sherpaFamily == .qwen3Asr || hotwordVocabularyFile != nil
    }

    /// The app-bundled BPE vocabulary that lets this model's transducer take
    /// the user's words as hotwords, or nil for a model that does not.
    ///
    /// sherpa-onnx biases a NeMo transducer only in `modified_beam_search`,
    /// and only with a vocabulary to split each hotword into the model's word
    /// pieces. The pinned exports carry the token table but not the
    /// vocabulary, so the app ships one per model, derived from NVIDIA's
    /// checkpoint by `tools/model-pins/bpe_vocab.py` and checked against the
    /// pinned `tokens.txt` by `check_catalogs.py`.
    ///
    /// Parakeet Unified, an RNN-T. Parakeet v2, a TDT model, had one too from
    /// sherpa-onnx 2.0.2 (which fixed TDT beam search, #3267 / #4084) until it
    /// retired onto Unified (docs/local-model-review.md). Parakeet v3 dropped
    /// clauses from long dictations when its beam search boosted a long list,
    /// so Ultra, its successor on the same tokenizer, stays greedy until it is
    /// measured. No other transducer has been measured with hotwords. Opting one in is a vocabulary file and an
    /// entry here. The file is named `<model id>.bpe.vocab`, the same on both
    /// platforms.
    var hotwordVocabularyFile: String? {
        Self.modelsWithHotwordVocabulary.contains(id) ? "\(id).bpe.vocab" : nil
    }

    static let modelsWithHotwordVocabulary: Set<String> = [
        "parakeet-unified-0.6b-en",
    ]

    init(
        id: String,
        displayName: String,
        engine: LocalModelEngine,
        tokenizerRepository: String,
        sizeBytes: Int64,
        minimumRamGB: Int,
        languages: String,
        englishOnly: Bool
    ) {
        self.init(
            id: id,
            displayName: displayName,
            engine: engine,
            tokenizerRepository: Optional(tokenizerRepository),
            repository: nil,
            revision: nil,
            sherpaFamily: nil,
            sizeBytes: sizeBytes,
            minimumRamGB: minimumRamGB,
            languages: languages,
            englishOnly: englishOnly,
            languageCodesOverride: [],
            detectsLanguageAutomatically: false
        )
    }

    init(
        id: String,
        displayName: String,
        engine: LocalModelEngine,
        repository: String,
        revision: String,
        sherpaFamily: SherpaFamily,
        sizeBytes: Int64,
        minimumRamGB: Int,
        languages: String,
        englishOnly: Bool,
        languageCodesOverride: Set<String> = [],
        detectsLanguageAutomatically: Bool = false
    ) {
        self.init(
            id: id,
            displayName: displayName,
            engine: engine,
            tokenizerRepository: nil,
            repository: repository,
            revision: revision,
            sherpaFamily: sherpaFamily,
            sizeBytes: sizeBytes,
            minimumRamGB: minimumRamGB,
            languages: languages,
            englishOnly: englishOnly,
            languageCodesOverride: languageCodesOverride,
            detectsLanguageAutomatically: detectsLanguageAutomatically
        )
    }

    private init(
        id: String,
        displayName: String,
        engine: LocalModelEngine,
        tokenizerRepository: String?,
        repository: String?,
        revision: String?,
        sherpaFamily: SherpaFamily?,
        sizeBytes: Int64,
        minimumRamGB: Int,
        languages: String,
        englishOnly: Bool,
        languageCodesOverride: Set<String>,
        detectsLanguageAutomatically: Bool
    ) {
        self.id = id
        self.displayName = displayName
        self.engine = engine
        self.tokenizerRepository = tokenizerRepository
        self.repository = repository
        self.revision = revision
        self.sherpaFamily = sherpaFamily
        self.sizeBytes = sizeBytes
        self.minimumRamGB = minimumRamGB
        self.languages = languages
        self.englishOnly = englishOnly
        self.languageCodesOverride = languageCodesOverride
        self.detectsLanguageAutomatically = detectsLanguageAutomatically
    }

    private enum CodingKeys: String, CodingKey {
        case id, displayName, engine, tokenizerRepository, repository, revision
        case sherpaFamily, sizeBytes, minimumRamGB, languages, englishOnly
        case languageCodesOverride, detectsLanguageAutomatically
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try values.decode(String.self, forKey: .id),
            displayName: try values.decode(String.self, forKey: .displayName),
            engine: try values.decode(LocalModelEngine.self, forKey: .engine),
            tokenizerRepository: try values.decodeIfPresent(String.self, forKey: .tokenizerRepository),
            repository: try values.decodeIfPresent(String.self, forKey: .repository),
            revision: try values.decodeIfPresent(String.self, forKey: .revision),
            sherpaFamily: try values.decodeIfPresent(SherpaFamily.self, forKey: .sherpaFamily),
            sizeBytes: try values.decode(Int64.self, forKey: .sizeBytes),
            minimumRamGB: try values.decode(Int.self, forKey: .minimumRamGB),
            languages: try values.decode(String.self, forKey: .languages),
            englishOnly: try values.decode(Bool.self, forKey: .englishOnly),
            languageCodesOverride: try values.decodeIfPresent(Set<String>.self, forKey: .languageCodesOverride) ?? [],
            detectsLanguageAutomatically: try values.decodeIfPresent(Bool.self, forKey: .detectsLanguageAutomatically) ?? false
        )
    }

    /// Which language codes this model covers. Empty means no restriction: the
    /// multilingual WhisperKit builds cover every language the picker offers.
    /// A model that detects the language itself still declares its coverage
    /// here, because detecting is not the same as covering everything.
    var languageCodes: Set<String> {
        if !languageCodesOverride.isEmpty { return languageCodesOverride }
        return englishOnly ? ["en"] : []
    }

    /// The language of a model that has only one, or empty.
    var soleLanguage: String { languageCodes.count == 1 ? languageCodes.first ?? "" : "" }

    /// What the language picker may offer for this model.
    ///
    /// Almost always `languageCodes`, and empty still means "no restriction".
    /// The exception is the pre-large-v3 Whisper builds: they cover every
    /// language the picker knows except Cantonese, which is a claim that can
    /// only be made by listing the rest. See `LocalModelLanguages.largeV3Only`.
    var selectableLanguageCodes: Set<String> {
        if !languageCodes.isEmpty { return languageCodes }
        guard engine == .whisperKit else { return [] }
        if id.contains("large-v3") { return [] }
        return LocalModelLanguages.picker.subtracting(LocalModelLanguages.largeV3Only)
    }

    /// Which languages this model can translate speech *into*.
    ///
    /// Derived rather than declared, because only two things in the catalog can
    /// translate at all and both derive it from something already written down.
    /// Canary is a speech-translation model across the languages it lists; a
    /// multilingual Whisper build has the translate task, whose only trained
    /// target is English. Everything else transcribes the language it heard, so
    /// an empty set here is the ordinary answer. Mirrors
    /// `LocalModelCatalog.kt`; see `ModelTranslationSupport`.
    /// The `distil` special case is gone with the models it was written for.
    /// Distil-Whisper is an English-only distillation that this catalog listed
    /// as "100 languages", so its rows needed excluding by id from a rule that
    /// reads `englishOnly`; nothing in the catalog is mislabelled that way any
    /// more, and a check with no subject reads as a rule that still applies.
    var translationTargets: Set<String> {
        if sherpaFamily == .canary { return languageCodes }
        if englishOnly { return [] }
        return engine == .whisperKit ? ["en"] : []
    }

    /// The stored translation target, if this model can honour it.
    ///
    /// Read here rather than threaded through every call for the same reason
    /// accuracy is: a setting that takes effect on the next dictation cannot be
    /// carried by a session that started before it changed. Resolving against
    /// `translationTargets` is what stops a stale pick — chosen under Canary,
    /// still stored after a switch to Parakeet — reaching an engine that would
    /// misread it or forcing a rebuild of one that would ignore it.
    var resolvedTranslationTarget: String {
        let target = ModelTranslationSupport.target(
            KeyboardPreferences.translateTo,
            targets: translationTargets
        )
        if translationNeedsExplicitSource,
           KeyboardPreferences.effectiveTranscriptionLanguage == .automatic
        {
            return ""
        }
        return target
    }

    /// Whether translating needs the spoken language named explicitly.
    ///
    /// Canary has no detection mode: its config carries a source language and
    /// takes whatever it is given, so "auto" has to be resolved to a real code
    /// before the recognizer is built and English is the only defensible guess.
    /// That is harmless while source and target match — the model was going to
    /// assume something either way — but once the two differ it decides what the
    /// audio is being translated *from*, and a German speaker left on Automatic
    /// gets German translated as though it were English. Whisper is the
    /// opposite: it detects the language and then translates.
    var translationNeedsExplicitSource: Bool { sherpaFamily == .canary }

    var sizeLabel: String {
        let megabytes = Double(sizeBytes) / 1_000_000
        if megabytes >= 1_000 {
            return String(format: "%.1f GB", megabytes / 1_000)
        }
        return "\(Int(megabytes.rounded())) MB"
    }
}

/// What the multilingual models actually transcribe, mirroring
/// `LocalModelCatalog.kt`.
///
/// Declared even for the models that detect the language themselves: deciding
/// for itself does not make a model multilingual beyond what it was trained on,
/// and the picker has to be able to say which languages those are.
enum LocalModelLanguages {

    /// NVIDIA Parakeet TDT 0.6B v3: 25 European languages.
    static let parakeetV3: Set<String> = [
        "bg", "hr", "cs", "da", "nl", "en", "et", "fi", "fr", "de", "el", "hu", "it",
        "lv", "lt", "mt", "pl", "pt", "ro", "sk", "sl", "es", "sv", "ru", "uk"
    ]

    static let senseVoice: Set<String> = ["zh", "en", "ja", "ko", "yue"]

    /// Rumble-2-Flash's 45 languages, less the seven the picker does not offer.
    /// Filipino is the picker's `tl` and Norwegian Bokmål its `no`. Every one of
    /// Qwen3-ASR's languages, which it replaced, is here.
    static let rumble: Set<String> = [
        "zh", "en", "yue", "ar", "de", "fr", "es", "pt", "id", "it", "ko", "ru", "th",
        "vi", "ja", "tr", "hi", "ms", "nl", "sv", "da", "fi", "pl", "cs", "tl", "fa",
        "el", "hu", "ro", "bn", "ca", "hr", "lt", "lv", "mt", "no", "sr", "uk"
    ]

    /// Cantonese is the one language OpenAI added after Whisper v2.
    ///
    /// Every multilingual build before large-v3 stops at 99 language tokens, and
    /// the hundredth id lands on the token those models use for something else:
    /// the decode does not fail, it just comes back wrong.
    static let largeV3Only: Set<String> = ["yue"]

    /// Every code the picker can show, which is the ceiling on any coverage claim.
    static let picker: Set<String> = Set(
        TranscriptionLanguage.allCases.filter { $0 != .automatic }.map(\.rawValue)
    )
}

/// Every local model that fits on an iPhone, pinned file-by-file in the matching
/// integrity manifest. WhisperKit models are followed by Sherpa ONNX models so
/// the picker can compare the two engines in one place.
///
/// The `NNN MB build` variants are argmax's compressed weights: the only thing
/// separating two of them is the compression, so the upstream token stays in the
/// name. Ordered smallest first, which is also roughly worst-to-best.
enum LocalModelCatalog {
    static let all: [LocalModelDescriptor] = [
        .init(
            id: "openai_whisper-base",
            displayName: "Whisper Base",
            engine: .whisperKit,
            tokenizerRepository: "openai/whisper-base",
            sizeBytes: 146719453,
            minimumRamGB: 3,
            languages: "100 languages",
            englishOnly: false
        ),
        .init(
            id: "openai_whisper-small_216MB",
            displayName: "Whisper Small · 216 MB build",
            engine: .whisperKit,
            tokenizerRepository: "openai/whisper-small",
            sizeBytes: 217350763,
            minimumRamGB: 3,
            languages: "100 languages",
            englishOnly: false
        ),
        .init(
            id: "openai_whisper-large-v3-v20240930_626MB",
            displayName: "Whisper Large v3 Turbo · 626 MB build",
            engine: .whisperKit,
            tokenizerRepository: "openai/whisper-large-v3",
            sizeBytes: 626718238,
            minimumRamGB: 4,
            languages: "100 languages",
            englishOnly: false
        ),
        // TheStage AI's TheWhisper: Whisper Large v3 Turbo fine-tuned
        // (CC-BY-4.0), with the same architecture and tokenizer, so the same
        // tokenizer pins and about the same memory as the build above. Its card
        // reports Open ASR English 5.65 against 8.75 for stock Turbo, and FLEURS
        // Hindi 8.69 against 40.79. The Core ML build is a community conversion
        // with Argmax's whisperkittools (6-bit encoder, 8-bit decoder),
        // `enconvo/thewhisper-large-v3-turbo-coreml`, pinned by revision. A row
        // beside stock Turbo, not a replacement, until it is measured here.
        .init(
            id: "thestage_thewhisper-large-v3-turbo",
            displayName: "TheWhisper Large v3 Turbo",
            engine: .whisperKit,
            tokenizerRepository: "openai/whisper-large-v3",
            sizeBytes: 660892914,
            minimumRamGB: 4,
            languages: "100 languages",
            englishOnly: false
        ),
        .init(
            id: "omnilingual-300m-ctc",
            displayName: "Omnilingual ASR 300M",
            engine: .sherpaOnnx,
            repository: "csukuangfj2/sherpa-onnx-omnilingual-asr-1600-languages-300M-ctc-int8-2025-11-12",
            revision: "6fc542a3b0661c8278cca1230c34deb989f31202",
            sherpaFamily: .omnilingualCtc,
            sizeBytes: 365_438_543,
            minimumRamGB: 6,
            languages: "Multilingual · auto-detect",
            englishOnly: false,
            languageCodesOverride: [
                "en", "de", "es", "fr", "hi", "bn", "ta", "te", "gu", "pa", "mr", "as",
                "ne", "ur", "th", "vi", "id", "ms", "ar", "sw",
            ],
            detectsLanguageAutomatically: true
        ),
        .init(
            id: "parakeet-tdt-ctc-110m-en",
            displayName: "Parakeet TDT-CTC 110M English",
            engine: .sherpaOnnx,
            // The small English model, in place of both Moonshine v2 builds.
            // Upstream publishes this one only as a 458 MB FP32 graph, so the
            // int8 build is VocaHQ's own: dynamic weight quantization of the
            // pinned sherpa-onnx export, reproducible from `quantize.py` in the
            // repository. LibriSpeech, sherpa-onnx 1.13.8, greedy CTC:
            //   test-clean  3.00 WER (FP32 2.93)   test-other  6.20
            // against Moonshine v2 Base's 3.68 / 9.16 on the clips it could
            // decode at all -- Moonshine v2 returns nothing for any window of
            // 9.4 s or more, which every dictation past that length paid for
            // with a failed decode and a blind half-split. Cased and
            // punctuated by the model itself.
            repository: "VocaHQ/sherpa-onnx-nemo-parakeet-tdt-ctc-110m-en-int8",
            revision: "548291ccad79f80d9fb75b2de04cc8f6e4f45342",
            sherpaFamily: .nemoCtc,
            sizeBytes: 131_662_124,
            minimumRamGB: 2,
            languages: "English",
            englishOnly: true
        ),
        .init(
            id: "parakeet-unified-0.6b-en",
            displayName: "Parakeet Unified 0.6B English",
            engine: .sherpaOnnx,
            // NVIDIA's newest English Parakeet, and the English pick in place of
            // v2: a FastConformer RNN-T (not TDT) with the same int8 encoder size
            // and working memory, and fewer errors on every set measured.
            // tools/asr-bench through the iOS decode path, sherpa-onnx 1.13.8,
            // greedy, WER on the model's own text:
            //   LibriSpeech clean 1.46 (v2 1.74)   other 3.54 (v2 4.11)
            //   45-90 s long-form 1.98 (v2 2.12)
            // The export carries only the offline half of the model. It writes its
            // own punctuation and capitals and, in conversational speech, numbers
            // as digits -- "35.3%", "$1,200", "6 p.m." -- which finishing leaves
            // alone. NVIDIA Open Model License, where v2 and Ultra are CC-BY-4.0. See
            // docs/local-model-review.md.
            repository: "csukuangfj2/sherpa-onnx-nemo-parakeet-unified-en-0.6b-int8-non-streaming",
            revision: "8c3a10fb13408c7a7054f6898958bf1c64a8d6c7",
            sherpaFamily: .nemoTransducer,
            sizeBytes: 663_043_117,
            minimumRamGB: 4,
            languages: "English",
            englishOnly: true
        ),
        .init(
            id: "parakeet-tdt-0.6b-ultra",
            displayName: "Parakeet Ultra 0.6B",
            engine: .sherpaOnnx,
            // Moondream's Parakeet Ultra: NVIDIA's Parakeet TDT 0.6B v3 post-trained,
            // with the same architecture, tokenizer (tokens.txt is byte for byte
            // v3's), 25 languages, size and CC-BY-4.0 license. It replaces v3
            // under a new id so a downloaded v3 is swept as retired rather than
            // failing its SHA-256 check. Moondream reports fewer errors on all 25
            // FLEURS languages (average 11.62 to 9.55). Through sherpa-onnx 2.0.3
            // on the Mac, 14 s windows, greedy, WER (v3 in brackets):
            //   LibriSpeech clean 2.12 (3.22)   other 4.85 (5.77)
            //   45-90 s long-form 10.31 (21.13)
            // See docs/local-model-review.md for FLEURS German, Spanish, French
            // and Russian. Greedy only, as v3 was: its beam search with hotwords
            // has not been measured.
            repository: "csukuangfj/sherpa-onnx-nemo-parakeet-tdt-0.6b-ultra-int8",
            revision: "402e1190ce85b9793118ee223db21fb0d12f52db",
            sherpaFamily: .nemoTransducer,
            sizeBytes: 670_576_835,
            minimumRamGB: 4,
            languages: "25 languages · auto-detect",
            englishOnly: false,
            languageCodesOverride: LocalModelLanguages.parakeetV3,
            detectsLanguageAutomatically: true
        ),
        .init(
            id: "sense-voice",
            displayName: "SenseVoice Small",
            engine: .sherpaOnnx,
            // Pinned to the 2024-07-17 export. The newer 2025-09-09 build
            // decodes badly against both runtimes this repository ships, and it
            // was the one in the catalog. Measured on macOS arm64 with the same
            // sherpa-onnx versions -- v1.12.34 (iOS) and v1.13.6 (Android) --
            // against the model's own `test_wavs`:
            //
            //   ja  2025-09-09  "家中学便当制持合五十円学校贩売交"
            //       2024-07-17  "うちの中学は弁当制で持っていけない場合は..."
            //   ko  2025-09-09  "如万性 하면서面 훨씬过呀"
            //       2024-07-17  "조금만 생각을 하면서 살면 훨씬 편할 거야"
            //   en  2025-09-09  "THE TRIVAL CHIEFTHIN CALLED FOR THE BOY..."
            //       2024-07-17  "the tribal chieftain called for the boy..."
            //   zh  2025-09-09  "开放时间早上九点至下午五点"
            //       2024-07-17  "开饭时间早上九点至下午五点"
            //
            // Japanese and Korean come back as Chinese characters, English
            // loses its casing and its words, and Chinese picks the wrong one.
            // Cantonese is identical on both, so nothing is lost by the older
            // export. Both runtimes fail the same way, so this is the export
            // and not a version range: re-measure before moving the pin.
            repository: "csukuangfj/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-2024-07-17",
            revision: "2365baeacb507f821a0c8120fcee3d484dba7a07",
            sherpaFamily: .senseVoice,
            sizeBytes: 239_549_735,
            minimumRamGB: 2,
            languages: "Mandarin · Cantonese · English · Japanese · Korean",
            englishOnly: false,
            // sherpa-onnx exposes a language on the SenseVoice config, so a pick
            // here pins the decoder rather than only the punctuation.
            languageCodesOverride: LocalModelLanguages.senseVoice
        ),
        .init(
            id: "canary-180m-flash",
            displayName: "Canary 180M Flash",
            engine: .sherpaOnnx,
            repository: "csukuangfj/sherpa-onnx-nemo-canary-180m-flash-en-es-de-fr-int8",
            revision: "9077164e0d3dd1d5353743e89ceaa1d3a770838c",
            sherpaFamily: .canary,
            sizeBytes: 207_170_046,
            minimumRamGB: 2,
            languages: "English · German · Spanish · French",
            englishOnly: false,
            languageCodesOverride: ["en", "de", "es", "fr"]
        ),
        .init(
            id: "giga-am-v4-ru",
            displayName: "GigaAM v4 Russian",
            engine: .sherpaOnnx,
            // GigaAM v4, in place of v3 under a new id so an already-downloaded
            // v3 directory is swept as retired rather than failing its SHA-256
            // check. Same file layout and memory, MIT. Sber's own average over
            // nine Russian sets drops from 9.51 to 5.99 WER; FLEURS Russian
            // through sherpa-onnx 2.0.3 on the Mac, 200 clips, greedy:
            //   v4 4.71 WER / 1.78 CER   v3 5.26 / 1.51
            // v4 was also trained on English, so English words and phrases
            // inside Russian dictation come out in Latin script; the picker
            // still lists it as Russian only, because nothing here has
            // measured it as an English model.
            //
            // The RNN-T export, not the CTC one. GigaAM publishes both and its
            // own evaluation puts the transducer ahead on every set it reports
            // -- 8.4 average WER against the CTC's 9.2, and Whisper's 25.1 --
            // for 7 MB more download and no measurable latency cost (362 ms
            // against 367 ms on an 11 s clip, arm64, two threads). The
            // difference shows up as punctuation on the sample: the CTC drops
            // the comma in "может быть, украдкой" and invents one after
            // "Ничьих".
            //
            // `punct` rather than the plain export for the same reason it was
            // chosen for the CTC: a bare Russian model emits an unpunctuated
            // stream, which is the one thing dictation cannot paper over.
            //
            // The decoder and joiner are full precision while the encoder is
            // int8 -- that is how upstream ships it, and `quantizedOrPlain` in
            // the recognizers resolves each graph independently because of it.
            repository: "csukuangfj/sherpa-onnx-nemo-transducer-punct-giga-am-v4-ru-en-2026-11-28",
            revision: "963201ca6ea635f0c37efa8b1d1ab62f9b47cdb1",
            sherpaFamily: .nemoTransducer,
            sizeBytes: 247_400_177,
            minimumRamGB: 2,
            languages: "Russian",
            englishOnly: false,
            languageCodesOverride: ["ru"]
        ),
        .init(
            id: "kanaria-ja",
            displayName: "Kanaria Japanese",
            engine: .sherpaOnnx,
            // Parakeet Inc's Kanaria v1.0 (Apache-2.0): a 262M RNN-T fine-tuned
            // from ReazonSpeech k2 v2, in place of the Parakeet TDT-CTC Japanese
            // model, which retired onto it. Its card scores the five
            // asr-ja-bench sets at 6.19 strict CER against Parakeet's 7.23, at a
            // CPU RTF of 0.016 against 0.028 through sherpa-onnx, in under half
            // the download. The decoder carries sherpa-onnx's `context_size` and
            // `vocab_size` metadata, so it loads as a Zipformer-style
            // transducer. Not measured here yet; see docs/local-model-review.md.
            repository: "Parakeet-Inc/kanaria",
            revision: "3aa46a13011f357e7acb029e1ab0b4fa0986036a",
            sherpaFamily: .zipformerTransducer,
            sizeBytes: 287_007_395,
            minimumRamGB: 3,
            languages: "Japanese",
            englishOnly: false,
            languageCodesOverride: ["ja"]
        ),
        .init(
            id: "haas-ja-v1.5",
            displayName: "Haas Japanese v1.5",
            engine: .sherpaOnnx,
            // Third Intelligence's Haas-ja v1.5 (Apache-2.0), a NeMo TDT model:
            // the most accurate Japanese here by its card -- asr-ja-bench strict
            // CER 5.11, against 6.19 for Kanaria and 7.23 for the retired
            // Parakeet -- with much better punctuation. The int8 export is a
            // community one (int8 encoder, full-precision decoder and joiner),
            // pinned by revision like every other row. Not measured here yet.
            repository: "sakurasui/Haas-ja-v1.5-sherpa-onnx-int8",
            revision: "a37a9abef13de1d96eaf3723f791f4c03701cb9c",
            sherpaFamily: .nemoTransducer,
            sizeBytes: 907_729_583,
            minimumRamGB: 4,
            languages: "Japanese",
            englishOnly: false,
            languageCodesOverride: ["ja"]
        ),
        .init(
            id: "indic-conformer-hi",
            displayName: "IndicConformer Hindi",
            engine: .sherpaOnnx,
            // AI4Bharat's IndicConformer 600M (MIT), the CTC branch with the Hindi
            // vocabulary baked into its head, so sherpa-onnx loads it as a plain
            // NeMo CTC model. The first Hindi specialist here: FLEURS Hindi
            // through sherpa-onnx 2.0.3 on the Mac, 200 clips, greedy, 15.46 WER
            // / 6.29 CER, where Whisper Small in the app scored 67.3 / 36.5
            // (iOS) and 85.1 / 66.5 (Android) on 50 of the same clips. AI4Bharat
            // may have trained on FLEURS, so the number may flatter it; the gap
            // to Whisper is too wide for that to change the pick. It writes no
            // punctuation, like Omnilingual: the styler restores what it can.
            // The int8 export is a community one, pinned by revision like every
            // other row; mirror it under VocaHQ if it ever has to move.
            repository: "Sporer/sherpa-onnx-indic-conformer-600m-ctc-hi-int8",
            revision: "d9a1a931af5196623eb2f8bb92d126dc87752571",
            sherpaFamily: .nemoCtc,
            sizeBytes: 675_724_512,
            minimumRamGB: 4,
            languages: "Hindi",
            englishOnly: false,
            languageCodesOverride: ["hi"]
        ),
        .init(
            id: "rumble-2-flash",
            displayName: "Rumble-2-Flash",
            engine: .sherpaOnnx,
            // Reson8's Rumble-2-Flash (Apache-2.0): Qwen3-ASR 0.6B fine-tuned for
            // 45 languages, in place of Qwen3-ASR 0.6B, which retired onto it.
            // Same family and hotwords path; every language Qwen3 covered; an
            // int8 decoder of 426 MB against 756 MB; Open ASR English 6.60
            // against 7.07 on its card. Needs sherpa-onnx 2.0.4 (#4395) for its
            // control tokens. Not ranked first for any language, as Qwen3 was
            // not. Not measured here yet; see docs/local-model-review.md.
            repository: "csukuangfj/sherpa-onnx-rumble-2-flash-int8-2026-12-04",
            revision: "aab9cec2de7fd216fe9e1ff3320b3ad6456cf345",
            sherpaFamily: .qwen3Asr,
            sizeBytes: 650_781_419,
            minimumRamGB: 6,
            languages: "45 languages · auto-detect",
            englishOnly: false,
            languageCodesOverride: LocalModelLanguages.rumble,
            detectsLanguageAutomatically: true
        ),
        .init(
            id: "oruk-fourier-2b",
            displayName: "Oruk Fourier 2B",
            engine: .sherpaOnnx,
            repository: "oruk/oruk-fourier-2b",
            revision: "3fda023e157ce7986f137f76fcf326ed6e08fa73",
            sherpaFamily: .qwen3Asr,
            sizeBytes: 2_409_911_288,
            minimumRamGB: 8,
            languages: "English",
            englishOnly: true,
            languageCodesOverride: ["en"]
        ),
        .init(
            id: "zipformer-ko",
            displayName: "Zipformer Korean",
            engine: .sherpaOnnx,
            // icefall's KsponSpeech recipe: 10.6 CER on eval_clean with greedy
            // search, in 76 MB. The smallest Korean download by a factor of three,
            // and a specialist rather than SenseVoice's fifth language. Its
            // transcript arrives without word spacing unless the bridge joins
            // the tokens itself; see `SherpaOnnxBridge.c`.
            repository: "k2-fsa/sherpa-onnx-zipformer-korean-2024-06-24",
            revision: "0fb4b2b5c8d3e5766121481ba911961e3649c664",
            sherpaFamily: .zipformerTransducer,
            sizeBytes: 76_271_087,
            minimumRamGB: 2,
            languages: "Korean",
            englishOnly: false,
            languageCodesOverride: ["ko"]
        ),
        .init(
            id: "zipformer-vi",
            displayName: "Zipformer Vietnamese",
            engine: .sherpaOnnx,
            // VietASR's 68M Zipformer, trained on about 70,000 hours of
            // Vietnamese. Published comparisons put it level with PhoWhisper
            // Large -- a 1.5B Whisper fine-tuned for Vietnamese -- and ahead of
            // it on four of five VLSP sets, in 77 MB. It transcribes in capitals
            // with no punctuation; the recognizer lower-cases it and the styler
            // restores sentence case.
            repository: "csukuangfj/sherpa-onnx-zipformer-vi-int8-2025-04-20",
            revision: "b2745a435379992ad3f299635468db0c34918e1e",
            sherpaFamily: .zipformerTransducer,
            sizeBytes: 77_100_477,
            minimumRamGB: 2,
            languages: "Vietnamese",
            englishOnly: false,
            languageCodesOverride: ["vi"]
        ),
        // Telegram's TinyASR (Apache-2.0): Telegram's own files, run by its own
        // engine (native/tinyasr) rather than sherpa-onnx. A row with several
        // languages also carries tinylid, which hears which of them is spoken.
        // Measured in docs/local-model-review.md.
        .init(
            id: "tinyasr-en-es-it-pt",
            displayName: "TinyASR English, Spanish, Italian, Portuguese",
            engine: .sherpaOnnx,
            // LibriSpeech test-clean 4.87 WER, FLEURS Spanish 4.90, Italian 4.28,
            // Portuguese 5.34, with the language detected.
            repository: "TelegramMessenger/TinyASR",
            revision: "688bb321efd4609a4ff1378647faba0a6ce4e48e",
            sherpaFamily: .tinyAsr,
            sizeBytes: 38_016_698,
            minimumRamGB: 2,
            languages: "English, Spanish, Italian, Portuguese",
            englishOnly: false,
            languageCodesOverride: ["en", "es", "it", "pt"]
        ),
        .init(
            id: "tinyasr-lt-lv",
            displayName: "TinyASR Lithuanian, Latvian",
            engine: .sherpaOnnx,
            // FLEURS WER: Lithuanian 7.30, Latvian 5.54.
            repository: "TelegramMessenger/TinyASR",
            revision: "688bb321efd4609a4ff1378647faba0a6ce4e48e",
            sherpaFamily: .tinyAsr,
            sizeBytes: 42_622_496,
            minimumRamGB: 2,
            languages: "Lithuanian, Latvian",
            englishOnly: false,
            languageCodesOverride: ["lt", "lv"]
        ),
        .init(
            id: "tinyasr-pl-cs-sk",
            displayName: "TinyASR Polish, Czech, Slovak",
            engine: .sherpaOnnx,
            // FLEURS WER: Polish 8.71, Czech 6.81, Slovak 4.92.
            repository: "TelegramMessenger/TinyASR",
            revision: "688bb321efd4609a4ff1378647faba0a6ce4e48e",
            sherpaFamily: .tinyAsr,
            sizeBytes: 37_628_620,
            minimumRamGB: 2,
            languages: "Polish, Czech, Slovak",
            englishOnly: false,
            languageCodesOverride: ["pl", "cs", "sk"]
        ),
        .init(
            id: "tinyasr-hu-fi-et",
            displayName: "TinyASR Hungarian, Finnish, Estonian",
            engine: .sherpaOnnx,
            // FLEURS WER: Hungarian 12.20, Finnish 7.81, Estonian 9.29.
            repository: "TelegramMessenger/TinyASR",
            revision: "688bb321efd4609a4ff1378647faba0a6ce4e48e",
            sherpaFamily: .tinyAsr,
            sizeBytes: 43_589_623,
            minimumRamGB: 2,
            languages: "Hungarian, Finnish, Estonian",
            englishOnly: false,
            languageCodesOverride: ["hu", "fi", "et"]
        ),
        .init(
            id: "tinyasr-bg-sr-hr-sl",
            displayName: "TinyASR Bulgarian, Serbian, Croatian, Slovenian",
            engine: .sherpaOnnx,
            // FLEURS WER: Bulgarian 7.73, Serbian 5.44, Croatian 5.98,
            // Slovenian 12.09.
            repository: "TelegramMessenger/TinyASR",
            revision: "688bb321efd4609a4ff1378647faba0a6ce4e48e",
            sherpaFamily: .tinyAsr,
            sizeBytes: 42_607_767,
            minimumRamGB: 2,
            languages: "Bulgarian, Serbian, Croatian, Slovenian",
            englishOnly: false,
            languageCodesOverride: ["bg", "sr", "hr", "sl"]
        ),
        .init(
            id: "tinyasr-ro",
            displayName: "TinyASR Romanian",
            engine: .sherpaOnnx,
            // FLEURS WER: Romanian 10.25.
            repository: "TelegramMessenger/TinyASR",
            revision: "688bb321efd4609a4ff1378647faba0a6ce4e48e",
            sherpaFamily: .tinyAsr,
            sizeBytes: 42_624_247,
            minimumRamGB: 2,
            languages: "Romanian",
            englishOnly: false,
            languageCodesOverride: ["ro"]
        ),
        .init(
            id: "tinyasr-el",
            displayName: "TinyASR Greek",
            engine: .sherpaOnnx,
            // FLEURS WER: Greek 10.22.
            repository: "TelegramMessenger/TinyASR",
            revision: "688bb321efd4609a4ff1378647faba0a6ce4e48e",
            sherpaFamily: .tinyAsr,
            sizeBytes: 37_781_865,
            minimumRamGB: 2,
            languages: "Greek",
            englishOnly: false,
            languageCodesOverride: ["el"]
        ),
        .init(
            id: "tinyasr-nl-sv-no-da",
            displayName: "TinyASR Dutch, Swedish, Norwegian, Danish",
            engine: .sherpaOnnx,
            // FLEURS WER: Dutch 11.89, Swedish 13.81, Norwegian 7.33, Danish
            // 15.40.
            repository: "TelegramMessenger/TinyASR",
            revision: "688bb321efd4609a4ff1378647faba0a6ce4e48e",
            sherpaFamily: .tinyAsr,
            sizeBytes: 44_093_073,
            minimumRamGB: 2,
            languages: "Dutch, Swedish, Norwegian, Danish",
            englishOnly: false,
            languageCodesOverride: ["nl", "sv", "no", "da"]
        ),
        .init(
            id: "tinyasr-en-ru-uk",
            displayName: "TinyASR English, Russian, Ukrainian",
            engine: .sherpaOnnx,
            // FLEURS WER: Russian 5.58, Ukrainian 5.80.
            repository: "TelegramMessenger/TinyASR",
            revision: "688bb321efd4609a4ff1378647faba0a6ce4e48e",
            sherpaFamily: .tinyAsr,
            sizeBytes: 39_215_792,
            minimumRamGB: 2,
            languages: "English, Russian, Ukrainian",
            englishOnly: false,
            languageCodesOverride: ["en", "ru", "uk"]
        ),
        .init(
            id: "tinyasr-fr-de",
            displayName: "TinyASR French, German",
            engine: .sherpaOnnx,
            // FLEURS WER: French 8.58, German 6.40.
            repository: "TelegramMessenger/TinyASR",
            revision: "688bb321efd4609a4ff1378647faba0a6ce4e48e",
            sherpaFamily: .tinyAsr,
            sizeBytes: 38_089_450,
            minimumRamGB: 2,
            languages: "French, German",
            englishOnly: false,
            languageCodesOverride: ["fr", "de"]
        ),
        .init(
            id: "tinyasr-tr",
            displayName: "TinyASR Turkish",
            engine: .sherpaOnnx,
            // FLEURS WER: Turkish 5.83.
            repository: "TelegramMessenger/TinyASR",
            revision: "688bb321efd4609a4ff1378647faba0a6ce4e48e",
            sherpaFamily: .tinyAsr,
            sizeBytes: 37_128_353,
            minimumRamGB: 2,
            languages: "Turkish",
            englishOnly: false,
            languageCodesOverride: ["tr"]
        ),
        .init(
            id: "tinyasr-ar",
            displayName: "TinyASR Arabic",
            engine: .sherpaOnnx,
            // FLEURS WER: Arabic 9.56.
            repository: "TelegramMessenger/TinyASR",
            revision: "688bb321efd4609a4ff1378647faba0a6ce4e48e",
            sherpaFamily: .tinyAsr,
            sizeBytes: 33_225_041,
            minimumRamGB: 2,
            languages: "Arabic",
            englishOnly: false,
            languageCodesOverride: ["ar"]
        ),
        .init(
            id: "tinyasr-fa",
            displayName: "TinyASR Persian",
            engine: .sherpaOnnx,
            // FLEURS WER: Persian 7.63.
            repository: "TelegramMessenger/TinyASR",
            revision: "688bb321efd4609a4ff1378647faba0a6ce4e48e",
            sherpaFamily: .tinyAsr,
            sizeBytes: 37_752_551,
            minimumRamGB: 2,
            languages: "Persian",
            englishOnly: false,
            languageCodesOverride: ["fa"]
        ),
        .init(
            id: "tinyasr-he",
            displayName: "TinyASR Hebrew",
            engine: .sherpaOnnx,
            // FLEURS WER: Hebrew 19.92.
            repository: "TelegramMessenger/TinyASR",
            revision: "688bb321efd4609a4ff1378647faba0a6ce4e48e",
            sherpaFamily: .tinyAsr,
            sizeBytes: 39_736_424,
            minimumRamGB: 2,
            languages: "Hebrew",
            englishOnly: false,
            languageCodesOverride: ["he"]
        ),
        .init(
            id: "tinyasr-hi-mr-ur",
            displayName: "TinyASR Hindi, Marathi, Urdu",
            engine: .sherpaOnnx,
            // FLEURS WER: Hindi 10.30, Marathi 18.83, Urdu 14.55.
            repository: "TelegramMessenger/TinyASR",
            revision: "688bb321efd4609a4ff1378647faba0a6ce4e48e",
            sherpaFamily: .tinyAsr,
            sizeBytes: 37_660_439,
            minimumRamGB: 2,
            languages: "Hindi, Marathi, Urdu",
            englishOnly: false,
            languageCodesOverride: ["hi", "mr", "ur"]
        ),
        .init(
            id: "tinyasr-bn",
            displayName: "TinyASR Bengali",
            engine: .sherpaOnnx,
            // FLEURS WER: Bengali 11.30.
            repository: "TelegramMessenger/TinyASR",
            revision: "688bb321efd4609a4ff1378647faba0a6ce4e48e",
            sherpaFamily: .tinyAsr,
            sizeBytes: 37_771_243,
            minimumRamGB: 2,
            languages: "Bengali",
            englishOnly: false,
            languageCodesOverride: ["bn"]
        ),
        .init(
            id: "tinyasr-gu-pa",
            displayName: "TinyASR Gujarati, Punjabi",
            engine: .sherpaOnnx,
            // FLEURS WER: Gujarati 15.62, Punjabi 16.05.
            repository: "TelegramMessenger/TinyASR",
            revision: "688bb321efd4609a4ff1378647faba0a6ce4e48e",
            sherpaFamily: .tinyAsr,
            sizeBytes: 44_105_650,
            minimumRamGB: 2,
            languages: "Gujarati, Punjabi",
            englishOnly: false,
            languageCodesOverride: ["gu", "pa"]
        ),
        .init(
            id: "tinyasr-ta-te-kn-ml",
            displayName: "TinyASR Tamil, Telugu, Kannada, Malayalam",
            engine: .sherpaOnnx,
            // FLEURS WER: Tamil 32.85, Telugu 19.26, Kannada 15.18, Malayalam
            // 19.55.
            repository: "TelegramMessenger/TinyASR",
            revision: "688bb321efd4609a4ff1378647faba0a6ce4e48e",
            sherpaFamily: .tinyAsr,
            sizeBytes: 44_564_251,
            minimumRamGB: 2,
            languages: "Tamil, Telugu, Kannada, Malayalam",
            englishOnly: false,
            languageCodesOverride: ["ta", "te", "kn", "ml"]
        ),
        .init(
            id: "tinyasr-id-ms",
            displayName: "TinyASR Indonesian, Malay",
            engine: .sherpaOnnx,
            // FLEURS WER: Indonesian 4.92, Malay 6.32.
            repository: "TelegramMessenger/TinyASR",
            revision: "688bb321efd4609a4ff1378647faba0a6ce4e48e",
            sherpaFamily: .tinyAsr,
            sizeBytes: 37_122_593,
            minimumRamGB: 2,
            languages: "Indonesian, Malay",
            englishOnly: false,
            languageCodesOverride: ["id", "ms"]
        ),
        .init(
            id: "tinyasr-th",
            displayName: "TinyASR Thai",
            engine: .sherpaOnnx,
            // FLEURS Thai 3.39 CER.
            repository: "TelegramMessenger/TinyASR",
            revision: "688bb321efd4609a4ff1378647faba0a6ce4e48e",
            sherpaFamily: .tinyAsr,
            sizeBytes: 38_741_731,
            minimumRamGB: 2,
            languages: "Thai",
            englishOnly: false,
            languageCodesOverride: ["th"]
        ),
        .init(
            id: "tinyasr-vi",
            displayName: "TinyASR Vietnamese",
            engine: .sherpaOnnx,
            // FLEURS WER: Vietnamese 5.04.
            repository: "TelegramMessenger/TinyASR",
            revision: "688bb321efd4609a4ff1378647faba0a6ce4e48e",
            sherpaFamily: .tinyAsr,
            sizeBytes: 38_730_929,
            minimumRamGB: 2,
            languages: "Vietnamese",
            englishOnly: false,
            languageCodesOverride: ["vi"]
        ),
        .init(
            id: "tinyasr-ko",
            displayName: "TinyASR Korean",
            engine: .sherpaOnnx,
            // FLEURS Korean 5.15 CER.
            repository: "TelegramMessenger/TinyASR",
            revision: "688bb321efd4609a4ff1378647faba0a6ce4e48e",
            sherpaFamily: .tinyAsr,
            sizeBytes: 39_708_507,
            minimumRamGB: 2,
            languages: "Korean",
            englishOnly: false,
            languageCodesOverride: ["ko"]
        ),
        .init(
            id: "tinyasr-ja",
            displayName: "TinyASR Japanese",
            engine: .sherpaOnnx,
            // FLEURS Japanese 6.31 CER.
            repository: "TelegramMessenger/TinyASR",
            revision: "688bb321efd4609a4ff1378647faba0a6ce4e48e",
            sherpaFamily: .tinyAsr,
            sizeBytes: 40_701_013,
            minimumRamGB: 2,
            languages: "Japanese",
            englishOnly: false,
            languageCodesOverride: ["ja"]
        ),
        .init(
            id: "tinyasr-zh",
            displayName: "TinyASR Mandarin Chinese",
            engine: .sherpaOnnx,
            // FLEURS Mandarin Chinese 7.98 CER.
            repository: "TelegramMessenger/TinyASR",
            revision: "688bb321efd4609a4ff1378647faba0a6ce4e48e",
            sherpaFamily: .tinyAsr,
            sizeBytes: 39_185_289,
            minimumRamGB: 2,
            languages: "Mandarin Chinese",
            englishOnly: false,
            languageCodesOverride: ["zh"]
        ),
        .init(
            id: "tinyasr-yue",
            displayName: "TinyASR Cantonese",
            engine: .sherpaOnnx,
            // FLEURS Cantonese 10.82 CER.
            repository: "TelegramMessenger/TinyASR",
            revision: "688bb321efd4609a4ff1378647faba0a6ce4e48e",
            sherpaFamily: .tinyAsr,
            sizeBytes: 41_664_988,
            minimumRamGB: 2,
            languages: "Cantonese",
            englishOnly: false,
            languageCodesOverride: ["yue"]
        ),
    ]

    static func descriptor(for id: String?) -> LocalModelDescriptor? {
        guard let id else { return nil }
        return all.first { $0.id == id }
    }

    static var deviceMemoryGB: Int {
        Int(ProcessInfo.processInfo.physicalMemory / 1_000_000_000)
    }

    static func isUsableOnDevice(_ descriptor: LocalModelDescriptor) -> Bool {
        deviceMemoryGB >= descriptor.minimumRamGB
    }

    /// Everything this iPhone can actually run, smallest first.
    static var usableOnDevice: [LocalModelDescriptor] { all.filter(isUsableOnDevice) }

    /// The default pick: the first of `recommendations`, which is the one that
    /// covers this iPhone's language best.
    static var recommended: LocalModelDescriptor {
        recommended(deviceMemoryGB: deviceMemoryGB)
    }

    static func recommended(
        deviceMemoryGB: Int,
        language: String = deviceLanguage
    ) -> LocalModelDescriptor {
        recommendations(deviceMemoryGB: deviceMemoryGB, language: language).first?.model
            ?? lastResort(deviceMemoryGB: deviceMemoryGB)
    }

    /// Three or four models worth offering on this iPhone, best first.
    ///
    /// One recommendation cannot answer the question people actually have. A
    /// phone that can run the 0.6B Parakeet encoder should be told so, but the
    /// person holding it may want their own language instead of English, or a
    /// 100 MB download instead of a 670 MB one on cellular. So the picker offers
    /// the accurate English model, the widest multilingual model, the specialist
    /// for the phone's own language, and the smallest thing that still covers
    /// that language, deduplicated and capped at four.
    ///
    /// Mirrors `recommendations` in `LocalModelCatalog.kt`; the catalogs differ,
    /// the roles do not.
    static func recommendations(
        deviceMemoryGB: Int,
        language: String = deviceLanguage
    ) -> [ModelPick] {
        recommendations(deviceMemoryGB: deviceMemoryGB, languages: [language])
    }

    /// `languages` is the enabled-keyboard list from `spokenLanguages`.
    /// Each non-English code gets its compact specialist (GigaAM for `ru`,
    /// SenseVoice for `zh`, …). A language that is not on a keyboard must not
    /// appear here — that is how Chinese stopped showing up on a Russian layout.
    static func recommendations(
        deviceMemoryGB: Int,
        languages: [String]
    ) -> [ModelPick] {
        var needed: [String] = []
        for raw in languages {
            guard let code = normalizedLanguageCode(raw) else { continue }
            if !needed.contains(code) { needed.append(code) }
        }
        if needed.isEmpty { needed = [deviceLanguage] }

        let lead = needed[0]
        let english = bestEnglish(deviceMemoryGB: deviceMemoryGB)
        let multilingual = bestMultilingual(deviceMemoryGB: deviceMemoryGB, languages: needed)
        let leadMultilingual = bestMultilingual(deviceMemoryGB: deviceMemoryGB, language: lead)
        let compact = smallestCovering(deviceMemoryGB: deviceMemoryGB, language: lead)

        var picks: [ModelPick] = []
        func add(_ role: ModelPickRole, _ model: LocalModelDescriptor?) {
            guard let model, !picks.contains(where: { $0.model.id == model.id }) else { return }
            picks.append(ModelPick(role: role, model: model))
        }
        // Two keyboard languages mean no single-language specialist can serve
        // them both, so a model that covers them can lead — the Russian
        // specialist in first place, the card that carries FOR YOU, cannot
        // hear a word of the English keyboard next to it.
        //
        // Only when that model is also the one the lead language would pick on
        // its own. Parakeet Ultra covering English and Russian is a first-rate
        // English model; a model that merely lists English beside Hindi is not,
        // and leading with one put an Asian-language model above Parakeet on an
        // English iPhone.
        if needed.count > 1, let multilingual, multilingual.id == leadMultilingual?.id {
            add(.multilingual, multilingual)
        }
        if lead == "en" {
            add(.english, english)
        } else {
            add(.regional, starter(for: lead, deviceMemoryGB: deviceMemoryGB))
        }
        add(.multilingual, multilingual)
        for language in needed.dropFirst() where language != "en" {
            add(.regional, starter(for: language, deviceMemoryGB: deviceMemoryGB))
        }
        if lead != "en" {
            add(.english, english)
        }
        add(.compact, compact)

        // One card per language on top of the usual four, so a phone with
        // several keyboards still sees each language's specialist in Settings.
        let ordered = Array(picks.prefix(max(4, needed.count + 1)))
        return ordered.isEmpty
            ? [ModelPick(role: .compact, model: lastResort(deviceMemoryGB: deviceMemoryGB))]
            : ordered
    }

    /// The three cards on Choose model: only models at the top for accuracy.
    ///
    /// `recommendations` answers several questions at once, and two of its
    /// answers — the smallest download, and a wide model that merely covers a
    /// language — are the ones that dictate worst. First run is where someone
    /// decides whether dictation works, so it offers only the lowest word error
    /// rates this iPhone can hold, and leaves the rest to More models.
    ///
    /// Falls back to the plain recommendations on a phone that fits none of
    /// them, because an empty page is worse than a smaller model.
    static func onboardingRecommendations(
        deviceMemoryGB: Int,
        languages: [String],
        priority: ModelGuidancePriority = .balanced,
        limit: Int = 3
    ) -> [ModelPick] {
        var needed: [String] = []
        for raw in languages {
            guard let code = normalizedLanguageCode(raw) else { continue }
            if !needed.contains(code) { needed.append(code) }
        }
        if needed.isEmpty { needed = [deviceLanguage] }
        let lead = needed[0]
        let base = recommendations(deviceMemoryGB: deviceMemoryGB, languages: needed)

        var picks: [ModelPick]
        switch priority {
        case .balanced:
            let leadRanking = accuracyRanking(for: lead)
            func fits(_ model: LocalModelDescriptor, _ language: String) -> Bool {
                deviceMemoryGB >= model.minimumRamGB && model.covers(language)
            }
            func role(of model: LocalModelDescriptor) -> ModelPickRole {
                model.englishOnly ? .english
                    : model.languageCodes.count == 1 ? .regional : .multilingual
            }
            // The lead language's most accurate model is the first card, the
            // one that carries FOR YOU. `base` leads with whatever its roles
            // put first, which on a Croatian iPhone with a Hindi keyboard was
            // the Hindi model — "Asian languages", captioned "Most accurate
            // for Croatian".
            picks = leadRanking.lazy
                .compactMap(descriptor(for:))
                .first { fits($0, lead) }
                .map { [ModelPick(role: role(of: $0), model: $0)] } ?? []
            for pick in base where !picks.contains(where: { $0.model.id == pick.model.id }) {
                if needed.contains(where: { isHighAccuracy(pick.model, for: $0) }) {
                    picks.append(pick)
                }
            }
            // Lead language first: its best models fill the page before a
            // second keyboard's do.
            for language in needed {
                for id in accuracyRanking(for: language) {
                    guard picks.count < limit else { break }
                    guard let model = descriptor(for: id),
                          fits(model, language),
                          !picks.contains(where: { $0.model.id == id })
                    else { continue }
                    picks.append(ModelPick(role: role(of: model), model: model))
                }
            }
            // Within the page, the lead language's own ranking decides the
            // order; anything it does not rank keeps its place after those.
            picks = Array(picks.prefix(limit)).enumerated().sorted { lhs, rhs in
                let l = leadRanking.firstIndex(of: lhs.element.model.id) ?? Int.max
                let r = leadRanking.firstIndex(of: rhs.element.model.id) ?? Int.max
                return l != r ? l < r : lhs.offset < rhs.offset
            }
            .map(\.element)
        case .lighter:
            // Smallest first, among models that cover this language.
            picks = fitting(deviceMemoryGB: deviceMemoryGB)
                .filter { $0.covers(lead) }
                .sorted { ($0.sizeBytes, $0.id) < ($1.sizeBytes, $1.id) }
                .reduce(into: [LocalModelDescriptor]()) { kept, model in
                    // One build per family. Whisper Tiny and Whisper Tiny
                    // English side by side are one choice shown twice.
                    let family = model.displayName.components(separatedBy: " · ").first
                    if !kept.contains(where: { $0.displayName.components(separatedBy: " · ").first == family }) {
                        kept.append(model)
                    }
                }
                .map { ModelPick(role: .compact, model: $0) }
        case .multilingual:
            let candidates = manyLanguagesPreference.compactMap(descriptor(for:)).filter {
                deviceMemoryGB >= $0.minimumRamGB && !$0.englishOnly && $0.covers(lead)
            }
            let coversAll = candidates.filter { model in needed.allSatisfy { model.covers($0) } }
            let rest = candidates.filter { model in !coversAll.contains { $0.id == model.id } }
            picks = (coversAll + rest).map { ModelPick(role: .multilingual, model: $0) }
        }
        let chosen = Array(picks.prefix(limit))
        return chosen.isEmpty ? Array(base.prefix(limit)) : chosen
    }

    /// Several languages in one model, the accurate ones first.
    private static let manyLanguagesPreference = [
        "parakeet-tdt-0.6b-ultra",
        "openai_whisper-large-v3-v20240930_626MB",
        "rumble-2-flash",
        "canary-180m-flash",
        "sense-voice",
        "openai_whisper-small_216MB",
        "openai_whisper-base",
    ]

    /// Whether `model` is among the most accurate for `language`.
    static func isHighAccuracy(_ model: LocalModelDescriptor, for language: String) -> Bool {
        model.covers(language) && accuracyRanking(for: language).contains(model.id)
    }

    /// The most accurate models for a language, lowest word error rate first,
    /// from the published benchmarks for each family (Hugging Face Open ASR
    /// Leaderboard for English, the model cards elsewhere). Whisper large-v3
    /// closes every list: it is the accurate answer for any language it covers,
    /// and the specialists above it beat it on theirs.
    ///
    /// A ranking, not measured numbers — nothing here was benchmarked on a
    /// phone. Small, tiny and base builds are left out on purpose.
    static func accuracyRanking(for language: String) -> [String] {
        let code = language.lowercased()
        let largeV3 = [
            "openai_whisper-large-v3-v20240930_626MB",
        ]
        switch code {
        case "en":
            // Parakeet Unified in place of v2, which retired onto it: the
            // same download and memory with fewer errors.
            return [
                "parakeet-unified-0.6b-en",
                "parakeet-tdt-0.6b-ultra",
                "canary-180m-flash",
                "parakeet-tdt-ctc-110m-en",
            ] + largeV3
        case "ru":
            return ["giga-am-v4-ru", "parakeet-tdt-0.6b-ultra"] + largeV3
        case "ja":
            return ["haas-ja-v1.5", "kanaria-ja", "sense-voice"] + largeV3
        case "zh", "yue":
            return ["sense-voice"] + largeV3
        case "ko":
            return ["tinyasr-ko", "sense-voice", "zipformer-ko"] + largeV3
        case "vi":
            return ["zipformer-vi"] + largeV3
        case "hi":
            return ["indic-conformer-hi"] + largeV3
        case "de", "es", "fr":
            return ["parakeet-tdt-0.6b-ultra", "canary-180m-flash"] + largeV3
        default:
            if tinyAsrLeads.contains(code), let tiny = tinyAsr(for: code) {
                return [tiny.id]
                    + (LocalModelLanguages.parakeetV3.contains(code) ? ["parakeet-tdt-0.6b-ultra"] : [])
                    + largeV3
            }
            if LocalModelLanguages.parakeetV3.contains(code) {
                return ["parakeet-tdt-0.6b-ultra"] + largeV3
            }
            // Bengali, Tamil, Thai, Indonesian and the rest of Asia have no
            // specialist here, so Whisper leads. Dolphin Small used to,
            // and was retired for how often it got these wrong.
            return largeV3
        }
    }

    /// The BCP-47 subtag from the phone, used to pick a first-run model.
    static var deviceLanguage: String {
        Locale.current.language.languageCode?.identifier ?? "en"
    }

    /// Languages that should drive the model picker.
    ///
    /// `keyboards` is primary-language tags from enabled IMEs (and test
    /// fixtures that look like them). One enabled Russian keyboard must
    /// recommend Russian — and must not recommend Chinese.
    static func spokenLanguages(
        device: String,
        keyboards: [String],
        explicit: String = ""
    ) -> [String] {
        let deviceCode = normalizedLanguageCode(device) ?? "en"
        let keyboardCodes = uniqueLanguageCodes(keyboards)

        var needed: [String] = []
        func append(_ code: String) {
            if !needed.contains(code) { needed.append(code) }
        }
        if let explicitCode = normalizedLanguageCode(explicit) {
            append(explicitCode)
        }
        // The phone's own language leads when it is also typed. It is still
        // not a keyboard on its own: a Chinese iPhone with Russian and English
        // layouts gets no Chinese model.
        if keyboardCodes.contains(deviceCode) {
            append(deviceCode)
        }
        keyboardCodes.forEach(append)
        if needed.isEmpty {
            append(deviceCode)
        }
        return needed
    }

    /// BCP-47 / keyboard `primaryLanguage` → catalog code (`ru`, `zh`, `en`).
    static func normalizedLanguageCode(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        let lowered = raw.lowercased()
        if lowered.contains("emoji") || lowered.contains("dictation") { return nil }
        if lowered.contains("vocaphone") { return nil }
        let localePart = raw.split(separator: "@").first.map(String.init) ?? raw
        // Third-party keyboard bundle IDs, e.g. com.foo.keyboard.
        if localePart.contains(".") { return nil }
        var code = Locale(identifier: localePart).language.languageCode?.identifier.lowercased()
            ?? localePart.split { $0 == "-" || $0 == "_" }.first.map(String.init)?.lowercased()
            ?? localePart.lowercased()
        if code.hasPrefix("zh") { code = "zh" }
        // Foundation canonicalises two of the picker's own codes into ones it
        // does not list: "tl" becomes "fil" and "no" becomes "nb". Dropped
        // here, they fell through to the phone's language, and a Filipino or
        // Norwegian speaker was offered English models.
        if code == "fil" { code = "tl" }
        if code == "nb" || code == "nn" { code = "no" }
        if code == "yue" { return "yue" }
        if code == TranscriptionLanguage.automatic.rawValue { return nil }
        if code == "und" || code == "mul" { return nil }
        guard LocalModelLanguages.picker.contains(code) else { return nil }
        return code
    }

    private static func uniqueLanguageCodes(_ raw: [String]) -> [String] {
        raw.compactMap(normalizedLanguageCode).reduce(into: [String]()) {
            if !$0.contains($1) { $0.append($1) }
        }
    }

    /// The most accurate English model this iPhone can hold. Parakeet first: on
    /// anything with the memory for it, it is both faster and more accurate than
    /// the Whisper of the same size, and it is why this list is not one line.
    private static func bestEnglish(deviceMemoryGB: Int) -> LocalModelDescriptor? {
        firstFitting(englishPreference, deviceMemoryGB: deviceMemoryGB)
            ?? fitting(deviceMemoryGB: deviceMemoryGB).first { $0.englishOnly }
    }

    /// The widest-coverage model that still covers this phone's own language.
    static func bestMultilingual(
        deviceMemoryGB: Int,
        language: String
    ) -> LocalModelDescriptor? {
        multilingualPreference.lazy
            .compactMap(descriptor(for:))
            .first {
                deviceMemoryGB >= $0.minimumRamGB && $0.covers(language)
            }
            ?? fitting(deviceMemoryGB: deviceMemoryGB).first {
                !$0.englishOnly && $0.covers(language)
            }
    }

    /// Widest model that still transcribes the lead language (`languages[0]`).
    /// Extra keyboard languages only widen coverage; they must not elect
    /// SenseVoice just because it hits more of {zh, ja, ko} than Parakeet hits
    /// of Russian.
    static func bestMultilingual(
        deviceMemoryGB: Int,
        languages: [String]
    ) -> LocalModelDescriptor? {
        let needed = languages.compactMap(normalizedLanguageCode)
        guard let lead = needed.first else {
            return bestMultilingual(deviceMemoryGB: deviceMemoryGB, language: deviceLanguage)
        }
        if needed.count == 1 {
            return bestMultilingual(deviceMemoryGB: deviceMemoryGB, language: lead)
        }
        let candidates = multilingualPreference.compactMap(descriptor(for:)).filter {
            deviceMemoryGB >= $0.minimumRamGB && $0.covers(lead)
        }
        if let coversAll = candidates.first(where: { model in
            needed.allSatisfy { model.covers($0) }
        }) {
            return coversAll
        }
        return candidates.max { a, b in
            let ac = needed.filter { a.covers($0) }.count
            let bc = needed.filter { b.covers($0) }.count
            if ac != bc { return ac < bc }
            func breadth(_ model: LocalModelDescriptor) -> Int {
                if model.englishOnly { return 1 }
                return model.languageCodes.isEmpty ? .max : model.languageCodes.count
            }
            return breadth(a) < breadth(b)
        } ?? bestMultilingual(deviceMemoryGB: deviceMemoryGB, language: lead)
    }

    /// The lightest download that still transcribes this phone's language.
    ///
    /// Except in English, where the 110M Parakeet stays the small model: TinyASR
    /// saves 62 MB on it and makes about twice the errors.
    private static func smallestCovering(
        deviceMemoryGB: Int,
        language: String
    ) -> LocalModelDescriptor? {
        if language == "en",
           let small = firstFitting(["parakeet-tdt-ctc-110m-en"], deviceMemoryGB: deviceMemoryGB) {
            return small
        }
        return fitting(deviceMemoryGB: deviceMemoryGB)
            .filter { $0.covers(language) }
            .min { $0.sizeBytes < $1.sizeBytes }
    }

    /// The compact specialist for `language`, or nil when the catalog has none
    /// and scoring should fall through to a small multilingual model instead.
    private static func starter(
        for language: String,
        deviceMemoryGB: Int
    ) -> LocalModelDescriptor? {
        let code = language.lowercased()
        if tinyAsrLeads.contains(code) { return tinyAsr(for: code) }
        if let model = descriptor(for: starterIDs[code]), deviceMemoryGB >= model.minimumRamGB {
            return model
        }
        // The multilingual Parakeet is the better model wherever it covers the
        // language and fits. Where it does not, TinyASR goes before the small
        // Whisper builds.
        let parakeet = firstFitting(["parakeet-tdt-0.6b-ultra"], deviceMemoryGB: deviceMemoryGB)
        return parakeet?.covers(code) == true ? nil : tinyAsr(for: code)
    }

    /// TinyASR's row for `language`, or nil.
    private static func tinyAsr(for language: String) -> LocalModelDescriptor? {
        all.first { $0.sherpaFamily == .tinyAsr && $0.covers(language) }
    }

    /// Languages TinyASR leads in: at least 30% fewer errors on FLEURS than the
    /// multilingual Parakeet, for Thai than Omnilingual and for Korean than
    /// SenseVoice. See docs/local-model-review.md.
    private static let tinyAsrLeads: Set<String> = [
        "bg", "cs", "el", "et", "fi", "hr", "hu", "ko", "lt", "lv", "ro", "sk", "sl", "th"
    ]

    private static func fitting(deviceMemoryGB: Int) -> [LocalModelDescriptor] {
        all.filter { deviceMemoryGB >= $0.minimumRamGB }
    }

    private static func firstFitting(
        _ ids: [String],
        deviceMemoryGB: Int
    ) -> LocalModelDescriptor? {
        ids.lazy.compactMap(descriptor(for:)).first { deviceMemoryGB >= $0.minimumRamGB }
    }

    /// Nothing fit, so fall back to whatever the phone can hold.
    private static func lastResort(deviceMemoryGB: Int) -> LocalModelDescriptor {
        fitting(deviceMemoryGB: deviceMemoryGB).min { $0.minimumRamGB < $1.minimumRamGB } ?? all[0]
    }

    /// English models best first. Parakeet leads wherever the memory allows it.
    ///
    /// Parakeet Unified is the 0.6B English model, in place of v2: the same
    /// download and memory, with fewer errors on every LibriSpeech set. See the
    /// note on its catalog entry. v2 has retired onto it.
    ///
    /// The 110M Parakeet is the small English model: a fifth of the 0.6B's
    /// download, about three times as fast on the same CPU, at 3.00 against
    /// 1.75 WER for v2 on LibriSpeech test-clean. See the note on its catalog
    /// entry.
    ///
    /// The `.en` WhisperKit builds are gone from the catalog, so the multilingual
    /// Base build is the whisper fallback for English too.
    private static let englishPreference = [
        "parakeet-unified-0.6b-en",
        "parakeet-tdt-ctc-110m-en",
        "openai_whisper-base"
    ]

    /// Multilingual models by breadth of coverage, widest first.
    private static let multilingualPreference = [
        "parakeet-tdt-0.6b-ultra",
        // Wider than Parakeet Ultra, but behind it on the European languages both
        // cover, so second.
        "rumble-2-flash",
        "canary-180m-flash",
        "sense-voice",
        "openai_whisper-base"
    ]

    /// The compact specialist each language gets at first run, where one exists.
    ///
    /// This is the first transcription most people ever see, so "compact" is a
    /// tie-breaker here and never the whole argument.
    ///
    /// Mirrors `starterForLanguage` in `LocalModelCatalog.kt`, except for the
    /// Indic and South East Asian range: Android leaves those to its Whisper
    /// scoring, which keeps its 874 MB large build off first run.
    private static let starterIDs: [String: String] = [
        "de": "canary-180m-flash", "es": "canary-180m-flash", "fr": "canary-180m-flash",
        "zh": "sense-voice", "yue": "sense-voice",
        // Kanaria: fewer errors than SenseVoice's Japanese, in 287 MB.
        "ja": "kanaria-ja",
        "ru": "giga-am-v4-ru",
        // A Vietnamese specialist trained on 70,000 hours, in 77 MB.
        "vi": "zipformer-vi",
        // IndicConformer: about a quarter of Whisper Small's errors on FLEURS
        // Hindi, at the size of Whisper Large.
        "hi": "indic-conformer-hi"
    ].merging(
        // No specialist here is good enough to lead for these, so Whisper's
        // most accurate build does. Dolphin Small used to, and was retired for
        // how often it got them wrong. A phone that cannot hold Large gets no
        // starter, and the smaller Whisper builds answer instead.
        ["bn", "ta", "te", "gu", "pa", "mr", "as", "ne", "ur", "th", "id", "ms"]
            .map { ($0, "openai_whisper-large-v3-v20240930_626MB") },
        uniquingKeysWith: { existing, _ in existing }
    )
}

/// The trade-off a recommendation is ranked by. Choose model offers one
/// row per trade-off; see `LocalModelCatalog.modelChoices`.
enum ModelGuidancePriority: String, CaseIterable, Identifiable, Sendable {
    case balanced
    case lighter
    case multilingual

    var id: String { rawValue }
}

enum ModelPickRole: String, Sendable {
    case english
    case multilingual
    case regional
    case compact
}

struct ModelPick: Sendable, Equatable {
    let role: ModelPickRole
    let model: LocalModelDescriptor
}

/// Who trained a model. Shown as its icon, because a name like "Parakeet TDT
/// 0.6B" means nothing to most people and "NVIDIA" or "OpenAI" often does.
enum ModelMaker: String, CaseIterable, Sendable {
    case nvidia
    case openAI
    case huggingFace
    case alibaba
    case oruk
    case usefulSensors
    case sber
    case meta
    case nextGenKaldi
    case ai4bharat
    case parakeetInc
    case thirdIntelligence
    case reson8
    case theStage
    case telegram

    var displayName: String {
        switch self {
        case .nvidia: "NVIDIA"
        case .openAI: "OpenAI"
        case .huggingFace: "Hugging Face"
        case .alibaba: "Alibaba"
        case .oruk: "Oruk"
        case .usefulSensors: "Useful Sensors"
        case .sber: "Sber"
        case .meta: "Meta"
        case .nextGenKaldi: "Next-gen Kaldi"
        case .ai4bharat: "AI4Bharat"
        case .parakeetInc: "Parakeet Inc"
        case .thirdIntelligence: "Third Intelligence"
        case .reson8: "Reson8"
        case .theStage: "TheStage AI"
        case .telegram: "Telegram"
        }
    }
}

extension LocalModelDescriptor {
    /// Read from the identifier's family, which is stable across builds.
    var maker: ModelMaker {
        if id.hasPrefix("oruk-") { return .oruk }
        if id.hasPrefix("kanaria") { return .parakeetInc }
        if id.hasPrefix("haas-") { return .thirdIntelligence }
        if id.hasPrefix("rumble") { return .reson8 }
        if id.hasPrefix("thestage") { return .theStage }
        if id.hasPrefix("omnilingual") { return .meta }
        if id.hasPrefix("openai_whisper") { return .openAI }
        if id.hasPrefix("moonshine") { return .usefulSensors }
        if id.hasPrefix("sense-voice") || id.hasPrefix("qwen") { return .alibaba }
        if id.hasPrefix("giga-am") { return .sber }
        if id.hasPrefix("zipformer") { return .nextGenKaldi }
        if id.hasPrefix("tinyasr") { return .telegram }
        if id.hasPrefix("indic-conformer") { return .ai4bharat }
        return .nvidia
    }
}

extension LocalModelDescriptor {
    /// Whether this model transcribes `language` at all. Empty coverage means no
    /// restriction, which is the honest answer for Whisper's multilingual builds.
    func covers(_ language: String) -> Bool {
        let code = language.lowercased()
        if code.isEmpty { return true }
        if englishOnly { return code == "en" }
        if !languageCodes.isEmpty { return languageCodes.contains(code) }
        if engine == .whisperKit, LocalModelLanguages.largeV3Only.contains(code) {
            return id.contains("large-v3")
        }
        return true
    }
}

/// One of the three answers Choose model offers, named by what it trades
/// rather than by what it is.
///
/// People pick a download by what it costs them and what it gets right, not
/// by a family name. So the page asks one question — which language — and
/// answers with at most three rows: the most accurate model for it, a much
/// smaller one, and one that hears more languages. Everything else is behind
/// All models.
struct ModelChoice: Sendable, Equatable, Identifiable {
    enum Kind: String, Sendable, Equatable {
        case best
        case smaller
        case moreLanguages
    }

    let kind: Kind
    let model: LocalModelDescriptor

    var id: String { model.id }
}

extension LocalModelCatalog {
    /// A smaller choice has to be a real saving: under this share of the best
    /// model's download. Two 600 MB rows offered as "smaller" and "best" are
    /// one choice shown twice.
    static let smallerChoiceShare = 0.6

    /// The lowest `ModelPlainLanguage.accuracy` a smaller choice may have: it
    /// is offered as a trade, and a Basic model is not one.
    static let minimumSmallerChoiceAccuracy = 2

    /// The rows on Choose model, best first, each model once. Empty when
    /// nothing this iPhone can run covers the language.
    static func modelChoices(
        deviceMemoryGB: Int,
        languages: [String]
    ) -> [ModelChoice] {
        // Every row must hear the language the page asked about. The
        // recommendations fall back to anything that fits when nothing covers
        // it, which is right for a first-run default and wrong for a row
        // titled "Best for Croatian".
        let lead = languages.lazy.compactMap(normalizedLanguageCode).first ?? deviceLanguage
        func recommended(_ priority: ModelGuidancePriority) -> [LocalModelDescriptor] {
            onboardingRecommendations(
                deviceMemoryGB: deviceMemoryGB,
                languages: languages,
                priority: priority,
                limit: 6
            )
            .map(\.model)
            .filter { $0.covers(lead) && deviceMemoryGB >= $0.minimumRamGB }
        }
        let accurate = recommended(.balanced)
        let lighter = recommended(.lighter)
        let wide = recommended(.multilingual)
        // No ranked model fits — a 3 GB iPhone asking for Croatian — so the
        // best rated of what does: Whisper Small over Whisper Base.
        let ranked = accurate.first { isHighAccuracy($0, for: lead) }
        let fallback = (accurate + lighter + wide).max {
            $0.plain.accuracy != $1.plain.accuracy
                ? $0.plain.accuracy < $1.plain.accuracy
                : $0.sizeBytes > $1.sizeBytes
        }
        guard let best = ranked ?? fallback else { return [] }
        var choices = [ModelChoice(kind: .best, model: best)]

        // The most accurate model that is a real saving, and only then the
        // plain smallest: a Japanese speaker is better served by SenseVoice at
        // 240 MB than by the 147 MB Whisper Base.
        //
        // Never a Basic model, though. Whisper Base was the smaller row for
        // Hindi, sold as "a few more mistakes", when outside English it makes
        // far more than a few. No smaller row is more honest than that one.
        let ceiling = Double(best.sizeBytes) * smallerChoiceShare
        let isSaving = { (model: LocalModelDescriptor) in
            model.id != best.id && Double(model.sizeBytes) < ceiling
                && model.plain.accuracy >= minimumSmallerChoiceAccuracy
        }
        // Rated best first, then the smaller of two equals — across both
        // lists, so size never outranks accuracy: English gets the 131 MB
        // English model rather than the 207 MB four-language one, and Italian
        // gets Whisper Small rather than the less accurate Whisper Base.
        var seen = Set<String>()
        let savings = (accurate + lighter)
            .filter { isSaving($0) && seen.insert($0.id).inserted }
            .sorted {
                $0.plain.accuracy != $1.plain.accuracy
                    ? $0.plain.accuracy > $1.plain.accuracy
                    : $0.sizeBytes < $1.sizeBytes
            }
        if let smaller = savings.first {
            choices.append(ModelChoice(kind: .smaller, model: smaller))
        }

        // Only when it genuinely hears more than the best one does.
        func breadth(_ model: LocalModelDescriptor) -> Int {
            if model.englishOnly { return 1 }
            return model.languageCodes.isEmpty ? .max : model.languageCodes.count
        }
        if let more = wide.first(where: { model in
            breadth(model) > breadth(best) && !choices.contains { $0.model.id == model.id }
        }) {
            choices.append(ModelChoice(kind: .moreLanguages, model: more))
        }
        return choices
    }
}
