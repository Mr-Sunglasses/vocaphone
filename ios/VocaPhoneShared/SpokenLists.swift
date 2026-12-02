import Foundation

/// Lays out a list the speaker dictated, and carries out "scratch that".
///
/// - **Lists.** "first … second … third …", "one … two …", "number one …
///   number two …" become a numbered list, and "bullet point …", "new bullet …"
///   a bulleted one, one item per line, after the words that introduce it
///   (which end on a colon). Every one of those is also an ordinary word, so a
///   list needs two or more markers in sequence (1, 2, 3 …, or two bullets),
///   each with words of its own after it; a single "First, I want to say…"
///   stays as spoken. A marker counts only where it can open a clause: at the
///   start, after a mark or a line break, or after a word that does not make it
///   part of the sentence ("the first time", "came second", "a bullet point").
///   A word after it that makes it a noun ("second time", "first of", "one
///   more", "number one is") leaves it alone too. A bare "one", "two" needs
///   more: the list must open the dictation or follow a mark, and once the
///   engine writes punctuation each number must be set off by it ("One, buy
///   milk. Two, call mom.").
/// - **"scratch that" / "delete that".** Removes the sentence before it in the
///   same dictation, and itself. Only as a clause of its own: after a mark or a
///   line break and before one or the end ("I'll come at five. Scratch that.
///   I'll come at six."), so "can you delete that?" and "scratch that itch"
///   stay. "delete that" must also end a sentence ("Delete that, please" is a
///   request). A command with nothing before it is left as spoken, unless an
///   earlier one in the same dictation emptied what was there.
///
/// `shape` runs early in the funnel, so repair and styling finish each item as
/// a line of its own; `mark` numbers or bullets those lines once every later
/// stage has run, so nothing can take "1." for a sentence or a figure. English
/// only, rules only, and a setting of its own, off by default. Mirrors
/// `SpokenLists.kt`; both read `assets/dictation/spoken_lists.json`.
enum SpokenLists {

    /// Where a shaped text's list is: each item starts on one of `starts`
    /// (line numbers, in order) and runs to the next one, or to the last of
    /// `lines`. An item spans more than one line only where the speaker
    /// dictated a break.
    struct Layout: Equatable {
        let starts: [Int]
        let lines: Int
        let numbered: Bool
        var firstLine: Int { starts[0] }
    }

    /// `shape` and `mark` together: the stage on its own, as the fixtures' `apply` cases read it.
    static func format(_ text: String) -> String {
        let shaped = shape(text)
        guard let layout = shaped.layout else { return shaped.text }
        let capitalized = capitalizes(text) ? capitalizingItems(shaped.text, layout: layout) : shaped.text
        return mark(capitalized, layout: layout, keepingStops: [])
    }

    /// `text` with its "scratch that" commands carried out and its list, if any, split into lines.
    static func shape(_ text: String) -> (text: String, layout: Layout?) {
        list(scratch(text))
    }

    private static func capitalizes(_ text: String) -> Bool {
        text.first(where: \.isLetter)?.isUppercase == true
    }

    private static func isWordCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber
    }

    // MARK: Scratch that

    private static let terminators: Set<Character> = [".", "!", "?", "…"]
    private static let clauseMarks: Set<Character> = [".", "!", "?", "…", ",", ";", ":"]

    /// `text` with every "scratch that" that stands as its own clause carried out.
    static func scratch(_ text: String) -> String {
        var result = Array(text)
        var deleted = false
        var from = 0
        let capitalizing = capitalizes(text)
        while let (start, end, isDelete) = command(in: result, from: from) {
            from = end
            let before = Array(result[..<start])
            let after = Array(result[end...])
            let trail = after.prefix(while: { clauseMarks.contains($0) })
            let rest = Array(after.dropFirst(trail.count))
            if let first = rest.first, !first.isWhitespace { continue }
            let restStart = rest.drop(while: { $0 == " " || $0 == "\t" })
            let endsClause = !trail.isEmpty || restStart.first == nil || restStart.first == "\n"
            let endsSentence = trail.first.map { terminators.contains($0) } ?? true
            let head = Array(before.reversed().drop(while: { $0 == " " || $0 == "\t" }).reversed())
            let opensClause = head.last.map { $0 == "\n" || clauseMarks.contains($0) } ?? true
            if !opensClause || !endsClause || (isDelete && !endsSentence) || isQuoted(before) { continue }

            let body = Array(head.reversed().drop(while: { ",;: \t\n".contains($0) }).reversed())
            let sentence: Int
            if body.contains(where: isWordCharacter) {
                sentence = sentenceStart(body)
            } else if deleted {
                sentence = head.count
            } else {
                continue
            }
            let prefix = Array(result[..<sentence].reversed().drop(while: { $0 == " " || $0 == "\t" }).reversed())
            var remainder = prefix.isEmpty
                ? Array(rest.drop(while: \.isWhitespace))
                : Array(restStart)
            if capitalizing { remainder = Array(capitalized(String(remainder))) }
            let joins = !(prefix.isEmpty || prefix.last == "\n" || remainder.isEmpty || remainder.first == "\n")
            result = prefix + (joins ? [" "] : []) + remainder
            from = prefix.count
            deleted = true
        }
        return String(result)
    }

    /// The next "scratch that" or "delete that" from `from`, as whole words.
    private static func command(in text: [Character], from: Int) -> (Int, Int, Bool)? {
        let lowered = text.map { Character($0.lowercased()) }
        var index = max(0, from)
        while index < lowered.count {
            for (verb, isDelete) in [("scratch that", false), ("delete that", true)] {
                let phrase = Array(verb)
                let end = index + phrase.count
                guard end <= lowered.count, Array(lowered[index..<end]) == phrase else { continue }
                if index > 0, isWordCharacter(text[index - 1]) { continue }
                if end < text.count, isWordCharacter(text[end]) { continue }
                return (index, end, isDelete)
            }
            index += 1
        }
        return nil
    }

    /// Where the sentence that `body` ends begins: after the last stop (and
    /// any closing quote or bracket on it) or line break before its end. When
    /// a stop might end a sentence it is taken to, so a command never removes
    /// more than one: only a title before a name ("Dr. Smith") is passed over,
    /// since nothing else is sure not to end one ("plan B.", "at 9 a.m.").
    private static func sentenceStart(_ body: [Character]) -> Int {
        var index = body.count - 2
        while index >= 0 {
            defer { index -= 1 }
            if body[index] == "\n" { return index + 1 }
            guard terminators.contains(body[index]), !isTitle(body, stop: index) else { continue }
            var after = index + 1
            while after < body.count - 1, closers.contains(body[after]) { after += 1 }
            if body[after].isWhitespace { return after }
        }
        return 0
    }

    /// Quotes and brackets that close on a sentence's stop: `She said "hello."`
    private static let closers: Set<Character> = ["\"", "”", "’", "'", ")", "]"]

    /// Whether the full stop at `stop` closes a title that a name follows.
    private static func isTitle(_ text: [Character], stop: Int) -> Bool {
        guard text[stop] == "." else { return false }
        var start = stop
        while start > 0, text[start - 1].isLetter { start -= 1 }
        if start > 0, !text[start - 1].isWhitespace, !"\"“(".contains(text[start - 1]) { return false }
        return titles.contains(String(text[start..<stop]).lowercased())
    }

    /// Titles written with a full stop before a name, which never end a sentence.
    static let titles: Set<String> = ["dr", "mr", "mrs", "ms", "mx", "prof", "rev", "capt", "lt", "sgt"]

    /// Whether `before` leaves a quotation open: what someone said is not a
    /// command. A single quote opens one only at a word's start ("'Monday")
    /// and closes one only at its end ("Monday.'"), so the apostrophe inside
    /// "don't" is neither.
    private static func isQuoted(_ before: [Character]) -> Bool {
        if before.filter({ $0 == "\"" }).count % 2 == 1
            || before.filter({ $0 == "“" }).count > before.filter({ $0 == "”" }).count
        {
            return true
        }
        var open = 0
        for (index, character) in before.enumerated() where "'‘’".contains(character) {
            let previous = index > 0 ? before[index - 1] : nil
            let next = index + 1 < before.count ? before[index + 1] : nil
            let opens = character != "’"
                && (previous.map { $0.isWhitespace || "(\"“".contains($0) } ?? true)
                && (next.map(isWordCharacter) ?? false)
            let closes = character != "‘" && previous.map { !$0.isWhitespace } == true
                && !(next.map(isWordCharacter) ?? false)
            if opens { open += 1 } else if closes, open > 0 { open -= 1 }
        }
        return open > 0
    }

    // MARK: Lists

    private enum Family { case ordinal, number, cardinal, bullet }

    /// A list marker over words `start` until `end`; `start` includes a joining "and" or "then".
    private struct Marker {
        let start: Int
        let end: Int
        let family: Family
        let value: Int
    }

    private struct Word {
        let start: Int
        let end: Int
        let leading: String
        let core: String
        let trailing: String
        let breakBefore: Bool
    }

    private static let ordinals: [String: Int] = {
        let words = ["first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth", "ninth", "tenth"]
        var table: [String: Int] = [:]
        for (index, word) in words.enumerated() {
            table[word] = index + 1
            table[word + "ly"] = index + 1
        }
        return table
    }()

    private static let cardinals: [String: Int] = {
        let words = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"]
        var table: [String: Int] = [:]
        for (index, word) in words.enumerated() {
            table[word] = index + 1
            table[String(index + 1)] = index + 1
        }
        return table
    }()

    /// Words that join a marker to the item before it: "buy milk and then second call mom".
    private static let joiners: Set<String> = ["and", "then"]

    /// Words that, right before a marker, make it part of the sentence: "the first time", "came second".
    static let preceders: Set<String> = [
        "a", "an", "the", "my", "your", "his", "her", "its", "our", "their", "this", "that", "these", "those",
        "each", "every", "another", "any", "some", "very", "at", "in", "on", "for", "to", "of", "from", "by",
        "with", "into", "onto", "than", "or", "nor", "is", "was", "are", "were", "be", "been", "being", "am",
        "it's", "he's", "she's", "that's", "what's", "who's", "came", "come", "comes", "coming", "finished",
        "finish", "finishes", "ranked", "rank", "ranks", "placed", "born", "went", "go", "goes", "put", "get",
        "got", "gets", "take", "took", "takes", "just", "only", "not", "never", "no", "whose", "which", "number",
        "page", "chapter", "part", "level", "grade", "round", "floor", "room", "gate", "version", "season",
        "episode", "step", "phase", "row", "seat", "table", "track", "volume", "issue", "use", "add", "using",
    ]

    /// Words that, right after a marker, make it a noun or a quantity: "second time", "one more", "number one is".
    static let followers: Set<String> = [
        "of", "and", "or", "nor", "to", "than", "is", "was", "are", "were", "be", "has", "had", "have", "will",
        "would", "can", "could", "should", "time", "times", "place", "half", "hand", "handed", "guess",
        "guessing", "guessed", "opinion", "chance", "nature", "thought", "thoughts", "look", "rate", "class",
        "grade", "floor", "base", "cousin", "cousins", "person", "round", "try", "attempt", "day", "days",
        "week", "weeks", "month", "months", "year", "years", "hour", "hours", "minute", "minutes", "second",
        "seconds", "quarter", "thing", "things", "one", "ones", "two", "three", "date", "dates", "prize",
        "name", "language", "born", "degree", "gear", "edition", "draft", "season", "episode", "chapter",
        "period", "line", "lady", "aid", "impression", "impressions", "love", "step", "steps", "priority",
        "pick", "choice", "option", "fan", "fans", "hundred", "thousand", "million", "billion", "more", "less",
        "at", "in", "on", "by", "for", "from", "with", "sight", "glance", "list", "lists", "point", "points",
        "format", "formatting", "style", "best", "most", "last", "next", "other", "another", "come", "served",
    ]

    private static let openingMarks: Set<Character> = [".", "!", "?", "…", ":", ";", ","]

    private static func words(_ text: [Character]) -> [Word] {
        var words: [Word] = []
        var index = 0
        var last = 0
        while index < text.count {
            guard !text[index].isWhitespace else {
                index += 1
                continue
            }
            let begin = index
            while index < text.count, !text[index].isWhitespace { index += 1 }
            let piece = Array(text[begin..<index])
            var start = 0
            while start < piece.count, !isWordCharacter(piece[start]) { start += 1 }
            var end = piece.count
            while end > start, !isWordCharacter(piece[end - 1]) { end -= 1 }
            words.append(Word(
                start: begin,
                end: index,
                leading: String(piece[..<start]),
                core: String(piece[start..<end]).lowercased(),
                trailing: String(piece[end...]),
                breakBefore: text[last..<begin].contains("\n")
            ))
            last = index
        }
        return words
    }

    /// `text` with its first dictated list split into an introduction and one line per item.
    private static func list(_ text: String) -> (text: String, layout: Layout?) {
        let characters = Array(text)
        let words = words(characters)
        guard words.count >= 4 else { return (text, nil) }
        let punctuated = text.contains { ".!?,;:".contains($0) }
        let markers = words.indices.compactMap { marker(words, at: $0, punctuated: punctuated) }
        for first in markers where first.family == .bullet || first.value == 1 {
            var run = [first]
            for next in markers {
                // Each item has a word of its own: "one, two, three" counts, it lists nothing.
                if next.start <= run[run.count - 1].end || next.family != first.family { continue }
                // Out of order ("first … third … second") is not a dictated list: it ends the run.
                if first.family != .bullet, next.value != run.count + 1 { break }
                run.append(next)
            }
            if run.count >= 2, let built = build(characters, words: words, run: run) { return built }
        }
        return (text, nil)
    }

    private static func build(_ text: [Character], words: [Word], run: [Marker]) -> (text: String, layout: Layout?)? {
        let intro = String(text[..<words[run[0].start].start]).trimmingTrailing { $0.isWhitespace }
        var items: [String] = []
        for (index, marker) in run.enumerated() {
            let from = words[marker.end].start
            let to = index + 1 < run.count ? words[run[index + 1].start].start : text.count
            // A break the speaker dictated inside an item stays; the ones at
            // its edges are the list's own.
            let spaced = String(text[from..<to])
                .components(separatedBy: "\n")
                .map { $0.split(whereSeparator: { $0 == " " || $0 == "\t" }).joined(separator: " ") }
                .joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let item = String(spaced.drop(while: { ",.:;)-–— ".contains($0) }))
                .trimmingTrailing { ",;: ".contains($0) }
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard item.contains(where: isWordCharacter) else { return nil }
            items.append(item)
        }
        var line = intro.isEmpty ? 0 : intro.filter { $0 == "\n" }.count + 1
        var starts: [Int] = []
        for item in items {
            starts.append(line)
            line += item.filter { $0 == "\n" }.count + 1
        }
        let lines = intro.isEmpty ? items : [intro] + items
        return (
            lines.joined(separator: "\n"),
            Layout(starts: starts, lines: line, numbered: run[0].family != .bullet)
        )
    }

    private static func marker(_ words: [Word], at index: Int, punctuated: Bool) -> Marker? {
        let word = words[index]
        guard word.leading.isEmpty || word.leading == "(" else { return nil }
        func next(_ offset: Int) -> Word? {
            index + offset < words.count ? words[index + offset] : nil
        }
        let family: Family
        let value: Int
        var end: Int
        if let ordinal = ordinals[word.core] {
            family = .ordinal
            value = ordinal
            end = index + 1
            if value == 1, word.trailing.isEmpty, next(1)?.core == "of", next(1)?.trailing.isEmpty == true,
               next(2)?.core == "all"
            {
                end = index + 3
            }
        } else if word.core == "number", word.trailing.isEmpty, let following = next(1),
                  following.leading.isEmpty, let number = cardinals[following.core]
        {
            family = .number
            value = number
            end = index + 2
        } else if let cardinal = cardinals[word.core] {
            // Once the engine punctuates, a spoken number is set off by a mark: "One, buy milk."
            if punctuated, !(word.trailing.first.map { ",.:)".contains($0) } ?? false) { return nil }
            family = .cardinal
            value = cardinal
            end = index + 1
        } else if word.core == "bullet", word.trailing.isEmpty, next(1)?.core == "point" {
            family = .bullet
            value = 0
            end = index + 2
        } else if word.core == "new" || word.core == "next", word.trailing.isEmpty, next(1)?.core == "bullet" {
            family = .bullet
            value = 0
            end = index + 2
            if next(1)?.trailing.isEmpty == true, next(2)?.core == "point" { end = index + 3 }
        } else {
            return nil
        }
        guard end < words.count else { return nil }
        // Only the last word of a marker may carry a mark: "bullet, point" is two words.
        if (index..<(end - 1)).contains(where: { !words[$0].trailing.isEmpty }) { return nil }
        let trailing = words[end - 1].trailing
        // "I came first." ends the sentence: nothing is listed after it.
        if family == .ordinal || family == .bullet, trailing.contains(where: { ".!?".contains($0) }) { return nil }
        if trailing.isEmpty, followers.contains(words[end].core) { return nil }
        if words[end].core.isEmpty { return nil }

        var start = index
        if family == .bullet || value > 1 {
            while start > 0, index - start < 2, joiners.contains(words[start - 1].core),
                  words[start - 1].trailing.isEmpty, !words[start].breakBefore
            {
                start -= 1
            }
        }
        func opens(_ at: Int) -> Bool {
            at == 0 || words[at].breakBefore || words[at - 1].trailing.contains(where: openingMarks.contains)
        }
        func follows(_ at: Int) -> Bool {
            at > 0 && words[at - 1].trailing.isEmpty && !preceders.contains(words[at - 1].core)
        }
        let eligible: Bool = switch family {
        case .cardinal where value == 1: opens(start)
        case .cardinal: opens(start) || (!punctuated && follows(start))
        // A joining "and" or "then" is itself a clause boundary.
        default: start < index || opens(start) || opens(index) || follows(start)
        }
        return eligible ? Marker(start: start, end: end, family: family, value: value) : nil
    }

    /// `text`, shaped by `shape` and finished by the rest of the funnel, with
    /// each item numbered or bulleted and the line before them ending on a
    /// colon. A sentence stop the styles gave an item's last line goes; a
    /// question or exclamation mark stays, and so does a stop the speaker
    /// named on the lines in `keepingStops`. Left as it is if the line count
    /// no longer matches.
    static func mark(_ text: String, layout: Layout, keepingStops: Set<Int>) -> String {
        let lines = text.components(separatedBy: "\n")
        guard lines.count == layout.lines else { return text }
        return lines.enumerated().map { index, line in
            if index == layout.firstLine - 1 { return introducing(line) }
            guard index >= layout.firstLine else { return line }
            let position = layout.starts.lastIndex(where: { $0 <= index })!
            let last = (position + 1 < layout.starts.count ? layout.starts[position + 1] : layout.lines) - 1
            var item = line.trimmingCharacters(in: .whitespaces)
            if index == last {
                if !keepingStops.contains(index), item.hasSuffix("."), !item.hasSuffix(".."),
                   !endsWithAbbreviation(item)
                {
                    item.removeLast()
                }
                item = item.trimmingTrailing { ",;:".contains($0) }
            }
            guard index == layout.starts[position] else { return item }
            return (layout.numbered ? "\(position + 1). " : "- ") + item
        }.joined(separator: "\n")
    }

    /// `text` with the first letter of each item a capital. The funnel runs it
    /// right after styling, before the user's vocabulary, so a saved "iPhone"
    /// opening an item keeps its spelling.
    static func capitalizingItems(_ text: String, layout: Layout) -> String {
        let lines = text.components(separatedBy: "\n")
        guard lines.count == layout.lines else { return text }
        return lines.enumerated().map { index, line in
            layout.starts.contains(index) ? capitalized(line) : line
        }.joined(separator: "\n")
    }

    /// Whether `item`'s final full stop belongs to its last word: "9 a.m.", "U.S.", "etc.".
    private static func endsWithAbbreviation(_ item: String) -> Bool {
        let last = item.split(separator: " ").last.map(String.init) ?? item
        let word = String(last.dropLast().drop(while: { !isWordCharacter($0) }))
        return word.contains(".") || abbreviations.contains(word.lowercased()) || titles.contains(word.lowercased())
    }

    /// Words whose full stop is part of the word, kept on a list item.
    private static let abbreviations: Set<String> = ["etc", "inc", "ltd", "co", "corp", "jr", "sr", "vs", "approx"]

    private static func introducing(_ line: String) -> String {
        let trimmed = line.trimmingTrailing { $0.isWhitespace }
        guard let last = trimmed.last else { return line }
        if "?!:…".contains(last) || trimmed.hasSuffix("..") { return trimmed }
        if ".,;".contains(last) { return String(trimmed.dropLast()) + ":" }
        if isWordCharacter(last) { return trimmed + ":" }
        return trimmed
    }

    private static func capitalized(_ text: String) -> String {
        guard let index = text.firstIndex(where: isWordCharacter), text[index].isLowercase else { return text }
        return text.replacingCharacters(in: index...index, with: text[index].uppercased())
    }
}

private extension String {
    func trimmingTrailing(while predicate: (Character) -> Bool) -> String {
        var result = self
        while let last = result.last, predicate(last) { result.removeLast() }
        return result
    }
}
