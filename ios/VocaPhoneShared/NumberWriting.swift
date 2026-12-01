import Foundation

/// Newspaper style for numbers in prose: one to nine as words, everything
/// else as digits. "two ideas" stays as said and "twenty three chairs" is
/// "23 chairs", but a small number is still a figure where a figure is what
/// a reader expects: before a unit ("5 pm", "3 km"), after a word that
/// numbers ("version 2", "step 3"), or paired with a number of ten or more
/// ("between 5 and 12").
///
/// The "Spell out one to nine" setting, under "Write numbers as digits" and
/// off unless the user turns it on, so the digits they already get are
/// unchanged. VocaMac's `NumberWriting.automatic` in its prose styles,
/// English only. Mirrors Android's `NumberWriting`; both read
/// `assets/dictation/numbers.json`.
enum NumberWriting {

    /// Words that number the thing after them: "version two" is "version 2".
    static let numberingWords: Set<String> = [
        "version", "number", "page", "pages", "chapter", "step", "steps", "room", "gate", "floor",
        "level", "section", "part", "line", "channel", "size", "grade", "round", "phase", "season",
        "episode", "volume", "seat", "platform", "exit", "route", "verse", "figure", "tier", "stage",
        "option", "item", "issue", "ticket", "build", "release", "iphone", "ios", "macos",
    ]

    /// Words that join two numbers into a pair or a range.
    static let pairingWords: Set<String> = ["or", "to", "and"]

    /// Months and weekdays, which a figure after them dates ("may 5").
    static let calendarWords: Set<String> = [
        "january", "february", "march", "april", "may", "june", "july", "august", "september",
        "october", "november", "december", "jan", "feb", "mar", "apr", "jun", "jul", "aug", "sep",
        "sept", "oct", "nov", "dec", "monday", "tuesday", "wednesday", "thursday", "friday",
        "saturday", "sunday",
    ]

    private static let smallWords: [Int: String] = [
        1: "one", 2: "two", 3: "three", 4: "four", 5: "five", 6: "six", 7: "seven", 8: "eight", 9: "nine",
    ]

    /// Whether a number from one to nine is a figure even in prose, from the
    /// text right `before` and right `after` it: a unit follows it ("5 pm",
    /// "5 p.m.", "3 km"), a numbering word comes before it ("version 2"), or a
    /// pairing word joins it to a number of ten or more, said or written, and
    /// of however many words ("between 5 and 12", "twenty three or 5").
    static func keepsFigure(before: String, after: String) -> Bool {
        if let next = followingWord(after), SpokenNumbers.quantifyingUnits.contains(next.lowercased()) {
            return true
        }
        if isTimeOfDay(after) { return true }
        if let previous = precedingWord(before), numberingWords.contains(previous.lowercased()) { return true }
        if datesMonth(after) { return true }
        return pairsWithLargeNumber(before: before, after: after)
    }

    /// A month right after the number, or after its "of": "5 June", "5 Jun",
    /// "5 of June" are dates.
    private static func datesMonth(_ after: String) -> Bool {
        guard var next = followingWord(after)?.lowercased() else { return false }
        if next == "of" {
            let rest = String(after.dropFirst(1 + next.count))
            guard let month = followingWord(rest)?.lowercased() else { return false }
            next = month
        }
        return monthWords.contains(next)
    }

    /// Months, full and short, which a figure before them dates ("5 June").
    static let monthWords: Set<String> = [
        "january", "february", "march", "april", "may", "june", "july", "august", "september",
        "october", "november", "december", "jan", "feb", "mar", "apr", "jun", "jul", "aug", "sep",
        "sept", "oct", "nov", "dec",
    ]

    /// "a.m." and "p.m." in any of the ways an engine writes them, which a
    /// word reader stops at the first full stop of.
    private static func isTimeOfDay(_ after: String) -> Bool {
        guard let timeOfDay else { return false }
        return timeOfDay.firstMatch(in: after, range: NSRange(location: 0, length: (after as NSString).length)) != nil
    }

    private static let timeOfDay = try? NSRegularExpression(pattern: "^ ?[AaPp]\\.?[Mm]\\.?(?![A-Za-z])")

    /// A pairing word right after the number and a number of ten or more after
    /// it, or the same before. Read through `SpokenNumbers`, so "twenty three"
    /// counts as 23, not as "three".
    static func pairsWithLargeNumber(before: String, after: String) -> Bool {
        for word in pairingWords {
            let joined = " " + word + " "
            if after.lowercased().hasPrefix(joined) {
                let rest = String(after.dropFirst(joined.count))
                if let value = leadingNumber(SpokenNumbers.digits(in: rest)), value >= 10 { return true }
            }
            if before.lowercased().hasSuffix(joined) {
                let rest = String(before.dropLast(joined.count))
                if let value = trailingNumber(SpokenNumbers.digits(in: rest)), value >= 10 { return true }
            }
        }
        return false
    }

    private static func leadingNumber(_ text: String) -> Int? {
        let digits = text.prefix { $0.isNumber || $0 == "," }.filter(\.isNumber)
        return digits.isEmpty ? nil : Int(String(digits))
    }

    private static func trailingNumber(_ text: String) -> Int? {
        let digits = String(text.reversed().prefix { $0.isNumber || $0 == "," }.reversed()).filter(\.isNumber)
        return digits.isEmpty ? nil : Int(digits)
    }

    /// The word right after `after`'s single leading space.
    private static func followingWord(_ after: String) -> String? {
        guard after.first == " " else { return nil }
        let word = String(after.dropFirst().prefix { isWordCharacter($0) })
        return word.isEmpty ? nil : word
    }

    /// The word right before `before`'s single trailing space.
    private static func precedingWord(_ before: String) -> String? {
        guard before.last == " " else { return nil }
        let head = before.dropLast()
        guard head.last != " " else { return nil }
        let word = String(head.reversed().prefix { isWordCharacter($0) }.reversed())
        return word.isEmpty ? nil : word
    }

    // MARK: - Figures an engine wrote

    /// Words for one to nine where an engine wrote figures: Parakeet writes
    /// "2 ideas" where Whisper writes "two ideas", and newspaper style asks
    /// for the second.
    ///
    /// Deliberately narrow, since a wrong word is worse than a kept figure:
    /// only a lone digit in running text, and only where a spoken number
    /// would also have stayed a word, so "5 pm", "version 2" and "between 5
    /// and 12" keep their figures. Never part of a decimal, time, date,
    /// range, code or amount ("2.5", "3:30", "1/2", "$5", "v2", "50%"), a
    /// list number ("1. Buy milk"), or after a capitalised word, month or
    /// weekday ("Python 3", "May 5"), wherever it stands in the sentence.
    ///
    /// `capitalizingSentenceStarts` is the writing style's: Very casual writes
    /// "two ideas came up", not "Two ideas came up". Characters in the private
    /// use area are placeholders for text an earlier stage protected (a
    /// snippet trigger), and a figure touching one is part of it.
    static func wordsForFigures(
        in text: String,
        capitalizingSentenceStarts: Bool = true,
        wasLowercase: (String) -> Bool = { _ in false }
    ) -> String {
        guard let figurePattern, text.contains(where: \.isNumber) else { return text }
        let ns = text as NSString
        var result = ns
        let matches = figurePattern.matches(in: text, range: NSRange(location: 0, length: ns.length))
        // Back to front, so earlier ranges stay valid.
        for match in matches.reversed() {
            guard let value = Int(ns.substring(with: match.range)), let spelled = smallWords[value] else { continue }
            let before = ns.substring(to: match.range.location)
            let after = ns.substring(from: match.range.upperBound)
            let previous = lastWord(in: before)
            // A name or a date: "Python 3", "Windows 8", "May 5", also at the
            // start of a sentence, where a capital proves nothing either way
            // and a kept figure is the safe side.
            if previous.joinedBySpace,
               previous.word.first?.isUppercase == true || calendarWords.contains(previous.word.lowercased())
            {
                continue
            }
            if keepsFigure(before: before, after: after) { continue }
            // "2 ideas" at the start of a sentence becomes "Two ideas", but a
            // list number stays: "1. Buy milk", "2) Call Sam", and inline
            // after a colon or between items, "bring: 1) milk, 2) bread".
            let atSentenceStart = previous.word.isEmpty && previous.startsSentence
            if after.first == ")" { continue }
            if after.first == ".",
               atSentenceStart || before.hasSuffix(": ") || before.hasSuffix(", ") || before.hasSuffix("; ")
            {
                continue
            }
            let replacement = atSentenceStart && capitalizingSentenceStarts
                ? spelled.prefix(1).uppercased() + spelled.dropFirst()
                : spelled
            // The styler capitalised the word after a sentence-start figure
            // ("2 Ideas came up"); once the figure is a word, the capital
            // belongs to it: "Two ideas came up". Only a word the text had in
            // lowercase before styling: "2 English books", "2 Paris hotels"
            // keep theirs.
            if atSentenceStart, takesBackCapital(after, wasLowercase: wasLowercase) {
                let at = NSRange(location: match.range.upperBound + 1, length: 1)
                result = result.replacingCharacters(in: at, with: result.substring(with: at).lowercased()) as NSString
            }
            result = result.replacingCharacters(in: match.range, with: replacement) as NSString
        }
        return result as String
    }

    /// The words `text` writes in lowercase right after a figure from one to
    /// nine ("2 ideas"), read before styling, which capitalises the one after
    /// a sentence-start figure. `wordsForFigures` takes back only those
    /// capitals.
    static func lowercaseAfterFigures(in text: String) -> Set<String> {
        guard let wordAfterFigure else { return [] }
        let ns = text as NSString
        return Set(wordAfterFigure.matches(in: text, range: NSRange(location: 0, length: ns.length))
            .map { ns.substring(with: $0.range(at: 1)) })
    }

    private static let wordAfterFigure = try? NSRegularExpression(
        pattern: #"(?<![\p{L}\p{N}])[1-9] (\p{Ll}+)(?![\p{L}])"#
    )

    /// Whether `after` opens with one space and a capitalised word, such as
    /// "Ideas", that `wasLowercase` before styling and is not "I", an
    /// acronym, a weekday or a month.
    private static func takesBackCapital(_ after: String, wasLowercase: (String) -> Bool) -> Bool {
        guard after.first == " " else { return false }
        let rest = after.dropFirst()
        let word = String(rest.prefix { $0.isLetter })
        guard word.count >= 2, word.first?.isUppercase == true,
              word.dropFirst().allSatisfy(\.isLowercase) else { return false }
        if let next = rest.dropFirst(word.count).first, next == "'" || next == "’" { return false }
        let lower = word.lowercased()
        return !calendarWords.contains(lower) && !monthWords.contains(lower) && wasLowercase(lower)
    }

    /// A digit from 1 to 9 not touching letters, other digits, or the marks
    /// that make a figure part of something else (a decimal point, a time's
    /// colon, a slash, a currency or percent sign, a hyphenated code).
    private static let figurePattern = try? NSRegularExpression(
        pattern: #"(?<![\p{L}\p{N}.,:/$€£¥#+\-–_@'’°%\x{E000}-\x{F8FF}])[1-9](?![\p{L}\p{N}%°$€£¥:/_@'’+\-–\x{E000}-\x{F8FF}]|[.,]\p{N})"#
    )

    private struct Neighbour {
        let word: String
        /// Only a single space separates it from the figure.
        let joinedBySpace: Bool
        /// Nothing but sentence punctuation, or the start of the text, before
        /// it. With no word (`word` empty), whether the figure starts one.
        let startsSentence: Bool
    }

    private static func isWordCharacter(_ character: Character) -> Bool {
        character.isLetter || character == "'" || character == "’"
    }

    /// The word right before the figure, with what sits between them.
    private static func lastWord(in before: String) -> Neighbour {
        let characters = Array(before)
        var end = characters.count
        while end > 0, characters[end - 1] == " " { end -= 1 }
        let gap = characters.count - end
        var start = end
        while start > 0, isWordCharacter(characters[start - 1]) { start -= 1 }
        let word = String(characters[start..<end])
        // No word right before: a sentence break, or the start of the text.
        guard !word.isEmpty, gap == 1 else {
            let startsSentence = end == 0 || ".!?\n".contains(characters[end - 1])
            return Neighbour(word: "", joinedBySpace: false, startsSentence: startsSentence)
        }
        var rest = start
        while rest > 0, characters[rest - 1] == " " { rest -= 1 }
        let startsSentence = rest == 0 || ".!?\n".contains(characters[rest - 1])
        return Neighbour(word: word, joinedBySpace: true, startsSentence: startsSentence)
    }
}
