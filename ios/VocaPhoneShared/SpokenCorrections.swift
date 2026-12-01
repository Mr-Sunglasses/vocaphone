import Foundation

/// Keeps only the corrected value when a speaker fixes themselves mid-sentence:
/// "let's do it tomorrow, oh, no, Wednesday" becomes "let's do it Wednesday".
///
/// A correction is three parts: the value said first, an explicit cue ("no",
/// "or no", "wait", "sorry", "I mean", "actually", "make that", …), and the
/// replacement. Both values must be the same kind of thing — a day
/// ("tomorrow", "Wednesday", "next Friday"), a month, or a number or time
/// ("5", "6 pm", "3:30", "fifteen minutes") — so an ordinary "no" is never
/// taken for a correction: in "Monday no problem" the word after "no" is not
/// a day. A question before the cue ("tomorrow? No, Wednesday") is an answer,
/// not a correction; a negative clause ("I can't do Monday, no, Tuesday
/// works") is left alone, since there "no" agrees; a line break or a full
/// stop between the values ends the chance, unless the replacement is a
/// fragment that ends its own sentence ("…tomorrow. Sorry, actually
/// Wednesday."). Cues that are everyday words ("no", "wait") count only when
/// punctuation sets them off on both sides, which is how an engine writes a
/// speaker correcting themselves.
///
/// The conservative half of VocaMac's corrections: its `SpokenCorrectionResolver`,
/// English only (its other languages' cues and day names are left out, since
/// the phone runs this only on English text), with "um" and "uh" allowed
/// where it allows "oh" before the cue, since the phone resolves before
/// filler removal. Looser corrections ("send it to
/// John, no, Mary"), which VocaMac leaves to `ChangeOfMindResolver` and its
/// cleanup model, stay as spoken. Mirrors Android's `SpokenCorrections`; both
/// read `assets/dictation/spoken_corrections.json`.
enum SpokenCorrections {

    /// `text` with its corrections resolved when it is English, or `text`.
    static func resolve(
        _ text: String,
        language: String,
        isDictionaryWord: (String) -> Bool
    ) -> String {
        guard TranscriptRepair.isEnglish(text, language: language, isDictionaryWord: isDictionaryWord) else {
            return text
        }
        return resolve(text)
    }

    /// `text` with its corrections resolved, whatever language it is in.
    static func resolve(_ text: String) -> String {
        guard let expression else { return text }
        var result = text
        // Repeatedly, since one sentence can correct itself twice, and each
        // replacement shifts everything after it.
        for _ in 0..<8 {
            let ns = result as NSString
            let matches = expression.matches(in: result, range: NSRange(location: 0, length: ns.length))
            var found: NSTextCheckingResult?
            for match in matches where isCorrection(match, in: ns) {
                found = match
                break
            }
            guard let match = found else { break }
            let first = ns.substring(with: match.range(withName: "first"))
            let said = ns.substring(with: match.range(withName: "replacement"))
            let replacement = carryingLeadingWords(from: first, to: said) + (carriedUnit(from: first, to: said) ?? "")
            result = ns.replacingCharacters(in: match.range(withName: "correction"), with: replacement)
        }
        return result
    }

    /// "at 5, no, 6" → "at 6"; "next Monday, no, Tuesday" → "next Tuesday";
    /// "by Monday, no, next Tuesday" → "by next Tuesday". The preposition and
    /// the day modifier carry separately: a replacement that brings its own
    /// "next" still keeps the "by" the deadline was set with. One that brings
    /// its own preposition ("in March, no, by April") is kept as said.
    private static func carryingLeadingWords(from first: String, to replacement: String) -> String {
        let said = leading(replacement)
        guard said.prepositions.isEmpty else { return replacement }
        let earlier = leading(first)
        let modifiers = said.modifiers.isEmpty ? earlier.modifiers : said.modifiers
        let carried = earlier.prepositions + modifiers
        guard !carried.isEmpty else { return replacement }
        return (carried + said.rest).joined(separator: " ")
    }

    private static func leading(_ value: String) -> (prepositions: [String], modifiers: [String], rest: [String]) {
        var prepositions: [String] = []
        var modifiers: [String] = []
        var rest: [String] = []
        for word in value.split(separator: " ") {
            let lowered = word.lowercased()
            if rest.isEmpty, modifiers.isEmpty, articles.contains(lowered) {
                prepositions.append(String(word))
            } else if rest.isEmpty, dayModifiers.contains(lowered) {
                modifiers.append(String(word))
            } else {
                rest.append(String(word))
            }
        }
        return (prepositions, modifiers, rest)
    }

    // MARK: - Checks

    private static func isCorrection(_ match: NSTextCheckingResult, in text: NSString) -> Bool {
        let first = text.substring(with: match.range(withName: "first"))
        let replacement = text.substring(with: match.range(withName: "replacement"))
        guard let firstKind = kind(of: first), firstKind == kind(of: replacement),
              first.lowercased() != replacement.lowercased(),
              carriedUnit(from: first, to: replacement) != nil else { return false }
        // A full stop between the values is a pause the engine wrote as a
        // sentence end ("Let's meet tomorrow. Sorry, actually yesterday.")
        // only when the replacement is a fragment that ends its own sentence:
        // "We need 2. Sorry, 3 of us can't make it." is an apology, then a
        // new sentence.
        let firstEnd = match.range(withName: "first").upperBound
        let gap = text.substring(with: NSRange(
            location: firstEnd,
            length: match.range(withName: "replacement").location - firstEnd
        ))
        if endsASentence(gap) {
            let after = text.substring(from: match.range(withName: "replacement").upperBound)
                .drop { $0 == " " || $0 == "\t" }
            guard after.isEmpty || after.first.map({ ".!\n".contains($0) }) == true else { return false }
        }
        // A value that is only part of a number: "1,2|00, no, 2|,000",
        // "two hundred and |fifty". Correcting it would type a quantity
        // nobody said.
        let before = text.substring(to: match.range(withName: "correction").location)
        let after = text.substring(from: match.range(withName: "replacement").upperBound)
        if continuesANumber(before: before) || continuesANumber(after: after) { return false }
        // Only the clause the first value sits in: from the last sentence end.
        return !containsNegation(clause(before: before))
    }

    /// Whether `before` ends in part of a number the value continues.
    private static func continuesANumber(before: String) -> Bool {
        let trimmed = before.reversed().drop { $0 == " " || $0 == "\t" }
        guard let last = trimmed.first else { return false }
        if last.isNumber { return true }
        // "1," of "1,200", "1/" of "1/2", "9-" of "9-5": a separator straight
        // after a digit, no space.
        if trimmed.count == before.count, numberJoins.contains(last),
           trimmed.dropFirst().first?.isNumber == true { return true }
        let words = before.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        guard let word = words.last.map(String.init) else { return false }
        if numberWords.contains(word) { return true }
        if word == "and" || word == "point", words.count >= 2 {
            let previous = String(words[words.count - 2])
            return numberWords.contains(previous) || previous.last?.isNumber == true
        }
        return false
    }

    /// What joins two digits into one value: thousands, decimals, times,
    /// fractions and ranges ("1,200", "2.5", "3:30", "1/2", "9-5").
    private static let numberJoins: Set<Character> = [",", ".", ":", "/", "-", "–"]

    /// Whether `after` carries on the number the replacement starts.
    private static func continuesANumber(after: String) -> Bool {
        let characters = Array(after)
        if characters.count >= 2, numberJoins.contains(characters[0]), characters[1].isNumber { return true }
        let words = after.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "'" })
        guard let word = words.first.map(String.init), after.first == " " || after.first == "\t" else {
            return false
        }
        if numberWords.contains(word) || word.first?.isNumber == true { return true }
        if word == "and" || word == "point", words.count >= 2 {
            let next = String(words[1])
            return numberWords.contains(next) || next.first?.isNumber == true
        }
        return false
    }

    /// The clause `before` ends in: from its last sentence end. A full stop
    /// in an abbreviation or a time ("5 p.m.", "Dr.", "e.g.") does not end
    /// one, so "I can't meet at 5 p.m. on Monday, no, Tuesday works" still
    /// reads its "can't".
    private static func clause(before: String) -> String {
        let characters = Array(before)
        var start = characters.count
        while start > 0 {
            let character = characters[start - 1]
            if character == "\n" || character == "!" || character == "?" { break }
            if character == ".", endsASentence(characters, at: start - 1) { break }
            start -= 1
        }
        return String(characters[start...])
    }

    private static func endsASentence(_ characters: [Character], at index: Int) -> Bool {
        if index + 1 < characters.count, !characters[index + 1].isWhitespace { return false }
        var start = index
        while start > 0, !characters[start - 1].isWhitespace { start -= 1 }
        let token = String(characters[start...index]).lowercased()
        let body = token.dropLast()
        if body.contains(".") { return false }
        if body.count == 1, body.first?.isLetter == true { return false }
        return !abbreviations.contains(token)
    }

    /// Titles and Latin shorthand whose full stop is not a sentence's.
    static let abbreviations: Set<String> = [
        "mr.", "mrs.", "ms.", "dr.", "st.", "jr.", "sr.", "vs.", "etc.", "approx.", "no.", "prof.",
    ]

    /// The unit or time of day the first value had and the replacement left
    /// out, to carry over: "15 minutes, no, 20" is "20 minutes", "5 pm, no, 6"
    /// is "6 pm". Empty when there is nothing to carry; nil when carrying it
    /// would take a different form ("1 minute, no, 2" needs "minutes"), and
    /// the correction is left as said rather than guessed.
    private static func carriedUnit(from first: String, to replacement: String) -> String? {
        guard unit(of: replacement) == nil, let carried = unit(of: first) else { return "" }
        let word = carried.trimmingCharacters(in: .whitespaces).lowercased()
        let one = ["1", "one"].contains(replacement.split(separator: " ").last.map { $0.lowercased() } ?? "")
        if singularUnits.contains(word) != one, singularUnits.contains(word) || pluralUnits.contains(word) {
            return nil
        }
        return carried
    }

    /// The unit a value ends in, as written with the space before it.
    private static func unit(of value: String) -> String? {
        guard let unitPattern,
              let match = unitPattern.firstMatch(in: value, range: NSRange(location: 0, length: (value as NSString).length))
        else { return nil }
        return (value as NSString).substring(with: match.range)
    }

    private static let unitPattern = try? NSRegularExpression(
        pattern: "(?i)[ \\t]*(?<![\\p{L}])(?:a\\.?m\\.?|p\\.?m\\.?|o'clock|minutes?|mins?|hours?|days?|weeks?|percent|%)$"
    )

    private static let singularUnits: Set<String> = ["minute", "min", "hour", "day", "week"]
    private static let pluralUnits: Set<String> = ["minutes", "mins", "hours", "days", "weeks"]

    /// A full stop between the value and its replacement. An ellipsis
    /// ("tomorrow… no, Wednesday") is a hesitation, not a sentence end.
    private static func endsASentence(_ gap: String) -> Bool {
        gap.replacingOccurrences(of: "…", with: "")
            .replacingOccurrences(of: "\\.{2,}", with: "", options: .regularExpression)
            .contains { ".!?".contains($0) }
    }

    private enum Kind { case day, month, number }

    private static func kind(of value: String) -> Kind? {
        let words = value.lowercased().split(separator: " ").map(String.init)
        var core: String?
        for word in words.reversed() where !articles.contains(word) && !dayModifiers.contains(word) {
            core = word
            break
        }
        guard let core else { return nil }
        if days.contains(core) { return .day }
        if months.contains(core) { return .month }
        // "twenty-five" is two number words.
        for word in words {
            if word.first?.isNumber == true { return .number }
            for part in word.split(separator: "-") where numberWords.contains(String(part)) { return .number }
        }
        return nil
    }

    private static func containsNegation(_ clause: String) -> Bool {
        let words = clause.lowercased()
            .replacingOccurrences(of: "’", with: "'")
            .components(separatedBy: CharacterSet.letters.union(CharacterSet(charactersIn: "'")).inverted)
        for word in words where negations.contains(word) || word.hasSuffix("n't") { return true }
        return false
    }

    // MARK: - Vocabulary

    static let days: Set<String> = [
        "today", "tomorrow", "yesterday", "tonight", "monday", "tuesday", "wednesday", "thursday",
        "friday", "saturday", "sunday", "weekend",
    ]

    static let months: Set<String> = [
        "january", "february", "march", "april", "may", "june", "july", "august", "september",
        "october", "november", "december",
    ]

    static let numberWords: Set<String> = [
        "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven",
        "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen",
        "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety",
        "hundred", "thousand", "million", "billion", "noon", "midnight",
    ]

    /// Allowed before a value and carried into the replacement.
    static let articles: Set<String> = ["the", "on", "at", "in", "by"]

    static let dayModifiers: Set<String> = ["next", "this", "last", "coming"]

    static let negations: Set<String> = [
        "not", "no", "never", "cannot", "can't", "won't", "don't", "doesn't", "didn't", "isn't", "aren't",
    ]

    /// Cue phrases, longest first so "or no" wins over "no".
    static let cues: [String] = [
        "no no", "oh no", "no wait", "wait no", "no actually", "actually no", "actually wait",
        "or no", "oh sorry", "or rather", "i mean", "make that", "scratch that",
        "no sorry", "sorry", "wait", "actually", "rather", "correction", "no",
    ]

    /// Cues that count only beside another cue: "sorry, sorry, not actually,
    /// yesterday". Alone, "Monday not actually Tuesday" says Tuesday is wrong.
    static let chainOnlyCues: [String] = ["not actually"]

    /// Cues that are also everyday words: "wait 5 minutes", "no Sunday
    /// hours". They only count when set off by punctuation on both sides.
    static let punctuatedCues: Set<String> = ["no", "wait"]

    // MARK: - Pattern

    /// Spaces and tabs only. A line break is structure — "deploy Monday" on
    /// one line and "no, Tuesday" on the next are two lines, not a
    /// correction — so no part of the pattern may cross one.
    private static let space = "[ \\t]"

    /// Longest first, then alphabetical, so both ports build the same pattern.
    private static func alternation(_ words: Set<String>) -> String {
        let sorted = words.sorted { $0.count != $1.count ? $0.count > $1.count : $0 < $1 }
        var escaped: [String] = []
        for word in sorted { escaped.append(NSRegularExpression.escapedPattern(for: word)) }
        return escaped.joined(separator: "|")
    }

    private static func value(_ group: String) -> String {
        let day = "(?:(?:" + alternation(dayModifiers) + ")" + space + "+)?(?:" + alternation(days) + ")"
        let month = alternation(months)
        // "six thousand", "eleven thirty", "5 million": a spoken number is
        // often several words. Taking only its last word as the value turned
        // "twenty five, no, thirty" into "twenty thirty".
        let numberWord = "(?:" + alternation(numberWords) + ")"
        // "1,200" whole, and "two hundred and fifty": a value is the whole
        // number said, never its last part.
        let number = "(?:(?:\\d{1,3}(?:,\\d{3})+(?:\\.\\d+)?|\\d+(?:[:.]\\d+)?)(?:" + space
            + "(?:hundred|thousand|million|billion))?"
            + "|" + numberWord + "(?:(?:" + space + "|-)" + numberWord + "|" + space + "+and" + space + "+"
            + numberWord + ")*)"
            + "(?:" + space + "*(?:a\\.?m\\.?|p\\.?m\\.?|o'clock|minutes?|mins?|hours?|days?|weeks?|percent|%))?"
        return "(?<\(group)>(?:(?:" + alternation(articles) + ")" + space + "+)?(?:" + day + "|" + month + "|" + number + "))"
    }

    private static func cuePattern(_ phrases: [String]) -> String {
        var alternatives: [String] = []
        for phrase in phrases {
            var parts: [String] = []
            for word in phrase.split(separator: " ") {
                parts.append(NSRegularExpression.escapedPattern(for: String(word)))
            }
            alternatives.append(parts.joined(separator: "[," + space + "]+"))
        }
        return alternatives.joined(separator: "|")
    }

    /// "<first value> [oh,] <cue> <replacement>", with the cue set off by
    /// commas, periods, dashes, or spaces — never a question mark. A cue that
    /// is also an everyday word needs punctuation on both sides. The whole
    /// span is replaced by the replacement value.
    static let pattern: String = {
        var plainCues: [String] = []
        var punctuated: [String] = []
        for cue in cues {
            if punctuatedCues.contains(cue) { punctuated.append(cue) } else { plainCues.append(cue) }
        }
        let separators = "[,.;…—–\\-" + space + "]"
        let punctuation = space + "*[,.;…—–\\-]" + separators + "*"
        // "oh", and the hesitations repair would later drop: "tomorrow, um, no, Wednesday".
        let interjection = "(?:(?:oh|um|uh)[," + space + "]+)?"
        let plain = separators + "*" + interjection + "(?:" + cuePattern(plainCues) + ")(?![\\p{L}])" + separators + "+"
        let punctuatedCue = punctuation + interjection + "(?:" + cuePattern(punctuated) + ")(?![\\p{L}])" + punctuation
        // Two or more cues in a row ("sorry, actually", "sorry sorry not
        // actually"): a run of cues is never everyday speech, so any cue may
        // join one, without punctuation.
        let anyCue = "(?:" + cuePattern(cues + chainOnlyCues) + ")(?![\\p{L}])"
        let chain = separators + "*" + interjection + anyCue
            + "(?:" + separators + "+" + interjection + anyCue + ")+" + separators + "+"
        return "(?i)(?<![\\p{L}\\p{N}])(?<correction>" + value("first")
            + "(?:" + plain + "|" + punctuatedCue + "|" + chain + ")"
            + value("replacement") + ")(?![\\p{L}\\p{N}])"
    }()

    private static let expression = try? NSRegularExpression(pattern: pattern)
}
