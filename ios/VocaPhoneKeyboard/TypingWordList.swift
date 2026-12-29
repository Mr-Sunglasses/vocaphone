import Foundation

/// The frequency-ordered word list and next-word table, shared with the Android
/// keyboard.
///
/// Two things `UITextChecker` cannot do, and the only reason iOS ships any word
/// data at all:
///
/// 1. **Next-word prediction.** The system checker has no such API.
/// 2. **Frequency order.** `UITextChecker.completions` returns candidates in no
///    useful order, so "th" can suggest "thymus" ahead of "the". Re-ranking
///    against a frequency list is what makes the strip feel like the system
///    keyboard's rather than a dictionary dump.
///
/// Both files live once, at `assets/keyboard/` in the repository root, and reach
/// this bundle through `project.yml` and the Android bundle through
/// `sourceSets` in `app/build.gradle.kts`.
///
/// Kept as flat arrays rather than dictionaries of strings (``PackedWords``):
/// the extension has little memory, and the list is meant to grow.
struct TypingWordList: Sendable {
    /// The words in frequency order: 0 is the most common word in the language.
    private let packed: PackedWords
    /// Positions in ``packed``, in alphabetical order. The words that start
    /// with a prefix are one run of it, found by halving, and so is a word.
    private let alphabetical: [Int32]
    /// How many leading bytes each word of ``alphabetical`` shares with the
    /// one before it, so a search can keep what it worked out for them.
    private let shared: [UInt8]
    /// How often a word starts with each ASCII letter, weighed by how common
    /// the word is.
    private let firstLetters: [Double]
    private var nextWordTable = NextWordTable()
    /// Words the next-word table writes with capitals ("Uber", "French"), by
    /// their spelling in the list, which has none.
    private(set) var capitalized: [String: String] = [:]
    /// The language the list is in, as a ``TypingLayout/id``. Swipe typing
    /// ranks a trace against this list and nothing else, so a layout in
    /// another language gets no swipe rather than an English answer — see
    /// ``serves(_:)``.
    let language: String

    static let empty = TypingWordList(words: [], bigrams: [:])

    /// The only list shipped today. A language with its own list would be
    /// loaded under its own layout id; until one exists, swipe is English
    /// only.
    static let shippedLanguage = "en"

    init(words: [String], bigrams: [String: [String]], language: String = TypingWordList.shippedLanguage) {
        var packed = PackedWords()
        packed.reserve(words: words.count, bytes: words.count * 8)
        for word in words { packed.append(word.utf8) }
        self.init(packed: packed, language: language)
        for (context, followers) in bigrams {
            addLine(Array(context.lowercased().utf8), followers.map { Array($0.utf8)[...] })
        }
        nextWordTable.finish()
    }

    private init(packed: PackedWords, language: String) {
        let alphabetical = packed.alphabetical()
        self.packed = packed
        self.alphabetical = alphabetical
        self.language = language
        var shared = [UInt8](repeating: 0, count: alphabetical.count)
        for index in alphabetical.indices.dropFirst() {
            let previous = packed.range(of: Int(alphabetical[index - 1]))
            let current = packed.range(of: Int(alphabetical[index]))
            let limit = min(previous.count, current.count, Int(UInt8.max))
            var length = 0
            while length < limit,
                  packed.bytes[previous.lowerBound + length] == packed.bytes[current.lowerBound + length]
            { length += 1 }
            shared[index] = UInt8(length)
        }
        self.shared = shared
        var firstLetters = [Double](repeating: 0, count: 128)
        for position in 0..<packed.count {
            Self.count(packed.bytes[packed.range(of: position)], after: 0, as: Self.commonness(position), in: &firstLetters)
        }
        self.firstLetters = firstLetters
    }

    /// Adds one context's line to the next-word table.
    private mutating func addLine(_ context: [UInt8], _ followers: [ArraySlice<UInt8>]) {
        nextWordTable.beginLine(context)
        for follower in followers {
            // The table writes "Monday" and "I'm"; the list is lowercase.
            if let position = Self.position(of: Self.key(follower), in: packed, alphabetical) {
                nextWordTable.add(position: Int32(position))
                if follower.contains(where: { (0x41...0x5A).contains($0) }) {
                    capitalized[packed[position]] = String(decoding: follower, as: UTF8.self)
                }
            } else {
                nextWordTable.add(unlisted: follower)
            }
        }
        nextWordTable.endLine()
    }

    // MARK: - Looking words up

    /// `text` as the list spells it: lowercase, with a straight apostrophe.
    static func key(_ text: String) -> [UInt8] {
        var key: [UInt8] = []
        key.reserveCapacity(text.utf8.count)
        for unit in text.lowercased().utf16 {
            if unit == 0x2019 {
                key.append(0x27)
            } else if unit < 0x80 {
                key.append(UInt8(unit))
            } else {
                return Array(text.lowercased().replacingOccurrences(of: "\u{2019}", with: "'").utf8)
            }
        }
        return key
    }

    /// The same from bytes, without a string for the plain ones nearly all of
    /// them are.
    private static func key(_ text: ArraySlice<UInt8>) -> [UInt8] {
        guard text.allSatisfy({ $0 < 128 }) else { return key(String(decoding: text, as: UTF8.self)) }
        return text.map { (0x41...0x5A).contains($0) ? $0 + 0x20 : $0 }
    }

    /// The run of ``alphabetical`` that starts with `prefix`.
    func run(startingWith prefix: [UInt8]) -> Range<Int> {
        let from = Self.firstIndex(in: alphabetical) { packed.compare($0, prefix) >= 0 }
        let to = Self.firstIndex(in: alphabetical, from: from) { packed.compare($0, prefix, prefix: true) > 0 }
        return from..<to
    }

    private static func firstIndex(
        in alphabetical: [Int32], from: Int = 0, where isAtOrPast: (Int) -> Bool
    ) -> Int {
        var low = from
        var high = alphabetical.count
        while low < high {
            let middle = (low + high) / 2
            if isAtOrPast(Int(alphabetical[middle])) { high = middle } else { low = middle + 1 }
        }
        return low
    }

    private static func position(of key: [UInt8], in packed: PackedWords, _ alphabetical: [Int32]) -> Int? {
        let index = firstIndex(in: alphabetical) { packed.compare($0, key) >= 0 }
        guard index < alphabetical.count, packed.compare(Int(alphabetical[index]), key) == 0 else { return nil }
        return Int(alphabetical[index])
    }

    func position(of key: [UInt8]) -> Int? { Self.position(of: key, in: packed, alphabetical) }

    var isEmpty: Bool { packed.count == 0 }

    /// Whether swipe typing on `layout` may rank against this list: it has
    /// words, and they are in that layout's language.
    func serves(_ layout: TypingLayout) -> Bool {
        !isEmpty && layout.id == language
    }

    var count: Int { packed.count }

    /// The word at a frequency rank.
    func word(at position: Int) -> String { packed[position] }

    func rank(of word: String) -> Int? { position(of: Self.key(word)) }

    func contains(_ word: String) -> Bool { rank(of: word) != nil }

    /// The most common `limit` words that start with `prefix` and go on, as
    /// positions, most common first.
    ///
    /// One letter can start thousands of words, so this keeps the best few as
    /// it goes rather than sorting them all.
    func mostCommon(startingWith prefix: [UInt8], limit: Int) -> [Int32] {
        guard !prefix.isEmpty, limit > 0 else { return [] }
        var best: [Int32] = []
        best.reserveCapacity(limit + 1)
        for index in run(startingWith: prefix) {
            let position = alphabetical[index]
            if best.count == limit, let last = best.last, position > last { continue }
            guard packed.length(of: Int(position)) > prefix.count else { continue }
            var slot = best.count
            while slot > 0, best[slot - 1] > position { slot -= 1 }
            best.insert(position, at: slot)
            if best.count > limit { best.removeLast() }
        }
        return best
    }

    /// Words starting with `prefix`, most common first.
    func completions(for prefix: String, limit: Int) -> [String] {
        mostCommon(startingWith: Self.key(prefix), limit: limit).map { packed[Int($0)] }
    }

    /// Words within a small edit distance of `typed`, most common first.
    ///
    /// The shipped list's answer to "what did they mean", used two ways: as a
    /// supplement to the system checker's guesses, and as the whole correction
    /// source if the checker ever has to be dropped for cost — the fallback
    /// held in reserve for that.
    func similarWords(to typed: String, limit: Int) -> [String] {
        var key = Self.key(typed)
        guard typed.count >= 3, limit > 0, position(of: key) == nil else { return [] }
        // An accented letter is one letter off, not one for each of its bytes:
        // "résumé" is two edits from "resume". No word has a byte of 1.
        if key.contains(where: { $0 >= 128 }) {
            key = typed.lowercased().map { $0.asciiValue ?? ($0 == "\u{2019}" ? 0x27 : 1) }
        }
        var withinOne: [Int32] = []
        var withinTwo: [Int32] = []
        search(for: key, costs: .edits, limit: 2, wholeWords: true) { position, edits in
            if edits <= 1 { withinOne.append(position) } else { withinTwo.append(position) }
        }
        return (withinOne.sorted() + withinTwo.sorted()).prefix(limit).map { packed[Int($0)] }
    }

    /// Every word that starts with something close to `typed`, with what the
    /// difference costs. With `wholeWords` on, the word as a whole has to be
    /// close. See ``SlipSearch``.
    func search(
        for typed: [UInt8],
        costs: SlipCosts,
        limit: Float,
        wholeWords: Bool = false,
        found: (Int32, Float) -> Void
    ) {
        SlipSearch.run(
            typed: typed, costs: costs, limit: limit, wholeWords: wholeWords,
            words: packed, alphabetical: alphabetical, shared: shared, found: found
        )
    }

    /// How likely each letter is to be the next one typed after `prefix`, which
    /// is empty between words. Adds up to 1; empty when nothing here says.
    ///
    /// This is the language half of the touch model (``KeyHitMap/likelihood``).
    /// Half of it is how common the words are that go on from here, half is
    /// `followers`, the words that usually follow the ones before. `learned`
    /// are the user's own words that start with `prefix`.
    ///
    /// An apostrophe is passed over: people leave it out, so "don" is followed
    /// by "t".
    func nextLetterOdds(
        after prefix: String, followers: [Follower] = [], learned: [String] = []
    ) -> [Character: Double] {
        let key = Self.key(prefix)
        var common = [Double](repeating: 0, count: 128)
        if key.isEmpty {
            // Between words there is only the context to go by.
            guard !followers.isEmpty else { return [:] }
            common = firstLetters
        } else {
            for index in run(startingWith: key) {
                let position = Int(alphabetical[index])
                let range = packed.range(of: position)
                Self.count(packed.bytes[range], after: key.count, as: Self.commonness(position), in: &common)
            }
            for word in learned {
                let word = Self.key(word)
                guard word.starts(with: key) else { continue }
                Self.count(word[...], after: key.count, as: Self.commonness(Self.learnedRank), in: &common)
            }
        }
        var following = [Double](repeating: 0, count: 128)
        for (index, follower) in followers.enumerated() {
            let word = Self.key(follower.word)
            guard word.starts(with: key) else { continue }
            Self.count(word[...], after: key.count, as: 1 / Double(index + 1), in: &following)
        }
        let commonTotal = common.reduce(0, +)
        let followingTotal = following.reduce(0, +)
        guard commonTotal + followingTotal > 0 else { return [:] }
        let share = followingTotal == 0 ? 0 : commonTotal == 0 ? 1 : 0.5
        var odds: [Character: Double] = [:]
        for code in common.indices {
            var chance = 0.0
            if commonTotal > 0 { chance += (1 - share) * common[code] / commonTotal }
            if followingTotal > 0 { chance += share * following[code] / followingTotal }
            if chance > 0 { odds[Character(UnicodeScalar(UInt8(code)))] = chance }
        }
        return odds
    }

    /// Where a word the user taught the keyboard would stand in the list.
    private static let learnedRank = 200

    /// How common the word at a rank is, next to the others: word use falls
    /// off as one over the rank.
    private static func commonness(_ rank: Int) -> Double { 1 / Double(rank + 3) }

    /// Adds `weight` to the letter `word` has after its first `length` bytes.
    private static func count(
        _ word: ArraySlice<UInt8>, after length: Int, as weight: Double, in letters: inout [Double]
    ) {
        var next = word.startIndex + length
        if next < word.endIndex, word[next] == 0x27 { next += 1 }
        guard next < word.endIndex, word[next] < 128 else { return }
        letters[Int(word[next])] += weight
    }

    // MARK: - Next words

    /// One word that follows another: where it is in the list, if it is
    /// there, and how it is spelled.
    struct Follower: Equatable, Sendable {
        let position: Int32?
        let word: String
    }

    /// What usually follows `word`, most likely first.
    ///
    /// Looked up as written, then without its apostrophe: the table's "dont"
    /// line is what follows "don't".
    func followers(of word: String, limit: Int) -> [Follower] {
        guard !word.isEmpty, limit > 0 else { return [] }
        let key = Self.key(word)
        var found = nextWordTable.followers(of: key)
        if found.isEmpty, key.contains(0x27) {
            found = nextWordTable.followers(of: key.filter { $0 != 0x27 })
        }
        return found.prefix(limit).map { id in
            id >= 0
                ? Follower(position: id, word: packed[Int(id)])
                : Follower(position: nil, word: nextWordTable.unlisted[Int(-id) - 1])
        }
    }

    /// The same after two words, oldest first. The pair's own line comes
    /// first ("see you" is followed by "later"), then the last word's.
    func followers(of words: [String], limit: Int) -> [Follower] {
        guard let last = words.last else { return [] }
        let single = followers(of: last, limit: limit)
        guard words.count > 1 else { return single }
        // The two-word lines are written without apostrophes.
        let pair = words.suffix(2).joined(separator: " ").filter { $0 != "'" && $0 != "\u{2019}" }
        var found = followers(of: pair, limit: limit)
        for follower in single where found.count < limit && !found.contains(follower) { found.append(follower) }
        return found
    }

    /// The table's line for a word it has none for.
    static let anyWord = "<*>"

    func nextWords(after word: String, limit: Int) -> [String] {
        followers(of: word, limit: limit).map(\.word)
    }

    // MARK: - Swipe

    /// The word at `position` with repeated letters and marks removed, which
    /// is what a finger draws; nil when it cannot start on one of `starts` or
    /// end on one of `ends`.
    ///
    /// The ends are read straight from the bytes, so the many words a trace
    /// rules out cost no string.
    func collapsed(at position: Int, starts: Set<Character>, ends: Set<Character>) -> String? {
        let range = packed.range(of: position)
        guard let first = range.first(where: { packed.bytes[$0] != 0x27 }),
              let last = range.last(where: { packed.bytes[$0] != 0x27 })
        else { return nil }
        let firstByte = packed.bytes[first]
        let lastByte = packed.bytes[last]
        if firstByte < 128, !starts.contains(Character(UnicodeScalar(firstByte))) { return nil }
        if lastByte < 128, !ends.contains(Character(UnicodeScalar(lastByte))) { return nil }
        return SwipeRecognizer.collapsed(packed[position])
    }

    // MARK: - Loading

    /// Parses the two shipped files. Both formats are the Android ones, because
    /// they are the same two files.
    static func parse(words wordsText: String, bigrams bigramsText: String) -> TypingWordList {
        parse(words: Data(wordsText.utf8), bigrams: Data(bigramsText.utf8))
    }

    /// The same from the files' bytes, a line at a time, so the extension
    /// never holds a file and ten thousand strings cut from it at once.
    static func parse(
        words wordsData: Data, bigrams bigramsData: Data, trigrams trigramsData: Data = Data()
    ) -> TypingWordList {
        var packed = PackedWords()
        packed.reserve(words: wordsData.count / 7, bytes: wordsData.count)
        forEachLine(wordsData) { packed.append(key($0)) }
        var list = TypingWordList(packed: packed, language: shippedLanguage)
        // One table for both: a two-word line is keyed by the pair.
        for data in [bigramsData, trigramsData] {
            forEachLine(data) { line in
                guard let tab = line.firstIndex(of: 0x09) else { return }
                let context = trimmed(line[..<tab])
                let followers = line[(tab + 1)...].split(separator: 0x2C).map(trimmed).filter { !$0.isEmpty }
                guard !context.isEmpty, !followers.isEmpty else { return }
                list.addLine(key(context), followers)
            }
        }
        list.nextWordTable.finish()
        return list
    }

    private static func trimmed(_ bytes: ArraySlice<UInt8>) -> ArraySlice<UInt8> {
        var bytes = bytes
        while let first = bytes.first, first == 0x20 || first == 0x09 { bytes.removeFirst() }
        while let last = bytes.last, last == 0x20 || last == 0x09 { bytes.removeLast() }
        return bytes
    }

    /// Each line that is not empty and not a comment, without the spaces
    /// around it.
    private static func forEachLine(_ data: Data, _ body: (ArraySlice<UInt8>) -> Void) {
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            var start = 0
            for index in 0...raw.count {
                guard index == raw.count || raw[index] == 0x0A else { continue }
                var from = start
                var to = index
                start = index + 1
                while from < to, raw[from] == 0x20 || raw[from] == 0x0D || raw[from] == 0x09 { from += 1 }
                while to > from, raw[to - 1] == 0x20 || raw[to - 1] == 0x0D || raw[to - 1] == 0x09 { to -= 1 }
                guard from < to, raw[from] != UInt8(ascii: "#") else { continue }
                body(Array(raw[from..<to])[...])
            }
        }
    }

    /// Reads both files from a bundle. Returns ``empty`` rather than throwing:
    /// a keyboard with no word list still types, completes through the system
    /// checker, and corrects — it only loses prediction and re-ranking, which
    /// is a much better failure than not appearing at all.
    static func load(from bundle: Bundle) -> TypingWordList {
        guard let wordsURL = bundle.url(forResource: "en", withExtension: "txt"),
              let bigramsURL = bundle.url(forResource: "en-bigrams", withExtension: "txt"),
              let words = try? Data(contentsOf: wordsURL),
              let bigrams = try? Data(contentsOf: bigramsURL)
        else { return .empty }
        let trigrams = bundle.url(forResource: "en-trigrams", withExtension: "txt").flatMap { try? Data(contentsOf: $0) }
        return parse(words: words, bigrams: bigrams, trigrams: trigrams ?? Data())
    }
}
