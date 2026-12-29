import Foundation
import Testing

/// The emoji page's list, read from the file both keyboards share.
struct EmojiCatalogTests {
    static let file = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("assets/keyboard/emoji/catalog.tsv")

    private static let sample = EmojiCatalog(tsv: """
    👍\tpeople\tthumbs up
    👍🏻\tpeople\tthumbs up light
    👍🏼\tpeople\tthumbs up medium-light
    👍🏽\tpeople\tthumbs up medium
    👍🏾\tpeople\tthumbs up medium-dark
    👍🏿\tpeople\tthumbs up dark
    🧑‍🤝‍🧑\tpeople\tpeople holding hands
    🧑🏻‍🤝‍🧑🏿\tpeople\tpeople holding hands light dark
    😀\tsmileys\tgrinning
    a line that is wrong
    🚫\tnotacategory\tprohibited
    """)

    /// Smileys and people are one category, as on Apple's.
    @Test func wrongLinesAreSkippedAndTonesStayOut() {
        #expect(Self.sample.sections.map(\.category) == [.people])
        #expect(Self.sample.sections.map(\.emoji) == [["👍", "🧑‍🤝‍🧑", "😀"]])
    }

    @Test func tonesAreOnALongPress() {
        let row = ["👍", "👍🏻", "👍🏼", "👍🏽", "👍🏾", "👍🏿"]
        #expect(Self.sample.tones(of: "👍") == row)
        // A recent emoji already in a tone opens the same row.
        #expect(Self.sample.tones(of: "👍🏾") == row)
        #expect(Self.sample.tones(of: "😀").isEmpty)
        #expect(Self.sample.emoji("👍", in: .dark) == "👍🏿")
        #expect(Self.sample.emoji("👍", in: .none) == "👍")
        #expect(Self.sample.emoji("😀", in: .dark) == "😀")
    }

    @Test func searchFindsWholeWordsFirst() throws {
        let catalog = EmojiCatalog(tsv: try String(contentsOf: Self.file, encoding: .utf8))
        for (typed, emoji) in [("hea", "❤️"), ("Pizza ", "🍕"), ("lol", "😂"), ("red heart", "❤️"), ("india", "🇮🇳"), ("thumbs", "👍")] {
            #expect(catalog.search(typed).contains(emoji), "\(typed)")
        }
        // A car before a carrot.
        let car = catalog.search("car")
        #expect(try #require(car.firstIndex(of: "🚗")) < (try #require(car.firstIndex(of: "🥕"))))
        // Its own name before a word that only describes it.
        #expect(Array(catalog.search("hea").prefix(2)) == ["🥰", "😍"] && catalog.search("hea").prefix(30).contains("❤️"))
        #expect(catalog.search("  ").isEmpty && catalog.search("qqqq").isEmpty)
        #expect(catalog.search("a").count == 60)
    }

    @Test func theSharedFileFillsEveryCategory() throws {
        let catalog = EmojiCatalog(tsv: try String(contentsOf: Self.file, encoding: .utf8))
        #expect(catalog.sections.map(\.category) == EmojiCategory.allCases.filter { $0 != .recents })
        let all = catalog.sections.flatMap(\.emoji)
        #expect(all.count > 1_800 && Set(all).count == all.count)
        #expect(!all.contains { $0.unicodeScalars.contains(where: \.properties.isEmojiModifier) })
        for emoji in ["👋", "🧑‍💻", "🏌️‍♂️", "🧑‍🤝‍🧑"] { #expect(catalog.tones(of: emoji).count == 6, "\(emoji)") }
    }
}
