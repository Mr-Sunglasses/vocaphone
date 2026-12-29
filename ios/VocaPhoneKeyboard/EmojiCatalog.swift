import Foundation

/// The emoji page's sections, as Apple's emoji keyboard has them and in its
/// order.
enum EmojiCategory: CaseIterable, Sendable {
    case recents, people, animals, food, activities, travel, objects, symbols, flags

    /// The name in `assets/keyboard/emoji/catalog.tsv`, the one list both
    /// keyboards read. Android shows smileys and people apart.
    init?(name: Substring) {
        switch name {
        case "smileys", "people": self = .people
        case "animals": self = .animals
        case "food": self = .food
        case "activities": self = .activities
        case "travel": self = .travel
        case "objects": self = .objects
        case "symbols": self = .symbols
        case "flags": self = .flags
        default: return nil
        }
    }

    var label: String {
        switch self {
        case .recents: "Frequently Used"
        case .people: "Smileys & People"
        case .animals: "Animals & Nature"
        case .food: "Food & Drink"
        case .activities: "Activity"
        case .travel: "Travel & Places"
        case .objects: "Objects"
        case .symbols: "Symbols"
        case .flags: "Flags"
        }
    }
}

/// Every emoji the page shows, without the skin tones, and the words search
/// finds them by.
///
/// The file lists each tone as an emoji of its own. The page shows one of each
/// and offers its tones on a long press, as Apple's does. A pair of people in
/// two different tones has no place in a row that is one tone across, and is
/// left out.
struct EmojiCatalog: Sendable {
    /// Never empty sections, in the page's order. Recents are not here.
    let sections: [(category: EmojiCategory, emoji: [String])]
    /// The emoji without a tone, then in each tone from light to dark. Keyed by
    /// ``EmojiSkinTone/untoned(_:)``.
    private let tones: [String: [String]]
    /// In the page's order, each with its words between spaces, and its name on
    /// its own.
    private let names: [(emoji: String, words: String, name: String)]

    static let empty = EmojiCatalog(tsv: "")

    /// One emoji a line: the emoji, its category, and its words. A line that is
    /// wrong is skipped rather than failing the rest. `isShown` leaves out what
    /// this iOS cannot draw.
    init(tsv: String, isShown: (String) -> Bool = { _ in true }) {
        var plain: [EmojiCategory: [String]] = [:]
        var words: [String: String] = [:]
        var bases: [String: String] = [:]
        var toned: [String: [Unicode.Scalar: String]] = [:]
        for line in tsv.split(whereSeparator: \.isNewline) {
            let fields = line.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            guard fields.count == 3, !fields[0].isEmpty, let category = EmojiCategory(name: fields[1])
            else { continue }
            let emoji = String(fields[0])
            let modifiers = emoji.unicodeScalars.filter(\.properties.isEmojiModifier)
            let key = EmojiSkinTone.untoned(emoji)
            if let tone = modifiers.first {
                if modifiers.allSatisfy({ $0 == tone }) { toned[key, default: [:]][tone] = emoji }
            } else if isShown(emoji) {
                plain[category, default: []].append(emoji)
                words[emoji] = " \(fields[2].lowercased()) "
                bases[key] = emoji
            }
        }
        let sections = EmojiCategory.allCases.compactMap { category in
            plain[category].map { (category: category, emoji: $0) }
        }
        self.sections = sections
        names = sections.flatMap(\.emoji).map { emoji in
            let all = words[emoji] ?? ""
            return (emoji, all, Self.name(in: all))
        }
        tones = toned.reduce(into: [:]) { tones, found in
            guard let base = bases[found.key], found.value.count == 5 else { return }
            tones[found.key] = [base] + found.value.sorted { $0.key.value < $1.key.value }.map(\.value)
        }
    }

    /// The file runs an emoji's name into its other words, and ends with the name
    /// again in one piece: "red heart emotion love redheart". So the name is as
    /// many of the first words as can be found joined; a name of one word is
    /// not repeated.
    private static func name(in words: String) -> String {
        let all = words.split(separator: " ")
        let whole = Set(all)
        var joined = "", length = 1
        for (index, word) in all.prefix(8).enumerated() {
            if !["with", "and", "of", "the", "in", "on"].contains(word) { joined += word.filter { $0 != "-" } }
            if index > 0, whole.contains(Substring(joined)) { length = index + 1 }
        }
        return " " + all.prefix(length).joined(separator: " ") + " "
    }

    /// The long press row, or nothing when the emoji has no tones.
    func tones(of emoji: String) -> [String] { tones[EmojiSkinTone.untoned(emoji)] ?? [] }

    /// `emoji` in the tone chosen in Settings.
    func emoji(_ emoji: String, in tone: EmojiSkinTone) -> String {
        let row = tones(of: emoji)
        guard let index = EmojiSkinTone.allCases.firstIndex(of: tone), row.indices.contains(index) else { return emoji }
        return row[index]
    }

    /// The emoji every word of `query` is, or begins, a word of. Whole words
    /// lead: "car" is a car before it is a carrot. Then an emoji's own name:
    /// "hea" is a heart before it is a face that
    /// melts in the heat.
    func search(_ query: String, limit: Int = 60) -> [String] {
        let typed = query.lowercased().split(separator: " ")
        guard !typed.isEmpty else { return [] }
        var ranked: [[String]] = [[], [], [], []]
        for (emoji, words, name) in names where typed.allSatisfy({ words.contains(" \($0)") }) {
            let isWhole = typed.allSatisfy { words.contains(" \($0) ") }
            let isNamed = typed.allSatisfy { name.contains(" \($0)") }
            ranked[(isWhole ? 0 : 2) + (isNamed ? 0 : 1)].append(emoji)
        }
        return Array(ranked.joined().prefix(limit))
    }
}
