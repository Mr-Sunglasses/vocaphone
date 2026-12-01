import Testing

/// `assets/dictation/spoken_corrections.json`, which Android's
/// `SpokenCorrectionsTest` reads too.
struct SpokenCorrectionsTests {
    @Test func stage() {
        let cases = FinishingFixtures.cases("spoken_corrections.json", "resolve")
        #expect(cases.count > 30)
        for c in cases {
            let text = c["text"] as! String
            #expect(SpokenCorrections.resolve(text) == c["expected"] as! String, "\(text)")
        }
    }

    @Test func funnel() {
        let cases = FinishingFixtures.cases("spoken_corrections.json", "funnel")
        #expect(!cases.isEmpty)
        for c in cases {
            let text = c["text"] as! String
            let style = WritingStyle(rawValue: c["style"] as? String ?? "formal")!
            let finished = DictatedTranscript.finished(
                text,
                style: style,
                language: c["language"] as? String ?? "en",
                repairSpeech: true,
                numbersAsDigits: false,
                spokenEmoji: false,
                snippets: [],
                vocabulary: [],
                replacements: []
            )
            #expect(finished == c["expected"] as! String, "\(text)")
        }
    }

    /// Clean up speech off keeps every word the model heard.
    @Test func onlyWithCleanUpSpeech() {
        let finished = DictatedTranscript.finished(
            "the launch is in March, I mean April", style: .formal, language: "en", repairSpeech: false,
            numbersAsDigits: false, spokenEmoji: false, snippets: [], vocabulary: [], replacements: []
        )
        #expect(finished == "The launch is in March, I mean April.")
    }
}
