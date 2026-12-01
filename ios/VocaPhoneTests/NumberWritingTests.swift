import Testing

/// `assets/dictation/numbers.json`, which Android's `NumberWritingTest` reads too.
struct NumberWritingTests {
    @Test func spokenNumbers() {
        let cases = FinishingFixtures.cases("numbers.json", "digits")
        #expect(cases.count > 10)
        for c in cases {
            let text = c["text"] as! String
            #expect(SpokenNumbers.digits(in: text, smallNumbersAsWords: true) == c["expected"] as! String, "\(text)")
        }
    }

    @Test func figures() {
        let cases = FinishingFixtures.cases("numbers.json", "figures")
        #expect(cases.count > 10)
        for c in cases {
            let text = c["text"] as! String
            #expect(NumberWriting.wordsForFigures(in: text) == c["expected"] as! String, "\(text)")
        }
        for c in FinishingFixtures.cases("numbers.json", "figuresLowercase") {
            let text = c["text"] as! String
            #expect(
                NumberWriting.wordsForFigures(in: text, capitalizingSentenceStarts: false) == c["expected"] as! String,
                "\(text)"
            )
        }
    }

    @Test func funnel() {
        let cases = FinishingFixtures.cases("numbers.json", "funnel")
        #expect(!cases.isEmpty)
        for c in cases {
            let text = c["text"] as! String
            let finished = DictatedTranscript.finished(
                text,
                style: WritingStyle(rawValue: c["style"] as? String ?? "formal")!,
                language: c["language"] as? String ?? "en",
                repairSpeech: true,
                numbersAsDigits: true,
                smallNumbersAsWords: true,
                spokenEmoji: false,
                snippets: Self.snippets(c),
                vocabulary: [],
                replacements: []
            )
            #expect(finished == c["expected"] as! String, "\(text)")
        }
    }

    private static func snippets(_ c: [String: Any]) -> [Snippet] {
        var snippets: [Snippet] = []
        for item in c["snippets"] as? [[String: String]] ?? [] {
            snippets.append(Snippet(trigger: item["trigger"]!, expansion: item["expansion"]!))
        }
        return snippets
    }

    /// Off, digits are what they were: every number a figure.
    @Test func offByDefault() {
        #expect(KeyboardDefaults.smallNumbersAsWords == false)
        #expect(SpokenNumbers.digits(in: "I have two ideas") == "I have 2 ideas")
        let finished = DictatedTranscript.finished(
            "we have 2 ideas", style: .formal, language: "en", repairSpeech: true,
            numbersAsDigits: true, spokenEmoji: false, snippets: [], vocabulary: [], replacements: []
        )
        #expect(finished == "We have 2 ideas.")
    }
}
