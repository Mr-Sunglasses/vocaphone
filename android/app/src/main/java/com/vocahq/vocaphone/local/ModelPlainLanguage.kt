package com.vocahq.vocaphone.local

/**
 * What a model is for, in words someone with no idea what a speech model is can
 * choose between.
 *
 * The catalog's names are the upstream ones -- "Parakeet TDT 0.6B", "Canary
 * 180M Flash" -- and they are right to keep for anyone who looks the model up,
 * but on their own they say nothing about which one to download. The picker
 * leads with [title] and [summary] and keeps the upstream name as the small
 * print underneath.
 *
 * The ratings are relative to the rest of this catalog, not measurements:
 * accuracy follows the published numbers quoted beside each catalog entry,
 * speed the arm64 timings recorded there. Nothing here was benchmarked on a
 * phone. Mirrors `ModelPlainLanguage.swift`.
 */
data class ModelPlainLanguage(
    /** A few words naming the job, such as "Most accurate English". */
    val title: String,
    /** One sentence on what the model is good at and what it costs. */
    val summary: String,
    /** 1 to [MAXIMUM_RATING], how often it gets the words right here. */
    val accuracy: Int,
    /** 1 to [MAXIMUM_RATING], how quickly text appears after speaking here. */
    val speed: Int,
) {
    /** "Accuracy 4 of 4, speed 3 of 4", for TalkBack. */
    val accessibilityRatings: String
        get() = "Accuracy $accuracy of $MAXIMUM_RATING, speed $speed of $MAXIMUM_RATING"

    companion object {
        const val MAXIMUM_RATING = 4
        const val UNRATED = 0

        /**
         * Every catalog id. `ModelPlainLanguageTest` fails when a model is added
         * without an entry, so a new row cannot reach the picker unexplained.
         */
        val byId: Map<String, ModelPlainLanguage> = mapOf(
            "tiny-q8_0" to ModelPlainLanguage(
                "Tiny · most languages",
                "The smallest download that works with almost any language. Makes the most mistakes.",
                accuracy = 1, speed = 4,
            ),
            "base-q8_0" to ModelPlainLanguage(
                "Basic · most languages",
                "Small and works with almost any language, but makes more mistakes.",
                accuracy = 1, speed = 3,
            ),
            "small-q8_0" to ModelPlainLanguage(
                "Good · most languages",
                "Works with almost any language. Fewer mistakes than Basic, a little slower.",
                accuracy = 2, speed = 2,
            ),
            "large-v3-turbo-q8_0" to ModelPlainLanguage(
                "Best · most languages",
                "The most accurate choice for a language with no model of its own here. " +
                    "Slow, and a large download.",
                accuracy = 4, speed = 1,
            ),
            "thewhisper-large-v3-turbo-q8_0" to ModelPlainLanguage(
                "Best · most languages, retrained",
                "Whisper Turbo retrained by TheStage AI for fewer mistakes, " +
                    "especially in English and Hindi. Slow, and a large download.",
                accuracy = 4, speed = 1,
            ),
            "omnilingual-300m-ctc" to ModelPlainLanguage(
                "Hundreds of languages",
                "Understands far more languages than anything else here, including rare ones. " +
                    "Less accurate in common languages.",
                accuracy = 2, speed = 2,
            ),
            "parakeet-tdt-ctc-110m-en" to ModelPlainLanguage(
                "Small English",
                "Accurate, fast English with punctuation, in a small download.",
                accuracy = 3, speed = 4,
            ),
            "parakeet-unified-0.6b-en" to ModelPlainLanguage(
                "Most accurate English",
                "The most accurate English model here, and writes numbers as digits. " +
                    "A large download.",
                accuracy = 4, speed = 3,
            ),
            "parakeet-tdt-0.6b-ultra" to ModelPlainLanguage(
                "European languages",
                "Very accurate in 25 European languages, English included, " +
                    "and tells them apart by itself.",
                accuracy = 4, speed = 3,
            ),
            "sense-voice" to ModelPlainLanguage(
                "Chinese, Japanese and Korean",
                "Mandarin, Cantonese, Japanese, Korean and English in one fast model.",
                accuracy = 3, speed = 4,
            ),
            "rumble-2-flash" to ModelPlainLanguage(
                "45 languages and Chinese dialects",
                "One model for 45 languages, Chinese dialects included, and tells them apart " +
                    "by itself. Slower, and a large download.",
                accuracy = 3, speed = 1,
            ),
            "oruk-fourier-2b" to ModelPlainLanguage(
                "English dictation on this device",
                "A large English model for local dictation. Oruk permits dictating work documents in vocaphone.",
                accuracy = UNRATED, speed = UNRATED,
            ),
            "canary-180m-flash" to ModelPlainLanguage(
                "English, German, Spanish, French",
                "Accurate in four languages, and can translate between them.",
                accuracy = 3, speed = 3,
            ),
            "giga-am-v4-ru" to ModelPlainLanguage(
                "Russian",
                "Made for Russian, with punctuation. Far more accurate than the general models.",
                accuracy = 4, speed = 3,
            ),
            "indic-conformer-hi" to ModelPlainLanguage(
                "Most accurate Hindi",
                "Made for Hindi, and far more accurate than the general models. " +
                    "Writes no punctuation. A large download.",
                accuracy = 4, speed = 3,
            ),
            "kanaria-ja" to ModelPlainLanguage(
                "Japanese",
                "Made for Japanese: accurate and fast, in a mid-sized download.",
                accuracy = 4, speed = 4,
            ),
            "haas-ja-v1.5" to ModelPlainLanguage(
                "Most accurate Japanese",
                "Made for Japanese, with the best punctuation. A large download.",
                accuracy = 4, speed = 3,
            ),
            "zipformer-ko" to ModelPlainLanguage(
                "Small Korean",
                "Made for Korean, in a small download.",
                accuracy = 3, speed = 4,
            ),
            "zipformer-vi" to ModelPlainLanguage(
                "Vietnamese",
                "Made for Vietnamese: very accurate, in a small download.",
                accuracy = 4, speed = 4,
            ),
            "tinyasr-en-es-it-pt" to ModelPlainLanguage(
                "Small English, Spanish, Italian, Portuguese",
                "Four languages in the smallest download here, and tells them apart after every pause. " +
                    "A few more mistakes than the larger models.",
                accuracy = 2, speed = 4,
            ),
            "tinyasr-lt-lv" to ModelPlainLanguage(
                "Small Lithuanian, Latvian",
                "Made for Lithuanian and Latvian, and tells them apart after every pause: accurate, in a very small download.",
                accuracy = 4, speed = 4,
            ),
            "tinyasr-pl-cs-sk" to ModelPlainLanguage(
                "Small Polish, Czech, Slovak",
                "Made for Polish, Czech and Slovak, and tells them apart after every pause: accurate, in a very small download.",
                accuracy = 4, speed = 4,
            ),
            "tinyasr-hu-fi-et" to ModelPlainLanguage(
                "Small Hungarian, Finnish, Estonian",
                "Made for Hungarian, Finnish and Estonian, and tells them apart after every pause: accurate, in a very small download.",
                accuracy = 4, speed = 4,
            ),
            "tinyasr-bg-sr-hr-sl" to ModelPlainLanguage(
                "Small Bulgarian, Serbian, Croatian, Slovenian",
                "Made for Bulgarian, Serbian, Croatian and Slovenian, and tells them apart after every pause: accurate, in a very small download. Writes Serbian in Cyrillic, which Settings can turn into Latin letters.",
                accuracy = 4, speed = 4,
            ),
            "tinyasr-ro" to ModelPlainLanguage(
                "Small Romanian",
                "Made for Romanian, in a very small download.",
                accuracy = 3, speed = 4,
            ),
            "tinyasr-el" to ModelPlainLanguage(
                "Small Greek",
                "Made for Greek, in a very small download.",
                accuracy = 3, speed = 4,
            ),
            "tinyasr-nl-sv-no-da" to ModelPlainLanguage(
                "Small Dutch, Swedish, Norwegian, Danish",
                "Made for Dutch, Swedish, Norwegian and Danish, and tells them apart after every pause, in a very small download.",
                accuracy = 3, speed = 4,
            ),
            "tinyasr-en-ru-uk" to ModelPlainLanguage(
                "Small English, Russian, Ukrainian",
                "Made for English, Russian and Ukrainian, and tells them apart after every pause, in a very small download. Less accurate than the larger models.",
                accuracy = 2, speed = 4,
            ),
            "tinyasr-fr-de" to ModelPlainLanguage(
                "Small French, German",
                "Made for French and German, and tells them apart after every pause, in a very small download. Less accurate than the larger models.",
                accuracy = 2, speed = 4,
            ),
            "tinyasr-tr" to ModelPlainLanguage(
                "Small Turkish",
                "Made for Turkish, in a very small download.",
                accuracy = 3, speed = 4,
            ),
            "tinyasr-ar" to ModelPlainLanguage(
                "Small Arabic",
                "Made for Arabic, in a very small download.",
                accuracy = 3, speed = 4,
            ),
            "tinyasr-fa" to ModelPlainLanguage(
                "Small Persian",
                "Made for Persian, in a very small download.",
                accuracy = 3, speed = 4,
            ),
            "tinyasr-he" to ModelPlainLanguage(
                "Small Hebrew",
                "Made for Hebrew, in a very small download. Expect more mistakes than in most other languages.",
                accuracy = 2, speed = 4,
            ),
            "tinyasr-hi-mr-ur" to ModelPlainLanguage(
                "Small Hindi, Marathi, Urdu",
                "Made for Hindi, Marathi and Urdu, and tells them apart after every pause, in a very small download. Expect more mistakes than in most other languages.",
                accuracy = 2, speed = 4,
            ),
            "tinyasr-bn" to ModelPlainLanguage(
                "Small Bengali",
                "Made for Bengali, in a very small download.",
                accuracy = 3, speed = 4,
            ),
            "tinyasr-gu-pa" to ModelPlainLanguage(
                "Small Gujarati, Punjabi",
                "Made for Gujarati and Punjabi, and tells them apart after every pause, in a very small download. Expect more mistakes than in most other languages.",
                accuracy = 2, speed = 4,
            ),
            "tinyasr-ta-te-kn-ml" to ModelPlainLanguage(
                "Small Tamil, Telugu, Kannada, Malayalam",
                "Made for Tamil, Telugu, Kannada and Malayalam, and tells them apart after every pause, in a very small download. Expect more mistakes than in most other languages.",
                accuracy = 2, speed = 4,
            ),
            "tinyasr-id-ms" to ModelPlainLanguage(
                "Small Indonesian, Malay",
                "Made for Indonesian and Malay, and tells them apart after every pause, in a very small download.",
                accuracy = 3, speed = 4,
            ),
            "tinyasr-th" to ModelPlainLanguage(
                "Small Thai",
                "Made for Thai: accurate, in a very small download.",
                accuracy = 4, speed = 4,
            ),
            "tinyasr-vi" to ModelPlainLanguage(
                "Small Vietnamese",
                "Made for Vietnamese, in a very small download.",
                accuracy = 3, speed = 4,
            ),
            "tinyasr-ko" to ModelPlainLanguage(
                "Accurate small Korean",
                "Made for Korean: accurate, in a very small download.",
                accuracy = 3, speed = 4,
            ),
            "tinyasr-ja" to ModelPlainLanguage(
                "Small Japanese",
                "Made for Japanese, in a very small download. Less accurate than the larger models.",
                accuracy = 2, speed = 4,
            ),
            "tinyasr-zh" to ModelPlainLanguage(
                "Small Mandarin Chinese",
                "Made for Mandarin Chinese, in a very small download. Less accurate than the larger models.",
                accuracy = 2, speed = 4,
            ),
            "tinyasr-yue" to ModelPlainLanguage(
                "Small Cantonese",
                "Made for Cantonese, in a very small download. Less accurate than the larger models.",
                accuracy = 2, speed = 4,
            ),
        )

        /** Falls back to the upstream facts, so a row can never render blank. */
        fun of(model: LocalModelDescriptor): ModelPlainLanguage =
            byId[model.id] ?: ModelPlainLanguage(
                title = model.displayName,
                summary = model.languages,
                accuracy = 2,
                speed = 2,
            )
    }
}

val LocalModelDescriptor.plain: ModelPlainLanguage get() = ModelPlainLanguage.of(this)
