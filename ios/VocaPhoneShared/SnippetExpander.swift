import Foundation

protocol SnippetExpanding {
    func expand(in text: String, using snippets: [Snippet]) -> String
}

/// Expands every snippet trigger found in a finished transcript, in one pass.
///
/// One combined regex rather than looping snippet-by-snippet, so an expansion
/// that happens to contain another trigger is never itself re-expanded — a
/// second pass would see it as ordinary dictated text.
final class SnippetExpander: SnippetExpanding {
    func expand(in text: String, using snippets: [Snippet]) -> String {
        guard let (ordered, matches) = Self.matches(in: text, using: snippets) else { return text }

        var result = text
        // Reverse order, so replacing a later match never invalidates the
        // range of a match still waiting to be replaced.
        for match in matches.reversed() {
            guard let groupIndex = Self.matchedGroup(match), groupIndex - 1 < ordered.count,
                  let range = Range(match.range, in: result)
            else { continue }
            result.replaceSubrange(range, with: ordered[groupIndex - 1].expansion)
        }
        return result
    }

    /// Where the triggers `expand` would replace sit in `text`, found by the
    /// same pattern in the same single pass. For an earlier stage that must
    /// leave them exactly as they are.
    static func triggerRanges(in text: String, using snippets: [Snippet]) -> [Range<String.Index>] {
        guard let (_, matches) = matches(in: text, using: snippets) else { return [] }
        return matches.compactMap { Range($0.range, in: text) }
    }

    private static func matches(
        in text: String,
        using snippets: [Snippet]
    ) -> (ordered: [Snippet], matches: [NSTextCheckingResult])? {
        // A blank expansion is skipped rather than applied: the settings screen
        // will not save one, and a stored one would quietly delete its trigger
        // from every transcript, which is never what an empty field meant.
        let candidates = snippets.compactMap { snippet -> Snippet? in
            let trigger = snippet.trigger.trimmingCharacters(in: .whitespacesAndNewlines)
            let expansion = snippet.expansion.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trigger.isEmpty, !expansion.isEmpty else { return nil }
            var trimmed = snippet
            trimmed.trigger = trigger
            return trimmed
        }
        guard !candidates.isEmpty else { return nil }

        // Longest first, so "good morning team" wins over "good morning"
        // rather than the shorter trigger firing on a substring of it.
        let ordered = candidates.sorted { $0.trigger.count > $1.trigger.count }

        let pattern = ordered.map { "(\(Self.boundaryPattern(for: $0.trigger)))" }.joined(separator: "|")
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
        else { return nil }

        let nsText = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        guard !matches.isEmpty else { return nil }
        return (ordered, matches)
    }

    private static func matchedGroup(_ match: NSTextCheckingResult) -> Int? {
        for index in 1..<match.numberOfRanges where match.range(at: index).location != NSNotFound {
            return index
        }
        return nil
    }

    /// A trigger that starts or ends on a letter, digit, or underscore is
    /// bounded by ``word`` spelled out rather than by `\b`, so this matches
    /// the Android expander character for character — `\b` resolves against
    /// each engine's own idea of a word character, and the two do not agree.
    /// A trigger that starts or ends on punctuation — "->", ")))" — has no
    /// word character to bound, and `\b` would never fire beside it anyway;
    /// a non-whitespace lookaround matches it at either edge of the string as
    /// well as between words.
    ///
    /// Either may also stand right beside a ``CJKText`` letter, which is
    /// written with no space before or after it. A trigger that itself starts
    /// or ends on one may stand beside anything else.
    private static func boundaryPattern(for trigger: String) -> String {
        let escaped = NSRegularExpression.escapedPattern(for: trigger)
        let cjk = CJKText.pattern
        let left: String
        if trigger.first.map(CJKText.isCJK) ?? false {
            left = "(?<!\(cjk))"
        } else {
            left = "(?:" + (isWordCharacter(trigger.first) ? "(?<!\(Self.word))" : "(?<!\\S)") + "|(?<=\(cjk)))"
        }
        let right: String
        if trigger.last.map(CJKText.isCJK) ?? false {
            right = "(?!\(cjk))"
        } else {
            right = "(?:" + (isWordCharacter(trigger.last) ? "(?!\(Self.word))" : "(?!\\S)") + "|(?=\(cjk)))"
        }
        return left + escaped + right
    }

    /// Letters and digits in any script, plus the underscore.
    private static let word = "[\\p{L}\\p{N}_]"

    private static func isWordCharacter(_ character: Character?) -> Bool {
        guard let character else { return false }
        return character.isLetter || character.isNumber || character == "_"
    }
}

/// Chinese, Japanese and Korean letters, for telling where a word ends beside
/// them. They follow a word in another script with no space
/// ("我用open code寫的"), so a change between the two is a word boundary;
/// between two of them nothing says where a word ends, and none is assumed
/// (#470). The marks written on them count too: a voicing mark as its own
/// character, a variation selector. Mirrors `CjkText.kt`, range for range.
enum CJKText {
    private static let ranges: [ClosedRange<UInt32>] = [
        0x1100...0x11FF, 0x2E80...0x2FDF, 0x3005...0x3007, 0x3021...0x302F,
        0x3031...0x3035, 0x3038...0x303C, 0x3041...0x309A, 0x309D...0x309F,
        0x30A1...0x30FA, 0x30FC...0x30FF, 0x3105...0x318F, 0x31A0...0x31BF,
        0x31F0...0x31FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xA960...0xA97F,
        0xAC00...0xD7FF, 0xF900...0xFAFF, 0xFF66...0xFFDC, 0x16FE3...0x16FE3,
        0x16FF0...0x16FF1, 0x1AFF0...0x1B16F, 0x20000...0x3FFFD, 0xE0100...0xE01EF,
    ]

    /// The same letters as a regex class.
    static let pattern: String = {
        var classes = "["
        for range in ranges {
            let first = String(range.lowerBound, radix: 16)
            let last = String(range.upperBound, radix: 16)
            classes += "\\x{\(first)}-\\x{\(last)}"
        }
        return classes + "]"
    }()

    /// By its base letter, so a mark on it changes nothing.
    static func isCJK(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first?.value, scalar >= 0x1100 else { return false }
        return ranges.contains { $0.contains(scalar) }
    }
}
