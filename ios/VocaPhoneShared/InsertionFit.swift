import Foundation
import UIKit

/// Fits a finished dictation to the sentence it lands in, from the text either
/// side of the cursor and the kind of field.
///
/// Dictation is styled as if every dictation were a new sentence: a capital
/// first word and a closing full stop. Dropped into the middle of one, that
/// reads "I think That works. the plan". Three rules, each one-sided, put it
/// right; when the field says nothing, or something ambiguous, the text is left
/// as the style made it, which is a new sentence:
///
/// - Mid-sentence, the first word loses its capital, but only when it is one
///   of the everyday words that are never a name ("That", "And", "We"). A name,
///   "I", an acronym and the user's own words keep theirs.
/// - Before text that goes on in lowercase, a one-sentence dictation's full
///   stop goes. A "?", a "!", an ellipsis and an abbreviation's dot stay.
/// - A one-line field (a search box, a subject) gets no line breaks, and a
///   single sentence loses its full stop.
///
/// The spacing either side is `TextInsertion.prepare`'s; this changes only the
/// words. Ported from VocaMac's `InsertionFit`, without its chat-register
/// mirroring and its tagger, and the same as `InsertionFit` in
/// android/.../core/InsertionFit.kt. Both are checked by
/// `assets/dictation/insertion_fit.json`.
enum InsertionFit {
    enum Field: String, Sendable {
        /// One line: a search box, an address bar, a form field.
        case singleLine
        case multiLine
        /// The field did not say.
        case unknown

        /// What a text field's traits say about it. iOS tells a keyboard no
        /// more than this: a search, go or next key, or a web-search or URL
        /// keyboard, is a one-line field. Messages, Notes and WhatsApp use the
        /// default return key and stay `unknown`, which changes nothing.
        init(keyboardType: UIKeyboardType?, returnKeyType: UIReturnKeyType?) {
            switch returnKeyType {
            case .search, .go, .google, .yahoo, .route, .join, .next:
                self = .singleLine
                return
            default:
                break
            }
            switch keyboardType {
            case .webSearch, .URL, .emailAddress: self = .singleLine
            default: self = .unknown
            }
        }
    }

    /// What the dictation's style and language allow.
    struct Style: Equatable, Sendable {
        /// Whether the style starts sentences with a capital. A capital is only
        /// ever taken back where the style put it.
        var capitalizes: Bool
        /// The everyday-word list is English; another language keeps its capital.
        var english: Bool
        /// Text that must arrive as saved: snippet expansions, vocabulary terms
        /// and replacements. Never recased, and its full stop stays.
        var protected: [String]

        init(capitalizes: Bool, english: Bool, protected: [String] = []) {
            self.capitalizes = capitalizes
            self.english = english
            self.protected = protected.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        }

        /// The fit for a dictation finished in `style`, or nil for Raw, which
        /// promises exactly what the model returned.
        static func dictation(
            style: WritingStyle,
            language: String,
            text: String,
            protected: [String],
            isDictionaryWord: (String) -> Bool = { _ in false }
        ) -> Style? {
            guard style != .raw else { return nil }
            return Style(
                capitalizes: style != .veryCasual,
                english: TranscriptRepair.isEnglish(text, language: language, isDictionaryWord: isDictionaryWord),
                protected: protected
            )
        }
    }

    /// The characters of context the rules look at. iOS hands the keyboard its
    /// own window, often shorter; Android reads exactly this much.
    static let beforeLength = 200
    static let afterLength = 8

    /// `text` fitted to land between `before` and `after`, either nil when the
    /// field would not say. `text` is expected trimmed.
    static func fit(_ text: String, before: String?, after: String?, field: Field, style: Style) -> String {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return text }
        var result = text
        var protected = style.protected
        if field == .singleLine {
            // The user's text is compared as it now reads: on one line.
            protected = protected.map(flatteningLines)
            result = fittingOneLine(result, protected: protected)
        }
        if style.capitalizes, style.english, let before, continuesSentence(after: before, text: result) {
            result = lowercasingFirstWord(result, protected: protected)
        }
        if let after {
            result = droppingStopBeforeContinuation(result, before: after, protected: protected)
        }
        return result
    }

    // MARK: - One-line fields

    /// A paragraph break becomes a space: a line break would split the text or
    /// submit the form. A single sentence loses its full stop.
    static func fittingOneLine(_ text: String, protected: [String]) -> String {
        var result = flatteningLines(text)
        if isOneSentence(result) {
            result = strippingFullStop(result, protected: protected.map(flatteningLines))
        }
        return result
    }

    /// Line breaks, and the spaces around them, as one space; trimmed.
    private static func flatteningLines(_ text: String) -> String {
        text.replacingOccurrences(of: "[ \\t]*\\R+[ \\t]*", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    // MARK: - The sentence before the cursor

    /// Whether text placed after `before` is inside a sentence under way:
    /// after a letter, a digit, a comma or a semicolon, or after a dot that
    /// belongs to its word ("e.g.", "etc.", an ellipsis). Not after a colon,
    /// a sentence end, a line break, an opening bracket or quote, or nothing.
    static func continuesSentence(after before: String, text: String) -> Bool {
        guard let first = text.first, first.isLetter || first.isNumber else { return false }
        guard let last = before.last else { return false }
        if last.isNewline { return false }
        if last.isWhitespace {
            var trimmed = Substring(before)
            while let end = trimmed.last, end == " " || end == "\t" { trimmed = trimmed.dropLast() }
            return continues(at: trimmed)
        }
        if openingMarks.contains(last) || isOpeningQuote(at: before) { return false }
        return continues(at: Substring(before))
    }

    private static func continues(at before: Substring) -> Bool {
        var trimmed = before
        while let last = trimmed.last, closingMarks.contains(last) || last == "\"" || last == "'" {
            trimmed = trimmed.dropLast()
        }
        guard let last = trimmed.last else { return false }
        if last.isLetter || last.isNumber || last == "," || last == ";" { return true }
        guard last == "." else { return false }
        let word = trimmed.split(whereSeparator: \.isWhitespace).last ?? ""
        return SentenceAbbreviations.isNonTerminal(word)
    }

    /// A straight quote with nothing or a space before it opens a quotation.
    private static func isOpeningQuote(at before: String) -> Bool {
        guard let last = before.last, last == "\"" || last == "'" else { return false }
        guard let previous = before.dropLast().last else { return true }
        return previous.isWhitespace || openingMarks.contains(previous)
    }

    private static let openingMarks: Set<Character> = ["(", "[", "{", "“", "‘", "«", "¿", "¡"]
    private static let closingMarks: Set<Character> = [")", "]", "}", "”", "’", "»"]

    // MARK: - Case

    /// The first word in lowercase when it is a capitalized everyday word and
    /// not the start of the user's own text.
    static func lowercasingFirstWord(_ text: String, protected: [String]) -> String {
        guard let start = text.firstIndex(where: { !$0.isWhitespace }), text[start].isLetter else { return text }
        let rest = text[start...]
        if protected.contains(where: { startsWith(rest, $0) }) { return text }
        let end = rest.firstIndex { !($0.isLetter || $0 == "'" || $0 == "’") } ?? text.endIndex
        let word = String(text[start..<end])
        guard let lowered = lowercasedIfEveryday(word) else { return text }
        return text.replacingCharacters(in: start..<end, with: lowered)
    }

    /// `text` begins with `phrase`, ending at a word boundary.
    private static func startsWith(_ text: Substring, _ phrase: String) -> Bool {
        let trimmed = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, text.hasPrefix(trimmed) else { return false }
        let next = text.dropFirst(trimmed.count).first
        return next.map { !($0.isLetter || $0.isNumber) } ?? true
    }

    /// The word lowercased when it is a capitalized everyday word, else nil.
    /// "I", its contractions and an all-capitals word never qualify.
    private static func lowercasedIfEveryday(_ word: String) -> String? {
        guard let first = word.first, first.isUppercase,
              !word.dropFirst().contains(where: \.isUppercase) else { return nil }
        let lowered = word.lowercased()
        let stem = lowered.replacingOccurrences(of: "’", with: "'")
        let base = stem.split(separator: "'").first.map(String.init) ?? stem
        guard base != "i", everydayWords.contains(base) else { return nil }
        return lowered
    }

    // MARK: - Full stop before the rest of a sentence

    /// "I think |the plan works" + "We should ship." reads "we should ship the
    /// plan works", not "…ship. the plan works": when the text after the cursor
    /// goes on in lowercase, a one-sentence dictation is the middle of a
    /// sentence, and its full stop goes.
    static func droppingStopBeforeContinuation(_ text: String, before after: String, protected: [String]) -> String {
        guard let next = after.first(where: { !$0.isWhitespace || $0.isNewline }),
              next.isLetter, next.isLowercase else { return text }
        var trimmed = text
        var trailing = ""
        while let last = trimmed.last, last == " " || last == "\t" {
            trailing.insert(last, at: trailing.startIndex)
            trimmed.removeLast()
        }
        guard isOneSentence(trimmed) else { return text }
        let stripped = strippingFullStop(trimmed, protected: protected)
        return stripped == trimmed ? text : stripped + trailing
    }

    /// `text` without its closing full stop, unless the dot belongs to its word
    /// ("p.m.", "etc.", "...") or to the user's own text.
    private static func strippingFullStop(_ text: String, protected: [String]) -> String {
        guard text.count > 1, text.hasSuffix(".") else { return text }
        let lastWord = text.split(whereSeparator: \.isWhitespace).last ?? ""
        if SentenceAbbreviations.isNonTerminal(lastWord) { return text }
        if protected.contains(where: { phrase in
            let trimmed = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.hasSuffix(".") && text.hasSuffix(trimmed)
        }) { return text }
        return String(text.dropLast())
    }

    /// No sentence end before the last character: no ".", "!" or "?" followed
    /// by a space and more text. A dot that belongs to its word ("Dr.", "e.g.",
    /// an ellipsis; `SentenceAbbreviations`) ends no sentence.
    private static func isOneSentence(_ text: String) -> Bool {
        let characters = Array(text)
        let closers: Set<Character> = ["\"", "'", "”", "’", ")"]
        var index = 0
        while index < characters.count {
            let mark = characters[index]
            if mark == "." || mark == "!" || mark == "?",
               !(mark == "." && SentenceAbbreviations.isNonTerminal(characters, endingAt: index)) {
                var next = index + 1
                while next < characters.count, closers.contains(characters[next]) { next += 1 }
                var spaces = next
                while spaces < characters.count, characters[spaces].isWhitespace { spaces += 1 }
                if spaces > next, spaces < characters.count { return false }
            }
            index += 1
        }
        return true
    }

    // MARK: - Everyday words

    /// Everyday English words that are never a name, so lowering their capital
    /// mid-sentence is safe. Deliberately closed: a word missing here keeps its
    /// capital, which is what happens without this rule. "May" and "Will" are
    /// left out: a month and a name as often as a verb. VocaMac's list; the
    /// fixture holds the same list, so the two ports cannot drift.
    static let everydayWords: Set<String> = [
        // Articles, determiners, pronouns
        "a", "an", "the", "this", "that", "these", "those", "some", "any", "all", "each", "every", "no",
        "both", "either", "neither", "few", "many", "much", "more", "most", "less", "other", "another",
        "such", "what", "which", "who", "whom", "whose", "whatever", "whichever", "whoever",
        "we", "you", "he", "she", "it", "they", "me", "us", "him", "her", "them", "my", "your", "his",
        "its", "our", "their", "mine", "yours", "ours", "theirs", "myself", "yourself", "itself",
        "ourselves", "themselves", "someone", "something", "anyone", "anything", "everyone",
        "everything", "nobody", "nothing", "there", "here", "one",
        // Conjunctions and prepositions
        "and", "but", "or", "nor", "so", "yet", "for", "because", "since", "although", "though",
        "while", "whereas", "unless", "until", "if", "when", "whenever", "where", "wherever", "whether",
        "as", "than", "then", "after", "before", "once", "of", "to", "in", "on", "at", "by", "with",
        "without", "from", "into", "onto", "about", "above", "below", "under", "over", "between",
        "among", "through", "during", "against", "toward", "towards", "upon", "within", "around",
        "like", "plus", "via", "per", "instead", "including", "except", "unlike",
        // Auxiliaries and common verbs
        "is", "are", "was", "were", "be", "been", "being", "am", "do", "does", "did", "done", "have",
        "has", "had", "having", "would", "shall", "should", "can", "could", "might",
        "must", "need", "needs", "let", "lets", "get", "gets", "got", "make", "makes", "made", "go",
        "goes", "going", "went", "come", "comes", "came", "take", "takes", "took", "see", "saw", "seen",
        "know", "knew", "think", "thought", "say", "said", "says", "tell", "told", "want", "wants",
        "wanted", "look", "looks", "use", "used", "try", "tried", "keep", "kept", "give", "gave",
        "send", "sent", "check", "add", "fix", "put", "run", "start", "stop", "seems", "feel", "feels",
        "works", "work", "worked", "sounds", "sound", "means", "mean", "meant",
        // Adverbs and fillers people start with
        "also", "just", "only", "even", "still", "already", "again", "maybe", "perhaps", "probably",
        "actually", "really", "basically", "honestly", "anyway", "anyways", "otherwise", "however",
        "therefore", "thus", "hence", "now", "soon", "later", "today", "tomorrow",
        "yesterday", "tonight", "always", "never", "often", "sometimes", "usually", "not", "very",
        "too", "quite", "pretty", "rather", "almost", "especially", "definitely", "hopefully",
        "obviously", "apparently", "yes", "yeah", "yep", "nope", "ok", "okay", "sure", "well", "oh",
        "hey", "hi", "hello", "thanks", "thank", "please", "sorry", "how", "why", "lol", "haha",
        // Common nouns and adjectives a continuation opens with
        "good", "great", "fine", "nice", "cool", "new", "old", "first", "next", "last", "same",
        "different", "better", "best", "little", "lot", "lots", "bit", "time", "way", "thing",
        "things", "people", "day", "week", "half", "whole",
    ]
}
