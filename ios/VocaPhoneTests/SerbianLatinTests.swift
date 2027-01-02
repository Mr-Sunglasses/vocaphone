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

    /// The user's own words are spelled the way they write, so they meet the converted text.
    @Test func customWordsInLatinLettersAreFound() {
        #expect(finished("Зовем се ђорђе.", on: true, vocabulary: ["Đorđe"]) == "Zovem se Đorđe.")
    }
}
