import Foundation
import Testing
import UIKit

/// `assets/dictation/insertion_fit.json`, which InsertionFitFixtureTest.kt reads
/// too, so both apps fit a dictation to its sentence the same way.
struct InsertionFitFixtureTests {
    nonisolated(unsafe) static let document: [String: Any] = try! JSONSerialization.jsonObject(
        with: Data(contentsOf: DictationCapitalsFixtureTests.root.appendingPathComponent("insertion_fit.json"))
    ) as! [String: Any]

    @Test func everydayWordsMatchTheFixture() {
        let words = Set(Self.document["everydayWords"] as! [String])
        #expect(!words.isEmpty)
        #expect(InsertionFit.everydayWords == words)
    }

    @Test func fit() {
        let cases = Self.document["fit"] as! [[String: Any]]
        #expect(!cases.isEmpty)
        for c in cases {
            // An iOS keyboard is never shown a field's placeholder as its text.
            if c["hint"] != nil { continue }
            let name = c["name"] as! String
            let style = InsertionFit.Style(
                capitalizes: c["capitalizes"] as? Bool ?? true,
                english: c["english"] as? Bool ?? true,
                protected: c["protected"] as? [String] ?? []
            )
            let fitted = InsertionFit.fit(
                c["text"] as! String,
                before: c["before"] as? String,
                after: c["after"] as? String,
                field: InsertionFit.Field(rawValue: c["field"] as? String ?? "multiLine")!,
                style: style
            )
            #expect(fitted == c["expected"] as! String, "\(name)")
        }
    }

    // MARK: - Through the insertion the keyboard makes

    private let english = InsertionFit.Style(capitalizes: true, english: true)

    @Test func insertionFitsAndSpacesTogether() {
        let middle = TextInsertion.prepare("That works.", before: "I think", after: "", fit: english)
        #expect(middle.text == " that works.")
        let continued = TextInsertion.prepare("We should ship.", before: "I think ", after: "the plan", fit: english)
        #expect(continued.text == "we should ship ")
        let start = TextInsertion.prepare("That works.", before: "Done.", after: "", fit: english)
        #expect(start.text == " That works.")
    }

    @Test func withoutAFitOnlyTheSpacingChanges() {
        let prepared = TextInsertion.prepare("That works.", before: "I think ", after: "the plan")
        #expect(prepared.text == "That works. ")
    }

    @Test func aCursorInsideAWordFitsAfterTheWord() {
        // "I thi|nk" — the transcript goes after "think", so it continues it.
        let prepared = TextInsertion.prepare("That works.", before: "I thi", after: "nk", fit: english)
        #expect(prepared.cursorAdvance == 2)
        #expect(prepared.text == " that works.")
    }

    @Test func aOneLineFieldGetsOneLine() {
        let prepared = TextInsertion.prepare(
            "Coffee near me.\n\nOpen now.", before: "", after: "", field: .singleLine, fit: english
        )
        #expect(prepared.text == "Coffee near me. Open now.")
    }

    @Test func rawIsNeverFitted() {
        #expect(InsertionFit.Style.dictation(style: .raw, language: "en", text: "That works", protected: []) == nil)
        let casual = InsertionFit.Style.dictation(style: .casual, language: "en", text: "That works", protected: [])
        #expect(casual == InsertionFit.Style(capitalizes: true, english: true))
        let lower = InsertionFit.Style.dictation(style: .veryCasual, language: "en", text: "that works", protected: [])
        #expect(lower?.capitalizes == false)
        let german = InsertionFit.Style.dictation(style: .casual, language: "de", text: "Das geht", protected: [])
        #expect(german?.english == false)
    }

    @Test func aTranslatedRecordIsFittedInItsOutputLanguage() throws {
        var record = SessionRecord(language: "de")
        record.transcriptLanguage = "en"
        let data = try JSONEncoder().encode(record)
        let decoded = try JSONDecoder().decode(SessionRecord.self, from: data)
        #expect(decoded.transcriptLanguage == "en")
        let fit = InsertionFit.Style.dictation(
            style: .casual,
            language: decoded.transcriptLanguage ?? decoded.language,
            text: "That works fine for me.",
            protected: []
        )
        #expect(fit?.english == true)
        // Spoken and written in German: not English.
        let german = InsertionFit.Style.dictation(
            style: .casual, language: decoded.language, text: "That works fine for me.", protected: []
        )
        #expect(german?.english == false)
        // A record written before the field existed still decodes.
        var json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        json.removeValue(forKey: "transcriptLanguage")
        let older = try JSONDecoder().decode(
            SessionRecord.self, from: JSONSerialization.data(withJSONObject: json)
        )
        #expect(older.transcriptLanguage == nil)
    }

    @Test func fieldKindFromTheTextTraits() {
        #expect(InsertionFit.Field(keyboardType: .default, returnKeyType: .search) == .singleLine)
        #expect(InsertionFit.Field(keyboardType: .webSearch, returnKeyType: .default) == .singleLine)
        #expect(InsertionFit.Field(keyboardType: .URL, returnKeyType: nil) == .singleLine)
        #expect(InsertionFit.Field(keyboardType: .default, returnKeyType: .default) == .unknown)
        #expect(InsertionFit.Field(keyboardType: nil, returnKeyType: .send) == .unknown)
        #expect(InsertionFit.Field(keyboardType: nil, returnKeyType: nil) == .unknown)
    }
}
