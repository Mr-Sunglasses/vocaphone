import Foundation

/// What a model is for, in words someone with no idea what a speech model is
/// can choose between.
///
/// The catalog's names are the upstream ones — "Parakeet TDT 0.6B", "Canary
/// 180M Flash" — and they are right to keep for anyone who looks the model up,
/// but on their own they say nothing about which one to download. The picker
/// leads with `title` and `summary` and keeps the upstream name as the small
/// print underneath.
///
/// The ratings are relative to the rest of this catalog, not measurements:
/// accuracy follows `LocalModelCatalog.accuracyRanking` and the published
/// numbers quoted beside each catalog entry, speed the arm64 timings recorded
/// there. Nothing here was benchmarked on a phone. Mirrors
/// `ModelPlainLanguage.kt`.
struct ModelPlainLanguage: Sendable, Equatable {
    /// A few words naming the job, such as "Most accurate English".
    let title: String
    /// One sentence on what the model is good at and what it costs.
    let summary: String
    /// 1 to 4, how often it gets the words right, relative to this catalog.
    let accuracy: Int
    /// 1 to 4, how quickly text appears after speaking, relative to this catalog.
    let speed: Int

    static let maximumRating = 4
    static let unrated = 0

    /// Every catalog id. `ModelPlainLanguageTests` fails when a model is added
    /// without an entry, so a new row cannot reach the picker unexplained.
    static let byID: [String: ModelPlainLanguage] = [
        "openai_whisper-base": .init(
            title: "Basic · most languages",
            summary: "Small and works with almost any language, but makes more mistakes.",
            accuracy: 1, speed: 3
        ),
        "openai_whisper-small_216MB": .init(
            title: "Good · most languages",
            summary: "Works with almost any language. Fewer mistakes than Basic, a little slower.",
            accuracy: 2, speed: 2
        ),
        "openai_whisper-large-v3-v20240930_626MB": .init(
            title: "Best · most languages",
            summary: "The most accurate choice for a language with no model of its own here. "
                + "Slower, and a large download.",
            accuracy: 4, speed: 1
        ),
        "thestage_thewhisper-large-v3-turbo": .init(
            title: "Best · most languages, retrained",
            summary: "Whisper Turbo retrained by TheStage AI for fewer mistakes, "
                + "especially in English and Hindi. Slower, and a large download.",
            accuracy: 4, speed: 1
        ),
        "omnilingual-300m-ctc": .init(
            title: "Hundreds of languages",
            summary: "Understands far more languages than anything else here, including rare ones. "
                + "Less accurate in common languages.",
            accuracy: 2, speed: 2
        ),
        "parakeet-tdt-ctc-110m-en": .init(
            title: "Small English",
            summary: "Accurate, fast English with punctuation, in a small download.",
            accuracy: 3, speed: 4
        ),
        "parakeet-unified-0.6b-en": .init(
            title: "Most accurate English",
            summary: "The most accurate English model here, and writes numbers as digits. "
                + "A large download.",
            accuracy: 4, speed: 3
        ),
        "parakeet-tdt-0.6b-ultra": .init(
            title: "European languages",
            summary: "Very accurate in 25 European languages, English included, "
                + "and tells them apart by itself.",
            accuracy: 4, speed: 3
        ),
        "sense-voice": .init(
            title: "Chinese, Japanese and Korean",
            summary: "Mandarin, Cantonese, Japanese, Korean and English in one fast model.",
            accuracy: 3, speed: 4
        ),
        "rumble-2-flash": .init(
            title: "45 languages and Chinese dialects",
            summary: "One model for 45 languages, Chinese dialects included, and tells them apart "
                + "by itself. Slower, and a large download.",
            accuracy: 3, speed: 1
        ),
        "oruk-fourier-2b": .init(
            title: "English dictation on this device",
            summary: "A large English model for local dictation. Oruk permits dictating work documents in vocaphone.",
            accuracy: unrated, speed: unrated
        ),
        "canary-180m-flash": .init(
            title: "English, German, Spanish, French",
            summary: "Accurate in four languages, and can translate between them.",
            accuracy: 3, speed: 3
        ),
        "giga-am-v4-ru": .init(
            title: "Russian",
            summary: "Made for Russian, with punctuation. Far more accurate than the general models.",
            accuracy: 4, speed: 3
        ),
        "indic-conformer-hi": .init(
            title: "Most accurate Hindi",
            summary: "Made for Hindi, and far more accurate than the general models. "
                + "Writes no punctuation. A large download.",
            accuracy: 4, speed: 3
        ),
        "kanaria-ja": .init(
            title: "Japanese",
            summary: "Made for Japanese: accurate and fast, in a mid-sized download.",
            accuracy: 4, speed: 4
        ),
        "haas-ja-v1.5": .init(
            title: "Most accurate Japanese",
            summary: "Made for Japanese, with the best punctuation. A large download.",
            accuracy: 4, speed: 3
        ),
        "zipformer-ko": .init(
            title: "Small Korean",
            summary: "Made for Korean, in a small download.",
            accuracy: 3, speed: 4
        ),
        "zipformer-vi": .init(
            title: "Vietnamese",
            summary: "Made for Vietnamese: very accurate, in a small download.",
            accuracy: 4, speed: 4
        ),
        "tinyasr-en-es-it-pt": .init(
            title: "Small English, Spanish, Italian, Portuguese",
            summary: "Four languages in the smallest download here, and tells them apart after every pause. "
                + "A few more mistakes than the larger models.",
            accuracy: 2, speed: 4
        ),
        "tinyasr-lt-lv": .init(
            title: "Small Lithuanian, Latvian",
            summary: "Made for Lithuanian and Latvian, and tells them apart after every pause: accurate, in a very small download.",
            accuracy: 4, speed: 4
        ),
        "tinyasr-pl-cs-sk": .init(
            title: "Small Polish, Czech, Slovak",
            summary: "Made for Polish, Czech and Slovak, and tells them apart after every pause: accurate, in a very small download.",
            accuracy: 4, speed: 4
        ),
        "tinyasr-hu-fi-et": .init(
            title: "Small Hungarian, Finnish, Estonian",
            summary: "Made for Hungarian, Finnish and Estonian, and tells them apart after every pause: accurate, in a very small download.",
            accuracy: 4, speed: 4
        ),
        "tinyasr-bg-sr-hr-sl": .init(
            title: "Small Bulgarian, Serbian, Croatian, Slovenian",
            summary: "Made for Bulgarian, Serbian, Croatian and Slovenian, and tells them apart after every pause: accurate, in a very small download. Writes Serbian in Cyrillic, which Settings can turn into Latin letters.",
            accuracy: 4, speed: 4
        ),
        "tinyasr-ro": .init(
            title: "Small Romanian",
            summary: "Made for Romanian, in a very small download.",
            accuracy: 3, speed: 4
        ),
        "tinyasr-el": .init(
            title: "Small Greek",
            summary: "Made for Greek, in a very small download.",
            accuracy: 3, speed: 4
        ),
        "tinyasr-nl-sv-no-da": .init(
            title: "Small Dutch, Swedish, Norwegian, Danish",
            summary: "Made for Dutch, Swedish, Norwegian and Danish, and tells them apart after every pause, in a very small download.",
            accuracy: 3, speed: 4
        ),
        "tinyasr-en-ru-uk": .init(
            title: "Small English, Russian, Ukrainian",
            summary: "Made for English, Russian and Ukrainian, and tells them apart after every pause, in a very small download. Less accurate than the larger models.",
            accuracy: 2, speed: 4
        ),
        "tinyasr-fr-de": .init(
            title: "Small French, German",
            summary: "Made for French and German, and tells them apart after every pause, in a very small download. Less accurate than the larger models.",
            accuracy: 2, speed: 4
        ),
        "tinyasr-tr": .init(
            title: "Small Turkish",
            summary: "Made for Turkish, in a very small download.",
            accuracy: 3, speed: 4
        ),
        "tinyasr-ar": .init(
            title: "Small Arabic",
            summary: "Made for Arabic, in a very small download.",
            accuracy: 3, speed: 4
        ),
        "tinyasr-fa": .init(
            title: "Small Persian",
            summary: "Made for Persian, in a very small download.",
            accuracy: 3, speed: 4
        ),
        "tinyasr-he": .init(
            title: "Small Hebrew",
            summary: "Made for Hebrew, in a very small download. Expect more mistakes than in most other languages.",
            accuracy: 2, speed: 4
        ),
        "tinyasr-hi-mr-ur": .init(
            title: "Small Hindi, Marathi, Urdu",
            summary: "Made for Hindi, Marathi and Urdu, and tells them apart after every pause, in a very small download. Expect more mistakes than in most other languages.",
            accuracy: 2, speed: 4
        ),
        "tinyasr-bn": .init(
            title: "Small Bengali",
            summary: "Made for Bengali, in a very small download.",
            accuracy: 3, speed: 4
        ),
        "tinyasr-gu-pa": .init(
            title: "Small Gujarati, Punjabi",
            summary: "Made for Gujarati and Punjabi, and tells them apart after every pause, in a very small download. Expect more mistakes than in most other languages.",
            accuracy: 2, speed: 4
        ),
        "tinyasr-ta-te-kn-ml": .init(
            title: "Small Tamil, Telugu, Kannada, Malayalam",
            summary: "Made for Tamil, Telugu, Kannada and Malayalam, and tells them apart after every pause, in a very small download. Expect more mistakes than in most other languages.",
            accuracy: 2, speed: 4
        ),
        "tinyasr-id-ms": .init(
            title: "Small Indonesian, Malay",
            summary: "Made for Indonesian and Malay, and tells them apart after every pause, in a very small download.",
            accuracy: 3, speed: 4
        ),
        "tinyasr-th": .init(
            title: "Small Thai",
            summary: "Made for Thai: accurate, in a very small download.",
            accuracy: 4, speed: 4
        ),
        "tinyasr-vi": .init(
            title: "Small Vietnamese",
            summary: "Made for Vietnamese, in a very small download.",
            accuracy: 3, speed: 4
        ),
        "tinyasr-ko": .init(
            title: "Accurate small Korean",
            summary: "Made for Korean: accurate, in a very small download.",
            accuracy: 3, speed: 4
        ),
        "tinyasr-ja": .init(
            title: "Small Japanese",
            summary: "Made for Japanese, in a very small download. Less accurate than the larger models.",
            accuracy: 2, speed: 4
        ),
        "tinyasr-zh": .init(
            title: "Small Mandarin Chinese",
            summary: "Made for Mandarin Chinese, in a very small download. Less accurate than the larger models.",
            accuracy: 2, speed: 4
        ),
        "tinyasr-yue": .init(
            title: "Small Cantonese",
            summary: "Made for Cantonese, in a very small download. Less accurate than the larger models.",
            accuracy: 2, speed: 4
        ),
    ]

    /// Falls back to the upstream facts, so a row can never render blank.
    static func of(_ model: LocalModelDescriptor) -> ModelPlainLanguage {
        byID[model.id] ?? ModelPlainLanguage(
            title: model.displayName,
            summary: model.languages,
            accuracy: 2,
            speed: 2
        )
    }

    /// "Accuracy 4 of 4, speed 3 of 4", for VoiceOver.
    var accessibilityRatings: String {
        "Accuracy \(accuracy) of \(Self.maximumRating), speed \(speed) of \(Self.maximumRating)"
    }
}

extension LocalModelDescriptor {
    var plain: ModelPlainLanguage { ModelPlainLanguage.of(self) }

    /// The upstream name with the maker, for the small print under `plain.title`.
    var technicalName: String { "\(displayName) · \(maker.displayName)" }
}
