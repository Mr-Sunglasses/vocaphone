import Foundation
import Testing

/// `assets/dictation/serbian_latin.json`, which Android's `SerbianLatinTest`
/// reads too.
struct SerbianLatinTests {
    @Test func fixtures() {
        let cases = FinishingFixtures.cases("serbian_latin.json", "convert")
        #expect(cases.count > 15)
        for c in cases {
            let text = c["text"] as! String
            let language = c["language"] as? String ?? "auto"
            #expect(SerbianLatin.apply(text, language: language) == c["expected"] as! String, "\(text) · \(language)")
        }
    }

    private func finished(
        _ text: String, on: Bool, style: WritingStyle = .formal, vocabulary: [String] = []
    ) -> String {
        DictatedTranscript.finished(
            text, style: style, language: "sr", repairSpeech: true, numbersAsDigits: false,
            spokenEmoji: false, serbianLatin: on, snippets: [], vocabulary: vocabulary, replacements: []
        )
    }

    @Test func theFunnelConvertsEveryStyleAndOnlyWhenItIsOn() {
        for style in [WritingStyle.formal, .raw] {
            #expect(finished("Добар дан, Љиљо.", on: true, style: style) == "Dobar dan, Ljiljo.")
            #expect(finished("Добар дан, Љиљо.", on: false, style: style) == "Добар дан, Љиљо.")
        }
    }

    /// "i" is "and", and "to", "sad" and "on" are English words too.
    @Test func convertedSerbianIsNeverTakenForEnglish() {
        let english: Set<String> = ["to", "i", "sad", "on", "je"]
        for (text, expected) in [
            ("То је то и то је то.", "To je to i to je to."),
            ("Сад је и он.", "Sad je i on."),
        ] {
            for upstream in [true, false] {
                let result = DictatedTranscript.finished(
                    text, style: .formal, styledUpstream: upstream, repairSpeech: true, numbersAsDigits: false,
                    spokenEmoji: false, serbianLatin: true, snippets: [], vocabulary: [], replacements: [],
                    isDictionaryWord: { english.contains($0.lowercased()) }
                )
                #expect(result == expected)
            }
        }
    }

    @Test func snippetsWordsAndReplacementsSavedInCyrillicStillMatch() {
        let result = DictatedTranscript.finished(
            "Ово је мој потпис, за ђорђе гит хаб.", style: .formal, repairSpeech: true, numbersAsDigits: false,
            spokenEmoji: false, serbianLatin: true,
            snippets: [Snippet(trigger: "мој потпис", expansion: "Ana")], vocabulary: ["Ђорђе"],
            replacements: [WordReplacement(heard: "гит хаб", written: "GitHub")]
        )
        #expect(result == "Ovo je Ana, za Đorđe GitHub.")
    }

    /// Every stage reads the model's own letters, so English beside Serbian is finished as English.
    @Test func englishBesideSerbianKeepsItsOwnRules() {
        func finished(_ text: String, style: WritingStyle = .formal, snippets: [Snippet] = []) -> String {
            DictatedTranscript.finished(
                text, style: style, language: "en", repairSpeech: true, spokenPunctuation: true,
                numbersAsDigits: false, spokenEmoji: false, serbianLatin: true, snippets: snippets,
                vocabulary: [], replacements: []
            )
        }
        #expect(
            finished("See you tomorrow comma thanks. Сутра је састанак.")
                == "See you tomorrow, thanks. Sutra je sastanak."
        )
        #expect(
            finished("Enter your PIN. Сутра је састанак.", snippets: [Snippet(trigger: "пин", expansion: "1234")])
                == "Enter your PIN. Sutra je sastanak."
        )
        #expect(finished("Ја сам. Ja sam. Ја сам.", style: .raw) == "Ja sam. Ja sam. Ja sam.")
    }

    @Test func snippetsSavedInEitherAlphabetExpandWithDigitsOnOrOff() {
        for trigger in ["мој потпис", "moj potpis"] {
            for digits in [true, false] {
                let result = DictatedTranscript.finished(
                    "Ово је мој потпис.", style: .formal, language: "sr", repairSpeech: true,
                    numbersAsDigits: digits, spokenEmoji: false, serbianLatin: true,
                    snippets: [Snippet(trigger: trigger, expansion: "Ана")], vocabulary: [], replacements: []
                )
                #expect(result == "Ovo je Ана.")
            }
        }
    }

    /// The same with digits on or off, and whatever a replacement took out.
    @Test func whatTheUserSavedDoesNotChangeWhatIsConverted() {
        for digits in [true, false] {
            func finished(_ text: String, snippets: [Snippet], replacements: [WordReplacement] = []) -> String {
                DictatedTranscript.finished(
                    text, style: .formal, repairSpeech: true, numbersAsDigits: digits, spokenEmoji: false,
                    serbianLatin: true, snippets: snippets, vocabulary: [], replacements: replacements
                )
            }
            #expect(
                finished("Зовем се Ђорђе.", snippets: [], replacements: [WordReplacement(heard: "Ђорђе", written: "George")])
                    == "Zovem se George."
            )
            #expect(
                finished("Ово је мој потпис.", snippets: [
                    Snippet(trigger: "је мој потпис", expansion: "Ana"), Snippet(trigger: "0", expansion: "nula"),
                ]) == "Ovo Ana."
            )
        }
    }

    /// The user's own words are spelled the way they write, so they meet the converted text.
    @Test func customWordsInLatinLettersAreFound() {
        #expect(finished("Зовем се ђорђе.", on: true, vocabulary: ["Đorđe"]) == "Zovem se Đorđe.")
    }
}
