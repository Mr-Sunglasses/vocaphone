import Foundation

/// The full stops that do not end a sentence: abbreviations and ellipses.
///
/// Capitalizing after every full stop turned "pears, etc. and then" into
/// "pears, etc. And then" and "wait... maybe" into "wait... Maybe". The
/// styler consults this before it adds a capital, and only ever declines to
/// *add* one: a capital the speech engine wrote after "etc." stays, because
/// there the abbreviation really did end the sentence.
///
/// Dotted initialisms ("p.m.", "e.g.", "U.S.") are usually already hidden by
/// ``ProtectedSpans`` before the styler looks; they are listed here as well so
/// the answer does not depend on that.
///
/// Not the keyboard's typing table (`SentenceBoundary` in the keyboard
/// target). That one may skip a capital after "Inc.", "Co." or "p." because a
/// typist who wanted one presses Shift; nobody corrects a dictation as it is
/// written, so this list keeps only forms that almost never end a sentence.
///
/// Ported from VocaMac's `SentenceAbbreviations`, and the same as
/// `SentenceAbbreviations` in android/.../core/SentenceAbbreviations.kt. Both
/// are checked by `assets/dictation/capitals.json`.
enum SentenceAbbreviations {
    /// Abbreviations written with a final dot, lowercased. Only forms that
    /// rarely end a sentence and are never ordinary words once the dot is
    /// gone: "no." and "min." are left out because "No. That's wrong." and
    /// "Give it a min. Then…" are as likely.
    static let words: Set<String> = [
        "e.g.", "i.e.", "etc.", "vs.", "approx.", "a.m.", "p.m.", "cf.", "fig.", "al.",
        "mr.", "mrs.", "ms.", "dr.", "prof.", "st.", "sr.", "jr.",
    ]

    /// Titles that lead into a name ("Dr. Patel"): a full stop after one never
    /// ends a sentence, whatever is capitalized after it.
    static let titles: Set<String> = ["mr", "mrs", "ms", "dr", "st", "vs", "prof", "sr", "jr"]

    private static let openers: Set<Character> = ["(", "[", "\"", "'", "“", "‘"]

    /// Whether `word`, the text from the last whitespace up to and including
    /// a terminal mark, ends in a dot that is not a sentence end: a listed
    /// abbreviation, an initialism ("U.S.", "e.g."), or an ellipsis.
    static func isNonTerminal(_ word: Substring) -> Bool {
        var trimmed = word
        while let first = trimmed.first, openers.contains(first) { trimmed = trimmed.dropFirst() }
        guard trimmed.last == "." else { return false }
        // "wait..." — the thought trails off; what follows need not start a sentence.
        if trimmed.hasSuffix("..") { return true }
        let lowered = trimmed.lowercased()
        if words.contains(lowered) { return true }
        return isInitialism(lowered)
    }

    /// The word ending at `index` (inclusive) in `characters`, back to the
    /// previous whitespace.
    static func isNonTerminal(_ characters: [Character], endingAt index: Int) -> Bool {
        var start = index
        while start > 0, !characters[start - 1].isWhitespace { start -= 1 }
        return isNonTerminal(Substring(String(characters[start...index])))
    }

    /// Whether the word whose full stop is at `index` is one of ``titles``.
    static func isTitle(_ characters: [Character], endingAt index: Int) -> Bool {
        var start = index
        while start > 0, !characters[start - 1].isWhitespace { start -= 1 }
        var word = Substring(String(characters[start..<index]))
        while let first = word.first, openers.contains(first) { word = word.dropFirst() }
        return titles.contains(word.lowercased())
    }

    /// Single letters each followed by a dot, two or more: "u.s.", "e.g.".
    private static func isInitialism(_ word: String) -> Bool {
        let characters = Array(word)
        guard characters.count >= 4, characters.count.isMultiple(of: 2) else { return false }
        for (offset, character) in characters.enumerated() {
            if offset.isMultiple(of: 2) {
                guard character.isLetter else { return false }
            } else {
                guard character == "." else { return false }
            }
        }
        return true
    }
}
