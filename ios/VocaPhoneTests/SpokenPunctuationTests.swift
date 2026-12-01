import Foundation
import Testing

/// `assets/dictation/spoken_punctuation.json`, which Android's
/// `SpokenPunctuationTest` reads too.
struct SpokenPunctuationTests {
    @Test func stage() {
        let cases = FinishingFixtures.cases("spoken_punctuation.json", "apply")
        #expect(cases.count > 40)
        for c in cases {
            let text = c["text"] as! String
            #expect(SpokenPunctuation.apply(text) == c["expected"] as! String, "\(text)")
        }
    }

    /// A named stop survives the join of a sentence split at a pause, with
    /// the word list and tagger the app loads.
    @Test func pauseStops() {
        let cases = FinishingFixtures.cases("spoken_punctuation.json", "pauseStops")
        #expect(!cases.isEmpty)
        for c in cases {
            let text = c["text"] as! String
            let finished = DictatedTranscript.finished(
                text, style: .formal, language: "en", repairSpeech: true, spokenPunctuation: true,
                numbersAsDigits: false, spokenEmoji: false, snippets: [], vocabulary: [], replacements: [],
                isDictionaryWord: { DictationFalseStopsFixtureTests.englishWords.contains($0) },
                pauseStopRepair: true,
                tagger: { DictationFalseStopsFixtureTests.tagger }
            )
            #expect(finished == c["expected"] as! String, "\(text)")
        }
    }

    @Test func funnel() {
        let cases = FinishingFixtures.cases("spoken_punctuation.json", "funnel")
        #expect(!cases.isEmpty)
        for c in cases {
            let text = c["text"] as! String
            let style = WritingStyle(rawValue: Self.style(c["style"] as! String))!
            let finished = DictatedTranscript.finished(
                text,
                style: style,
                language: c["language"] as? String ?? "en",
                repairSpeech: true,
                spokenPunctuation: true,
                numbersAsDigits: false,
                spokenEmoji: false,
                snippets: [],
                vocabulary: [],
                replacements: []
            )
            #expect(finished == c["expected"] as! String, "\(text) · \(style)")
        }
    }

    /// A dictated break at either end reaches the field; ordinary trimming
    /// of a transcript is unchanged without the setting.
    @Test func insertion() {
        let cases = FinishingFixtures.cases("spoken_punctuation.json", "insertion")
        #expect(!cases.isEmpty)
        for c in cases {
            let text = c["text"] as! String
            let finished = DictatedTranscript.finished(
                text, style: .formal, language: "en", repairSpeech: true, spokenPunctuation: true,
                numbersAsDigits: false, spokenEmoji: false, snippets: [], vocabulary: [], replacements: []
            )
            let inserted = TextInsertion.prepare(
                finished, before: c["before"] as? String, after: c["after"] as? String, keepsEdgeBreaks: true
            ).text
            #expect(inserted == c["expected"] as! String, "\(text)")
        }
        #expect(TextInsertion.prepare("Hello.\n", before: "", after: "").text == "Hello.")
        // In a one-line field a break-only dictation leaves nothing to write,
        // and the keyboard then writes nothing (no insertText("") over a selection).
        #expect(TextInsertion.prepare(
            "\n\n", before: "Dear ", after: "Sam", hasSelection: true, field: .singleLine, keepsEdgeBreaks: true
        ).text.isEmpty)
    }

    /// The insertion fit and a dictated break together: after a break the
    /// text starts a new line and before one it ends its line, so neither side
    /// is fitted to the sentence around the cursor; a one-line field trims them.
    @Test func insertionWithFit() {
        let cases = FinishingFixtures.cases("spoken_punctuation.json", "insertionFit")
        #expect(!cases.isEmpty)
        let style = InsertionFit.Style(capitalizes: true, english: true)
        for c in cases {
            let text = c["text"] as! String
            let finished = DictatedTranscript.finished(
                text, style: .formal, language: "en", repairSpeech: true, spokenPunctuation: true,
                numbersAsDigits: false, spokenEmoji: false, snippets: [], vocabulary: [], replacements: []
            )
            let inserted = TextInsertion.prepare(
                finished,
                before: c["before"] as? String,
                after: c["after"] as? String,
                field: InsertionFit.Field(rawValue: c["field"] as! String)!,
                fit: style,
                keepsEdgeBreaks: true
            ).text
            #expect(inserted == c["expected"] as! String, "\(text) · \(c["field"] as! String)")
        }
    }

    /// Every spoken mark survives exactly as named, wherever it stands, in
    /// every style and with Clean up speech on or off: repair, grammar and the
    /// styles never rewrite it.
    @Test func dictatedMarksSurviveTheFunnel() throws {
        let data = try Data(contentsOf: FinishingFixtures.root.appendingPathComponent("spoken_punctuation.json"))
        let document = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        let matrix = document["matrix"] as! [String: Any]
        let word = matrix["word"] as! String
        let marks = matrix["marks"] as! [[String: String]]
        let templates = matrix["templates"] as! [[String: String]]
        let styles = matrix["styles"] as! [String]
        let repairs = matrix["repairSpeech"] as! [Bool]
        var failures: [String] = []
        var count = 0
        for mark in marks {
            for template in templates {
                for name in styles {
                    for repair in repairs {
                        let text = template["text"]!.replacingOccurrences(of: "{mark}", with: mark["name"]!)
                        let finished = DictatedTranscript.finished(
                            text, style: WritingStyle(rawValue: name)!, language: "en", repairSpeech: repair,
                            spokenPunctuation: true, numbersAsDigits: false, spokenEmoji: false, snippets: [],
                            vocabulary: [], replacements: []
                        )
                        count += 1
                        let characters = Array(finished)
                        let lowered = Array(finished.lowercased())
                        let target = Array(word)
                        var at: Int?
                        if lowered.count >= target.count {
                            for start in 0...(lowered.count - target.count) where Array(lowered[start..<(start + target.count)]) == target {
                                at = start
                                break
                            }
                        }
                        var ok = false
                        if let at, at + target.count < characters.count, String(characters[at + target.count]) == mark["mark"]! {
                            let next = at + target.count + 1
                            ok = next >= characters.count || characters[next] == " " || characters[next] == "\n"
                        }
                        if !ok { failures.append("\(text) · \(name) · repair \(repair) → \(finished.debugDescription)") }
                    }
                }
            }
        }
        #expect(count >= 280)
        #expect(failures.isEmpty, "\(failures.joined(separator: "\n"))")
    }

    /// With spoken emoji on as well, a dictated break survives the emoji
    /// stage, between two glyphs and after the last one.
    @Test func withSpokenEmoji() {
        let cases = FinishingFixtures.cases("spoken_punctuation.json", "emoji")
        #expect(!cases.isEmpty)
        for c in cases {
            let text = c["text"] as! String
            let finished = DictatedTranscript.finished(
                text, style: WritingStyle(rawValue: c["style"] as! String)!, language: "en", repairSpeech: true,
                spokenPunctuation: true, numbersAsDigits: false, spokenEmoji: true, snippets: [], vocabulary: [],
                replacements: []
            )
            #expect(finished == c["expected"] as! String, "\(text)")
        }
    }

    /// Off, the names stay words: the setting is what turns them into marks.
    @Test func offByDefault() {
        #expect(KeyboardDefaults.spokenPunctuation == false)
        let finished = DictatedTranscript.finished(
            "hi dana comma thanks", style: .formal, language: "en", repairSpeech: true,
            numbersAsDigits: false, spokenEmoji: false, snippets: [], vocabulary: [], replacements: []
        )
        #expect(finished == "Hi dana comma thanks.")
    }

    /// The fixtures name styles as Kotlin does; Swift's raw values differ for one.
    private static func style(_ name: String) -> String {
        name == "veryCasual" ? WritingStyle.veryCasual.rawValue : name
    }
}
