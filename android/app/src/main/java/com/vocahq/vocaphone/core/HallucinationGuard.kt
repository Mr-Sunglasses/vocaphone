package com.vocahq.vocaphone.core

/**
 * Drops the stock phrases a speech model writes over a recording with no
 * speech in it ("Thank you.", "Thanks for watching!"), when nothing says the
 * recording held speech.
 *
 * Whisper writes text for a large share of non-speech clips, and much of it is
 * "thank you": it learned from subtitled video, where silence is followed by a
 * sign-off. The sanitizer already removes the bracketed markers
 * (`[BLANK_AUDIO]`, `[MUSIC]`); this is the same job for the phrases that look
 * like words.
 *
 * A recording that held speech is never touched, so a real "Thank you." or
 * "Bye." always reaches the field. Only a transcript that is *nothing but* a
 * stock phrase counts: "Thank you, Priya." stays.
 *
 * Android applies it as iOS does: only to on-device Whisper dictations that
 * Silero VAD listened to (Transcribe while recording), and only on positive
 * evidence of silence -- the detector closed no region of speech *and* the
 * capture is near silence throughout (`SpeechActivity.isNearSilence`). The
 * input level alone cannot tell a quiet "Thank you" from a silent room (the
 * recogniser lifts quiet speech up to eightfold), so every other route passes
 * `UNCHECKED` and nothing is dropped.
 * Ported from VocaMac's `HallucinationGuard`, with the same phrase lists. Mirrors `HallucinationGuard.swift`; both read
 * `assets/dictation/hallucinations.json` in their tests.
 */
object HallucinationGuard {

    /** What the recording says about whether anyone spoke. */
    enum class Speech {
        /** The detector found a stretch of speech. Never touched. */
        CONFIRMED,

        /** The detector found no speech, and nothing stood out from the room's floor. */
        UNCONFIRMED,

        /** Nothing listened, so nothing is known either way. Never touched. */
        UNCHECKED,
        ;

        companion object {
            /**
             * [detectorRan] when a detector listened to the whole recording,
             * [heardSpeech] when it closed at least one region of speech or the
             * capture was not near silence.
             */
            fun of(detectorRan: Boolean, heardSpeech: Boolean): Speech = when {
                !detectorRan -> UNCHECKED
                heardSpeech -> CONFIRMED
                else -> UNCONFIRMED
            }
        }
    }

    /** Whole transcripts that are, far more often than not, a model's filler for silence or noise. */
    val PHRASES: Set<String> = setOf(
        "thank you", "thank you very much", "thank you so much", "thanks for watching",
        "thank you for watching", "thanks for watching and see you next time", "thank you for listening",
        "please subscribe", "like and subscribe", "subscribe to my channel", "see you next time",
        "you", "bye", "bye bye", "so", "the end", "music", "applause", "silence",
        "subtitles by the amara org community", "transcribed by", "i'm sorry",
    )

    /** The same filler in other languages, keyed by ISO 639-1 code. Same normalization as [PHRASES]. */
    val PHRASES_BY_LANGUAGE: Map<String, Set<String>> = mapOf(
        "de" to setOf(
            "vielen dank", "danke", "danke schön", "danke fürs zuschauen", "bis zum nächsten mal",
            "untertitel im auftrag des zdf", "untertitel im auftrag des zdf für funk",
            "untertitel der amara org community", "untertitelung des zdf",
        ),
        "es" to setOf(
            "gracias", "muchas gracias", "gracias por ver", "gracias por ver el video",
            "subtítulos realizados por la comunidad de amara org", "suscríbete", "hasta la próxima",
        ),
        "fr" to setOf(
            "merci", "merci beaucoup", "merci d'avoir regardé", "merci de votre attention",
            "sous-titres réalisés par la communauté d'amara org",
            "sous titres réalisés para la communauté d'amara org",
            "abonnez-vous", "à bientôt",
        ),
        "it" to setOf(
            "grazie", "grazie mille", "grazie per la visione", "grazie per l'attenzione",
            "sottotitoli creati dalla comunità amara org", "iscriviti al canale",
        ),
        "pt" to setOf(
            "obrigado", "obrigada", "muito obrigado", "obrigado por assistir",
            "legendas pela comunidade amara org", "inscreva-se",
        ),
        "nl" to setOf(
            "bedankt", "dank je wel", "bedankt voor het kijken",
            "ondertiteling door de amara org gemeenschap", "ondertiteld door de amara org gemeenschap",
        ),
        "ru" to setOf(
            "спасибо", "спасибо за просмотр", "продолжение следует", "субтитры сделал dimatorzok",
            "редактор субтитров а синецкая корректор а егорова",
        ),
        "pl" to setOf("dziękuję", "dziękuję za uwagę", "napisy stworzone przez społeczność amara org"),
        "tr" to setOf("teşekkürler", "teşekkür ederim", "izlediğiniz için teşekkürler"),
        "hi" to setOf("धन्यवाद", "देखने के लिए धन्यवाद"),
        "ja" to setOf("ご視聴ありがとうございました", "ありがとうございました", "おやすみなさい"),
        "zh" to setOf(
            "谢谢观看", "謝謝觀看", "谢谢", "謝謝", "字幕由amara org社区提供", "请不吝点赞 订阅 转发 打赏支持明镜与点点栏目",
        ),
        "ko" to setOf("시청해주셔서 감사합니다", "감사합니다", "구독과 좋아요 부탁드립니다"),
    )

    private val ALL_PHRASES: Set<String> = PHRASES_BY_LANGUAGE.values.fold(PHRASES) { all, list -> all + list }

    /** The phrases to check for [language]: English and that language's, or every language's on Automatic. */
    fun phrasesFor(language: String): Set<String> {
        val code = language.lowercase().substringBefore('-')
        if (code.isEmpty() || code == "auto") return ALL_PHRASES
        return PHRASES + (PHRASES_BY_LANGUAGE[code] ?: emptySet())
    }

    /** Lowercased letters (and apostrophes and hyphens inside words), one space between words. */
    fun key(text: String): String {
        val lowered = text.lowercase().replace('’', '\'')
        val words = ArrayList<String>()
        val current = StringBuilder()
        fun flush() {
            val word = current.toString().trim('\'', '-')
            if (word.isNotEmpty()) words += word
            current.setLength(0)
        }
        var index = 0
        while (index < lowered.length) {
            val codePoint = lowered.codePointAt(index)
            if (isLetter(codePoint) || codePoint == '\''.code || codePoint == '-'.code) {
                current.appendCodePoint(codePoint)
            } else {
                flush()
            }
            index += Character.charCount(codePoint)
        }
        flush()
        return words.joinToString(" ")
    }

    /** As Foundation's `CharacterSet.letters`: Unicode categories L and M, so Devanagari's marks stay in the word. */
    private fun isLetter(codePoint: Int): Boolean = when (Character.getType(codePoint).toByte()) {
        Character.UPPERCASE_LETTER, Character.LOWERCASE_LETTER, Character.TITLECASE_LETTER,
        Character.MODIFIER_LETTER, Character.OTHER_LETTER,
        Character.NON_SPACING_MARK, Character.ENCLOSING_MARK, Character.COMBINING_SPACING_MARK,
        -> true
        else -> false
    }

    /** Whether [text] is nothing but one of the stock phrases for [language]. */
    fun isStockPhrase(text: String, language: String = "auto"): Boolean {
        val key = key(text)
        if (key.isEmpty()) return false
        val candidates = phrasesFor(language)
        return key in candidates || key.replace('-', ' ') in candidates
    }

    /** [text], or nothing when it is a stock phrase and the recording held no speech. */
    fun filter(text: String, speech: Speech, language: String = "auto"): String =
        if (speech == Speech.UNCONFIRMED && isStockPhrase(text, language)) "" else text
}
