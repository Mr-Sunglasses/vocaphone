import Foundation
import Testing

/// `assets/dictation/false_stops.json`, which DictationFalseStopsFixtureTest.kt
/// reads too, so both apps join the same sentences split at a pause. Read from
/// the repository, as every file in `assets/dictation/` is.
struct DictationFalseStopsFixtureTests {
    static let assets = DictationCapitalsFixtureTests.root.deletingLastPathComponent()

    nonisolated(unsafe) static let document: [String: Any] = try! JSONSerialization.jsonObject(
        with: Data(contentsOf: DictationCapitalsFixtureTests.root.appendingPathComponent("false_stops.json"))
    ) as! [String: Any]

    /// The keyboard's English word list, as the apps load it.
    static let englishWords: Set<String> = Set(
        try! String(contentsOf: assets.appendingPathComponent("keyboard/en.txt"), encoding: .utf8)
            .split(whereSeparator: \.isNewline).map { $0.lowercased() }
    )

    /// The part-of-speech tagger both apps ship.
    static let tagger: PosTagger = try! PosTagger(
        data: Data(contentsOf: assets.appendingPathComponent("keyboard/en-pos.bin"))
    )

    static func cases(_ name: String) -> [[String: Any]] { document[name] as? [[String: Any]] ?? [] }

    static func lexicon(userWords: Set<String> = [], tagger: Bool = true) -> FalseStopRepair.Lexicon {
        FalseStopRepair.Lexicon(
            isKnownWord: { englishWords.contains($0) },
            userWords: userWords,
            tagger: { tagger ? Self.tagger : nil }
        )
    }

    @Test func repair() {
        #expect(!Self.cases("repair").isEmpty)
        for c in Self.cases("repair") {
            let text = c["text"] as! String
            let result = FalseStopRepair.repair(
                text,
                lexicon: Self.lexicon(
                    userWords: Set(c["userWords"] as? [String] ?? []),
                    tagger: c["tagger"] as? Bool ?? true
                )
            )
            #expect(result.text == c["expected"] as! String, "\(c["note"] as! String): \(text)")
            if let joined = c["joined"] as? Int {
                #expect(result.joined == joined, "\(c["note"] as! String): \(text)")
            }
        }
    }

    @Test func finished() {
        #expect(!Self.cases("finished").isEmpty)
        for c in Self.cases("finished") {
            let name = c["name"] as! String
            let expected = c["expected"] as! [String: String]
            for (styleName, output) in expected.sorted(by: { $0.key < $1.key }) {
                let finished = DictatedTranscript.finished(
                    c["raw"] as? String,
                    style: WritingStyle(rawValue: styleName)!,
                    language: c["language"] as? String ?? "en",
                    styledUpstream: c["styledUpstream"] as? Bool ?? false,
                    repairSpeech: c["repairSpeech"] as? Bool ?? true,
                    numbersAsDigits: false,
                    spokenEmoji: false,
                    snippets: [],
                    vocabulary: [],
                    replacements: [],
                    isDictionaryWord: { Self.englishWords.contains($0) },
                    pauseStopRepair: c["pauseStopRepair"] as? Bool ?? true,
                    tagger: { Self.tagger }
                )
                #expect(finished == output, "\(name) · \(styleName)")
            }
        }
    }

    /// Do no harm, as WritingCleanTextTests' 2% gate: on correctly punctuated
    /// English (`tools/grammar-eval/clean_en.jsonl`) at most 0.5% of the
    /// sentences may change, alone or followed by the next one (a real stop
    /// between two right sentences is exactly what the rules must keep).
    @Test func correctTextIsAlmostNeverChanged() {
        let lines = WritingCleanTextTests.lines("clean_en.jsonl").map { $0["input"]! }
        #expect(lines.count >= 300)
        let lexicon = Self.lexicon()
        var texts = lines
        for index in 1..<lines.count { texts.append(lines[index - 1] + " " + lines[index]) }
        var changed: [String] = []
        for text in texts where FalseStopRepair.repair(text, lexicon: lexicon).text != text {
            changed.append(text)
        }
        #expect(Double(changed.count) / Double(texts.count) <= 0.005, "\(changed)")
    }

    /// The 5 ms budget for a 500-word transcript, tagger already loaded: the
    /// correct lines of `clean_en.jsonl` until 500 words, with one passage of
    /// six pause stops (four of them joined) in the middle. The best of five
    /// runs of a Debug build, so a busy host does not fail it. A shared CI
    /// runner gets 20 ms (quality-ios.yml sets `TEST_RUNNER_CI`).
    @Test func fiveHundredWordsTakeUnderFiveMilliseconds() {
        let text = Self.fiveHundredWords()
        let lexicon = Self.lexicon()
        #expect(FalseStopRepair.repair(text, lexicon: lexicon).joined == 4)
        var best = Double.infinity
        for _ in 0..<5 {
            let start = Date()
            _ = FalseStopRepair.repair(text, lexicon: lexicon)
            best = min(best, Date().timeIntervalSince(start))
        }
        let budget = ProcessInfo.processInfo.environment["CI"] == nil ? 0.005 : 0.020
        #expect(best < budget, "best of 5: \(best * 1000) ms")
    }

    /// As `fiveHundredWords()` in DictationFalseStopsFixtureTest.kt.
    static func fiveHundredWords() -> String {
        let lines = WritingCleanTextTests.lines("clean_en.jsonl").map { $0["input"]! }
        let passage = "We can meet this week. But not today. Check the. Logs before you push. "
            + "I stayed home. Because the server was down. I was going to call her. But the line was busy. "
            + "I left the keys there. On the kitchen table. Okay. And thanks."
        var parts: [String] = []
        var words = 0
        for line in lines where words < 500 {
            parts.append(line)
            words += line.split(separator: " ").count
            if parts.count == 20 {
                parts.append(passage)
                words += passage.split(separator: " ").count
            }
        }
        return parts.joined(separator: " ")
    }
}
