import Foundation

/// Drops the stock phrases a speech model writes over a recording with no
/// speech in it ("Thank you.", "Thanks for watching!"), when nothing says the
/// recording held speech.
///
/// Whisper writes text for a large share of non-speech clips, and much of it
/// is "thank you": it learned from subtitled video, where silence is followed
/// by a sign-off. The sanitizer already removes the bracketed markers
/// (`[BLANK_AUDIO]`, `[MUSIC]`); this is the same job for the phrases that
/// look like words.
///
/// Speech the voice activity detector confirmed is never touched, so a real
/// "Thank you." or "Bye." always reaches the field. Only a transcript that is
/// *nothing but* a stock phrase counts: "Thank you, Priya." stays.
///
/// Ported from VocaMac's `HallucinationGuard`, with the same phrase lists.
/// Mirrors Android's `HallucinationGuard`; both read
/// `assets/dictation/hallucinations.json` in their tests.
enum HallucinationGuard {

    /// What the recording says about whether anyone spoke.
    enum Speech: String, Sendable, Equatable {
        /// The detector found a stretch of speech. Never touched.
        case confirmed
        /// The detector ran over the recording and found no stretch of speech,
        /// and the capture is positive evidence of silence
        /// (`SpeechActivity.isNearSilence`: a second or more, every frame
        /// under about −54 dBFS, nothing standing out from the room). A
        /// short or quiet reply the detector missed breaks that, and is
        /// never dropped.
        case unconfirmed
        /// Nothing listened (a gateway recording, a sherpa model, a whole-file
        /// decode after a lost chunk), so nothing is known either way. Never
        /// touched.
        case unchecked

        /// The voice activity detector's answer: `detectorRan` when one
        /// listened to the whole recording, `heardSpeech` when it closed at
        /// least one region of speech.
        init(detectorRan: Bool, heardSpeech: Bool) {
            self = !detectorRan ? .unchecked : heardSpeech ? .confirmed : .unconfirmed
        }
    }

    /// Whole transcripts that are, far more often than not, a model's filler
    /// for silence or noise. Lowercased, letters and spaces only.
    static let phrases: Set<String> = [
        "thank you", "thank you very much", "thank you so much", "thanks for watching",
        "thank you for watching", "thanks for watching and see you next time", "thank you for listening",
        "please subscribe", "like and subscribe", "subscribe to my channel", "see you next time",
        "you", "bye", "bye bye", "so", "the end", "music", "applause", "silence",
        "subtitles by the amara org community", "transcribed by", "i'm sorry",
    ]

    /// The same filler in other languages, keyed by ISO 639-1 code. Same
    /// normalization as `phrases`.
    static let phrasesByLanguage: [String: Set<String>] = [
        "de": [
            "vielen dank", "danke", "danke schön", "danke fürs zuschauen", "bis zum nächsten mal",
            "untertitel im auftrag des zdf", "untertitel im auftrag des zdf für funk",
            "untertitel der amara org community", "untertitelung des zdf",
        ],
        "es": [
            "gracias", "muchas gracias", "gracias por ver", "gracias por ver el video",
            "subtítulos realizados por la comunidad de amara org", "suscríbete", "hasta la próxima",
        ],
        "fr": [
            "merci", "merci beaucoup", "merci d'avoir regardé", "merci de votre attention",
            "sous-titres réalisés par la communauté d'amara org",
            "sous titres réalisés para la communauté d'amara org",
            "abonnez-vous", "à bientôt",
        ],
        "it": [
            "grazie", "grazie mille", "grazie per la visione", "grazie per l'attenzione",
            "sottotitoli creati dalla comunità amara org", "iscriviti al canale",
        ],
        "pt": [
            "obrigado", "obrigada", "muito obrigado", "obrigado por assistir",
            "legendas pela comunidade amara org", "inscreva-se",
        ],
        "nl": [
            "bedankt", "dank je wel", "bedankt voor het kijken",
            "ondertiteling door de amara org gemeenschap", "ondertiteld door de amara org gemeenschap",
        ],
        "ru": [
            "спасибо", "спасибо за просмотр", "продолжение следует", "субтитры сделал dimatorzok",
            "редактор субтитров а синецкая корректор а егорова",
        ],
        "pl": ["dziękuję", "dziękuję za uwagę", "napisy stworzone przez społeczność amara org"],
        "tr": ["teşekkürler", "teşekkür ederim", "izlediğiniz için teşekkürler"],
        "hi": ["धन्यवाद", "देखने के लिए धन्यवाद"],
        "ja": ["ご視聴ありがとうございました", "ありがとうございました", "おやすみなさい"],
        "zh": ["谢谢观看", "謝謝觀看", "谢谢", "謝謝", "字幕由amara org社区提供", "请不吝点赞 订阅 转发 打赏支持明镜与点点栏目"],
        "ko": ["시청해주셔서 감사합니다", "감사합니다", "구독과 좋아요 부탁드립니다"],
    ]

    /// The phrases to check for `language`: English and that language's, or
    /// every language's on Automatic, when nothing names one.
    static func phrases(for language: String) -> Set<String> {
        let code = language.lowercased().split(separator: "-").first.map(String.init) ?? ""
        guard !code.isEmpty, code != "auto" else {
            var all = phrases
            for (_, list) in phrasesByLanguage { all.formUnion(list) }
            return all
        }
        return phrases.union(phrasesByLanguage[code] ?? [])
    }

    /// Lowercased letters (and apostrophes and hyphens inside words), one
    /// space between words.
    static func key(_ text: String) -> String {
        let allowed = CharacterSet.letters.union(CharacterSet(charactersIn: "'-"))
        var words: [String] = []
        for piece in text.lowercased().replacingOccurrences(of: "’", with: "'")
            .components(separatedBy: allowed.inverted)
        {
            let word = piece.trimmingCharacters(in: CharacterSet(charactersIn: "'-"))
            if !word.isEmpty { words.append(word) }
        }
        return words.joined(separator: " ")
    }

    /// Whether `text` is nothing but one of the stock phrases for `language`.
    static func isStockPhrase(_ text: String, language: String = "auto") -> Bool {
        let key = key(text)
        guard !key.isEmpty else { return false }
        let candidates = phrases(for: language)
        return candidates.contains(key) || candidates.contains(key.replacingOccurrences(of: "-", with: " "))
    }

    /// `text`, or nothing when it is a stock phrase and the recording's
    /// detector heard no speech in it.
    static func filter(_ text: String, speech: Speech, language: String = "auto") -> String {
        guard speech == .unconfirmed, isStockPhrase(text, language: language) else { return text }
        return ""
    }
}
