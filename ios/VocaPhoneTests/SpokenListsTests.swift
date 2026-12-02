import Testing

/// `assets/dictation/spoken_lists.json`, which Android's `SpokenListsTest`
/// reads too.
struct SpokenListsTests {
    @Test func stage() {
        let cases = FinishingFixtures.cases("spoken_lists.json", "apply")
        #expect(cases.count > 20)
        for c in cases {
            let text = c["text"] as! String
            #expect(SpokenLists.format(text) == c["expected"] as! String, "\(text)")
        }
    }

    /// Ordinary speech that only looks like a list or a command.
    @Test func leavesOrdinarySpeechAlone() {
        let texts = FinishingFixtures.strings("spoken_lists.json", "unchanged")
        #expect(texts.count > 30)
        for text in texts {
            #expect(SpokenLists.format(text) == text, "\(text)")
        }
    }

    @Test func funnel() {
        let cases = FinishingFixtures.cases("spoken_lists.json", "funnel")
        #expect(!cases.isEmpty)
        for c in cases {
            let text = c["text"] as! String
            let finished = finish(
                text, style: c["style"] as? String ?? "formal", language: c["language"] as? String ?? "en", lists: true,
                punctuation: c["spokenPunctuation"] as? Bool ?? false
            )
            #expect(finished == c["expected"] as! String, "\(text)")
        }
    }

    @Test func funnelLeavesOrdinarySpeechAsTheSettingOffDoes() {
        for text in FinishingFixtures.strings("spoken_lists.json", "funnelUnchanged") {
            #expect(
                finish(text, style: "formal", language: "en", lists: true)
                    == finish(text, style: "formal", language: "en", lists: false),
                "\(text)"
            )
        }
    }

    @Test func offByDefault() {
        #expect(KeyboardDefaults.spokenLists == false)
        let finished = DictatedTranscript.finished(
            "first buy milk second call mom", style: .formal, language: "en", repairSpeech: true,
            numbersAsDigits: false, spokenEmoji: false, snippets: [], vocabulary: [], replacements: []
        )
        #expect(finished == "First buy milk second call mom.")
    }

    /// A gateway has styled the text already; the list is still laid out.
    /// The keyboard's own gateway route finishes through this funnel too.
    @Test func gatewayText() {
        let finished = DictatedTranscript.finished(
            "First, buy milk. Second, call mom.", style: .formal, language: "en", styledUpstream: true,
            repairSpeech: true, spokenLists: true, numbersAsDigits: false, spokenEmoji: false,
            snippets: [], vocabulary: [], replacements: []
        )
        #expect(finished == "1. Buy milk\n2. Call mom")
    }

    @Test func withSpokenPunctuation() {
        let finished = DictatedTranscript.finished(
            "groceries colon first milk second eggs", style: .formal, language: "en", repairSpeech: true,
            spokenPunctuation: true, spokenLists: true, numbersAsDigits: false, spokenEmoji: false,
            snippets: [], vocabulary: [], replacements: []
        )
        #expect(finished == "Groceries:\n1. Milk\n2. Eggs")
    }

    /// Numbers in an item are written as digits; the markers are not read as figures.
    @Test func withDigits() {
        let finished = DictatedTranscript.finished(
            "first buy six eggs second call at five pm", style: .formal, language: "en", repairSpeech: true,
            spokenLists: true, numbersAsDigits: true, spokenEmoji: false,
            snippets: [], vocabulary: [], replacements: []
        )
        #expect(finished == "1. Buy 6 eggs\n2. Call at 5 pm")
    }

    /// An item's capital comes before the user's vocabulary, so a saved spelling wins.
    @Test(arguments: [false, true]) func keepsSavedSpellings(styledUpstream: Bool) {
        let finished = DictatedTranscript.finished(
            "first iphone second ebay", style: .formal, language: "en", styledUpstream: styledUpstream,
            repairSpeech: true, spokenLists: true, numbersAsDigits: false, spokenEmoji: false,
            snippets: [], vocabulary: ["iPhone", "eBay"], replacements: []
        )
        #expect(finished == "1. iPhone\n2. eBay")
    }

    private func finish(
        _ text: String, style: String, language: String, lists: Bool, punctuation: Bool = false
    ) -> String {
        DictatedTranscript.finished(
            text, style: WritingStyle(rawValue: style)!, language: language, repairSpeech: true,
            spokenPunctuation: punctuation, spokenLists: lists, numbersAsDigits: false, spokenEmoji: false,
            snippets: [], vocabulary: [], replacements: []
        )
    }
}
