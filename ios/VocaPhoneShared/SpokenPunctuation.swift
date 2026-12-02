import Foundation

/// Writes the punctuation and layout a speaker dictates by name: "comma",
/// "period" / "full stop", "question mark", "exclamation mark", "colon",
/// "semicolon", "new line" and "new paragraph".
///
/// Every one of those is also an ordinary English word, so a name is only
/// taken for a mark when its neighbours say it is one, and left as spoken
/// otherwise:
///
/// - A mark needs a word right before it: "comma" opening a dictation is the
///   word. Nor a determiner ("the period", "a comma", "my period") or, for
///   "period", a word it makes a span of time with ("trial period", "the
///   Jurassic period": a capital in mid-sentence is a name's). A word after
///   it that makes it a noun ("period of", "comma separated", "colon cancer")
///   leaves it alone too.
/// - A mark the engine already wrote beside the name is not doubled: "see
///   you tomorrow, comma we should" types one comma, and a different mark the
///   engine guessed from the pause gives way to the one the speaker named.
/// - "new line" and "new paragraph" follow VocaMac's guards: not after a
///   determiner or preposition ("draw a new line", "skip to next paragraph"),
///   and not before a word that makes the phrase a subject ("new line of
///   thinking").
///
/// A sentence a named mark ends opens with a capital when the text writes
/// capitals at all (its first letter is one), which is what the gateway's
/// already-styled text needs; on-device text is styled after this anyway.
///
/// English only, and a setting of its own: VocaMac writes dictated marks only
/// through its opt-in cleanup model, and line breaks only in the styles that
/// ask for them, so this is off until the user turns it on. Mirrors Android's
/// `SpokenPunctuation`; both read `assets/dictation/spoken_punctuation.json`.
enum SpokenPunctuation {

    /// What a dictated name writes.
    private enum Command {
        case mark(String)
        case layout(String)
    }

    /// Names, longest first so "new paragraph" is not read as "new" and "full
    /// stop" is matched whole.
    private static let commands: [([String], Command)] = [
        (["exclamation", "mark"], .mark("!")),
        (["exclamation", "point"], .mark("!")),
        (["question", "mark"], .mark("?")),
        (["full", "stop"], .mark(".")),
        (["new", "paragraph"], .layout("\n\n")),
        (["next", "paragraph"], .layout("\n\n")),
        (["new", "line"], .layout("\n")),
        (["next", "line"], .layout("\n")),
        (["newline"], .layout("\n")),
        (["comma"], .mark(",")),
        (["period"], .mark(".")),
        (["colon"], .mark(":")),
        (["semicolon"], .mark(";")),
    ]

    /// Words that make the name after them a noun: "the period", "a new line".
    static let determiners: Set<String> = [
        "a", "an", "the", "this", "that", "these", "those", "each", "every", "another",
        "my", "your", "our", "their", "its", "his", "her", "some", "any", "per", "no",
        "same", "whole", "entire", "single", "blank", "empty", "one", "first", "last",
        "extra", "missing",
    ]

    /// Prepositions that make "new line" / "next paragraph" a place: "skip to
    /// next paragraph", "on new line".
    static let layoutPrepositions: Set<String> = [
        "to", "on", "in", "at", "from", "into", "onto", "for", "with", "by",
    ]

    /// Words that make "period" a span of time rather than a full stop.
    static let periodModifiers: Set<String> = [
        "trial", "grace", "waiting", "time", "cooling", "notice", "probation", "probationary",
        "billing", "reporting", "transition", "transitional", "warranty", "holding", "review",
        "lockup", "rest", "refractory", "incubation", "gestation", "study", "school", "class",
        "second", "third", "fourth", "fifth", "next", "short", "long", "brief", "extended",
        "specified", "given", "certain", "set", "initial", "early", "late", "historical",
        "historic", "medieval", "modern", "colonial", "classical", "ice", "free", "sample",
        "payment", "accounting", "fiscal", "summer", "winter", "spring", "autumn", "fall",
        "busy", "quiet", "peak", "off", "post", "pre", "interim", "recovery", "settling",
        "honeymoon", "adjustment", "evaluation", "assessment", "election", "voting", "final",
    ]

    /// Words that make the name of another mark after them the mark itself:
    /// "the serial comma", "a decimal point".
    static let markModifiers: Set<String> = [
        "oxford", "serial", "inverted", "decimal", "trailing", "leading", "double", "single",
        "stray", "extra", "missing", "big", "huge", "little", "small",
    ]

    /// Words that, right after a name, make it a noun or a subject.
    static let continuations: Set<String> = [
        "of", "between", "across", "through", "versus", "vs", "is", "was", "are", "were",
        "has", "have", "had", "reads", "read", "looks", "seems", "means", "works", "counts",
        "separated", "delimited", "splice", "splices", "key", "sign", "symbol", "symbols",
        "character", "characters", "button", "cancer", "pain", "pains", "cramps", "tracker",
        "marks", "points", "ends", "ended", "starts", "started", "lasts", "lasted", "covers",
    ]

    /// Words that, right after a mark's name, make it a noun: "comma
    /// separated", "colon cancer". Narrower than `continuations`, which guards
    /// "new line": a verb after a mark is the next clause ("Hi Sam comma are
    /// you free"), so only nouns and participles that compound with the name
    /// count. "period of" is checked on its own.
    static let markNouns: Set<String> = [
        "separated", "delimited", "splice", "splices", "key", "sign", "symbol", "symbols",
        "character", "characters", "button", "cancer", "pain", "pains", "cramps", "tracker",
        "marks", "points",
    ]

    /// Sentence and clause marks the engine may have written beside a name.
    private static let replaceableMarks: Set<Character> = [",", ".", ";", ":", "!", "?", "…"]

    // MARK: - Entry point

    /// A mark the speaker named, and the word it went on: the
    /// `occurrence`-th of the `count` words spelled `word` (lowercased) in the
    /// dictation.
    struct DictatedMark: Equatable, Sendable {
        let word: String
        let occurrence: Int
        var count: Int
        let mark: String
    }

    /// `text` with every dictated name its neighbours prove is a command
    /// written as its mark or break.
    static func apply(_ text: String) -> String {
        dictate(text).text
    }

    /// `apply`, and the marks it wrote, for ``reassert(_:in:capitalizing:)``
    /// once the later stages have run.
    static func dictate(_ text: String) -> (text: String, marks: [DictatedMark]) {
        var chunks = split(text)
        guard !chunks.isEmpty else { return (text, []) }
        let capitalizes = text.first(where: \.isLetter)?.isUppercase ?? false
        var index = 0
        while index < chunks.count {
            guard let (length, command) = match(chunks, at: index) else {
                index += 1
                continue
            }
            // Inside quotes or brackets a name is what someone said or wrote:
            // `He wrote "milk comma eggs"` keeps its words.
            if isQuoted(chunks, before: index) {
                index += 1
                continue
            }
            switch command {
            case .mark(let mark):
                guard isMark(chunks, at: index, length: length, mark: mark) else {
                    index += 1
                    continue
                }
                let target = markTarget(chunks, before: index)
                var previous = chunks[target]
                while let last = previous.trailing.last, replaceableMarks.contains(last) {
                    previous.trailing.removeLast()
                }
                previous.trailing += mark
                previous.dictated = mark
                chunks[target] = previous
                chunks.removeSubrange(index..<(index + length))
                if index < chunks.count {
                    if capitalizes, ".?!".contains(mark) { capitalizeFirstLetter(&chunks[index]) }
                    if chunks[index].space.isEmpty { chunks[index].space = " " }
                }
            case .layout(let lineBreak):
                guard isLayout(chunks, at: index, length: length) else {
                    index += 1
                    continue
                }
                // A break already written before this one stays: "new line
                // new line" is a blank line, not one break.
                let breaks = String(chunks[index].space.filter { $0 == "\n" }) + lineBreak
                chunks.removeSubrange(index..<(index + length))
                if index < chunks.count {
                    chunks[index].space = breaks
                    if capitalizes { capitalizeFirstLetter(&chunks[index]) }
                } else {
                    chunks.append(Chunk(space: breaks, leading: "", core: "", trailing: ""))
                }
            }
        }
        var result = ""
        var marks: [DictatedMark] = []
        var seen: [String: Int] = [:]
        for (position, chunk) in chunks.enumerated() {
            result += position == 0 && !chunk.space.contains("\n") ? "" : chunk.space
            result += chunk.leading + chunk.core + chunk.trailing
            guard !chunk.core.isEmpty else { continue }
            let occurrence = seen[chunk.key, default: 0]
            if let mark = chunk.dictated {
                marks.append(DictatedMark(word: chunk.key, occurrence: occurrence, count: 0, mark: mark))
            }
            seen[chunk.key] = occurrence + 1
        }
        for index in marks.indices { marks[index].count = seen[marks[index].word] ?? 0 }
        return (result, marks)
    }

    /// `text` with every mark the speaker named back on its word, as named.
    ///
    /// Repair, grammar and the styles read marks as a model's guesses and
    /// rewrite them: a sentence that opens "is it" gets a question mark, a
    /// line may not end on a colon, Casual drops a final full stop, Excited
    /// turns it into "!". A named mark is not a guess, so once they have run
    /// each one is put back after the word it went on, replacing whatever
    /// mark is there now; after a named "." "?" or "!" the next word gets its
    /// capital when `capitalizing`. Only when the word is still there as many
    /// times as it was dictated: repair dropping a false start or a stutter
    /// ("we comma we should ship", "I I comma think") or a correction
    /// dropping a value would otherwise move the mark onto another copy of
    /// the word, so there the funnel's text is left as it is.
    static func reassert(_ marks: [DictatedMark], in text: String, capitalizing: Bool) -> String {
        guard !marks.isEmpty, let runPattern else { return text }
        let ns = text as NSString
        let runs = runPattern.matches(in: text, range: NSRange(location: 0, length: ns.length)).map(\.range)
        guard !runs.isEmpty else { return text }
        var pieces: [String] = []
        var keys: [String] = []
        for run in runs {
            let piece = ns.substring(with: run)
            pieces.append(piece)
            keys.append(parts(of: piece).core.lowercased())
        }
        for mark in marks {
            var count = 0
            for key in keys where key == mark.word { count += 1 }
            guard count == mark.count else { continue }
            var seen = 0
            var target: Int?
            for (index, key) in keys.enumerated() where key == mark.word {
                if seen == mark.occurrence {
                    target = index
                    break
                }
                seen += 1
            }
            guard let index = target else { continue }
            var (leading, core, trailing) = parts(of: pieces[index])
            while let last = trailing.last, replaceableMarks.contains(last) { trailing.removeLast() }
            pieces[index] = leading + core + trailing + mark.mark
            if capitalizing, ".?!".contains(mark.mark), index + 1 < pieces.count,
               let first = pieces[index + 1].first, first.isLowercase
            {
                pieces[index + 1] = first.uppercased() + pieces[index + 1].dropFirst()
            }
        }
        var result = ns.substring(to: runs[0].location)
        for (index, run) in runs.enumerated() {
            result += pieces[index]
            let end = index + 1 < runs.count ? runs[index + 1].location : ns.length
            result += ns.substring(with: NSRange(location: run.upperBound, length: end - run.upperBound))
        }
        return result
    }

    private static let runPattern = try? NSRegularExpression(pattern: "\\S+")

    /// The lines of `text` whose last word is one the speaker named a full
    /// stop after, by the same count `reassert` checks: a list item keeps that
    /// stop where `SpokenLists.mark` drops the ones the styles add.
    static func namedStopLines(_ marks: [DictatedMark], in text: String) -> Set<Int> {
        let stops = marks.filter { $0.mark == "." }
        guard !stops.isEmpty, let runPattern else { return [] }
        let ns = text as NSString
        let runs = runPattern.matches(in: text, range: NSRange(location: 0, length: ns.length)).map(\.range)
        let keys = runs.map { parts(of: ns.substring(with: $0)).core.lowercased() }
        var lines = Set<Int>()
        for mark in stops {
            guard keys.filter({ $0 == mark.word }).count == mark.count else { continue }
            let matches = keys.indices.filter { keys[$0] == mark.word }
            guard mark.occurrence < matches.count else { continue }
            let target = matches[mark.occurrence]
            let end = runs[target].upperBound
            // Only the line's last word: a stop inside an item is the item's own sentence.
            if target + 1 < runs.count {
                let gap = ns.substring(with: NSRange(location: end, length: runs[target + 1].location - end))
                guard gap.contains("\n") else { continue }
            }
            lines.insert(ns.substring(to: end).filter { $0 == "\n" }.count)
        }
        return lines
    }

    /// The punctuation before a word, the word, and the punctuation after it.
    private static func parts(of piece: String) -> (leading: String, core: String, trailing: String) {
        let characters = Array(piece)
        var start = 0
        while start < characters.count, !isWordCharacter(characters[start]) { start += 1 }
        var end = characters.count
        while end > start, !isWordCharacter(characters[end - 1]) { end -= 1 }
        return (String(characters[0..<start]), String(characters[start..<end]), String(characters[end...]))
    }

    /// `text` with `transform` applied to each line on its own, empty lines
    /// kept, for the stages that read a dictation as one line of sentences.
    ///
    /// A line that a break follows and that ends in a comma, colon or
    /// semicolon keeps it: "Dear Sam,", "Items:". Repair and the styles read a
    /// line as a sentence and would drop it and end the line with a full stop,
    /// so the mark is set aside while `transform` runs, and any full stop
    /// `transform` added in its place goes.
    static func eachLine(_ text: String, _ transform: (String) -> String) -> String {
        guard text.contains("\n") else { return transform(text) }
        let source = text.components(separatedBy: "\n")
        var lines: [String] = []
        for (position, line) in source.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                lines.append("")
            } else if position < source.count - 1, let mark = trimmed.last, ",:;".contains(mark),
                      trimmed.dropLast().contains(where: { $0.isLetter || $0.isNumber })
            {
                lines.append(keeping(mark, after: String(trimmed.dropLast()), transform))
            } else {
                lines.append(transform(trimmed))
            }
        }
        return lines.joined(separator: "\n")
    }

    /// `transform` of `body`, then `mark`, without a sentence stop
    /// `transform` added that `body` did not have.
    private static func keeping(_ mark: Character, after body: String, _ transform: (String) -> String) -> String {
        var finished = transform(body)
        let had = body.reversed().prefix { ".!?…".contains($0) }.count
        while finished.reversed().prefix(while: { ".!?…".contains($0) }).count > had {
            finished.removeLast()
        }
        return finished + String(mark)
    }

    // MARK: - Words

    /// A whitespace-delimited piece of the text: the whitespace before it, and
    /// the punctuation around the word inside.
    private struct Chunk {
        var space: String
        var leading: String
        var core: String
        var trailing: String
        /// The mark the speaker named after this word, if any.
        var dictated: String? = nil

        var key: String { core.lowercased() }
        var isWord: Bool { core.contains { $0.isLetter || $0.isNumber } }
    }

    private static func split(_ text: String) -> [Chunk] {
        var chunks: [Chunk] = []
        var space = ""
        var word = ""
        func flush() {
            guard !word.isEmpty else { return }
            let characters = Array(word)
            var start = 0
            while start < characters.count, !isWordCharacter(characters[start]) { start += 1 }
            var end = characters.count
            while end > start, !isWordCharacter(characters[end - 1]) { end -= 1 }
            chunks.append(Chunk(
                space: space,
                leading: String(characters[0..<start]),
                core: String(characters[start..<end]),
                trailing: String(characters[end...])
            ))
            space = ""
            word = ""
        }
        for character in text {
            if character.isWhitespace {
                flush()
                space.append(character)
            } else {
                word.append(character)
            }
        }
        flush()
        return chunks
    }

    private static func isWordCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "'" || character == "’"
    }

    /// The command whose words start at `index`, and how many words it is.
    private static func match(_ chunks: [Chunk], at index: Int) -> (Int, Command)? {
        for (words, command) in commands where index + words.count <= chunks.count {
            var matches = true
            for offset in 0..<words.count {
                let chunk = chunks[index + offset]
                // A phrase is one phrase only when nothing but a space parts its words.
                if chunk.key != words[offset]
                    || (offset > 0 && (!chunk.leading.isEmpty || chunk.space.contains("\n")))
                    || (offset < words.count - 1 && !chunk.trailing.isEmpty)
                {
                    matches = false
                    break
                }
            }
            if matches, chunks[index].leading.isEmpty { return (words.count, command) }
        }
        return nil
    }

    /// Hesitations a speaker may say before naming a mark. Repair drops them,
    /// and the commas around them, so the mark goes on the word before:
    /// "hello um comma there" is "hello, um there", then "hello, there".
    static let hesitations: Set<String> = ["um", "umm", "uh", "uhh", "uhm", "er", "erm", "hm", "hmm"]

    /// The word a mark named at `index` attaches to: the one before it, past
    /// any hesitation sounds.
    private static func markTarget(_ chunks: [Chunk], before index: Int) -> Int {
        var target = index - 1
        while target > 0, hesitations.contains(chunks[target].key), chunks[target].leading.isEmpty,
              !chunks[target].space.contains("\n")
        {
            var onlyMarks = true
            for character in chunks[target].trailing where !replaceableMarks.contains(character) { onlyMarks = false }
            guard onlyMarks else { break }
            target -= 1
        }
        return target
    }

    private static func isMark(_ chunks: [Chunk], at index: Int, length: Int, mark: String) -> Bool {
        guard index > 0, !chunks[index].space.contains("\n") else { return false }
        let target = markTarget(chunks, before: index)
        let previous = chunks[target]
        guard previous.isWord, !determiners.contains(previous.key) else { return false }
        // Punctuation that is not a sentence mark — a bracket, a quote — says
        // the word is part of something the speaker quoted.
        for character in previous.trailing where !replaceableMarks.contains(character) { return false }
        // A capital in mid-sentence is a name's, and a name before a mark's
        // name is usually one it belongs to: "the Jurassic period", "the
        // Oxford comma". "Hi Sarah comma" still types its comma, since only
        // "period" or a determiner before the name makes that call.
        let name = chunks[index].key
        let capitalized = previous.core.first?.isUppercase == true && previous.core != "I"
            && !opensSentence(chunks, at: target)
        let determined = target >= 1 && chunks[target - 1].trailing.isEmpty
            && determiners.contains(chunks[target - 1].key)
        if name == "period" {
            if periodModifiers.contains(previous.key) || capitalized { return false }
        } else if markModifiers.contains(previous.key) || (capitalized && determined) {
            return false
        }
        // A mark trailing the name is the engine's pause; anything else is not.
        let last = chunks[index + length - 1]
        for character in last.trailing where !replaceableMarks.contains(character) { return false }
        if index + length < chunks.count {
            let next = chunks[index + length]
            if last.trailing.isEmpty, !next.space.contains("\n"),
               markNouns.contains(next.key) || (name == "period" && next.key == "of")
            {
                return false
            }
        }
        return true
    }

    private static func isLayout(_ chunks: [Chunk], at index: Int, length: Int) -> Bool {
        if index > 0 {
            let previous = chunks[index - 1]
            if previous.trailing.isEmpty,
               determiners.contains(previous.key) || layoutPrepositions.contains(previous.key)
            {
                return false
            }
        }
        let last = chunks[index + length - 1]
        for character in last.trailing where !",.".contains(character) { return false }
        if index + length < chunks.count {
            let next = chunks[index + length]
            if last.trailing.isEmpty, continuations.contains(next.key) { return false }
        }
        return true
    }

    /// Whether a quote or bracket opened before the word at `index` is still
    /// open. Straight double quotes toggle; curly ones and brackets nest.
    /// Single quotes are left out: an apostrophe cannot be told from one.
    private static func isQuoted(_ chunks: [Chunk], before index: Int) -> Bool {
        var straight = false
        var depth = 0
        for chunk in chunks[..<index] {
            for character in chunk.leading + chunk.trailing {
                switch character {
                case "\"": straight.toggle()
                case "“", "(", "[", "{": depth += 1
                case "”", ")", "]", "}": depth = max(0, depth - 1)
                default: break
                }
            }
        }
        return straight || depth > 0
    }

    /// Whether the word at `index` is the first of its sentence.
    private static func opensSentence(_ chunks: [Chunk], at index: Int) -> Bool {
        guard index > 0 else { return true }
        if chunks[index].space.contains("\n") { return true }
        guard let last = chunks[index - 1].trailing.last else { return false }
        return ".!?".contains(last)
    }

    private static func capitalizeFirstLetter(_ chunk: inout Chunk) {
        guard let first = chunk.core.first, first.isLowercase else { return }
        chunk.core = first.uppercased() + chunk.core.dropFirst()
    }
}
