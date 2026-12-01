import Foundation

/// Writes the English pronoun "I" with its capital: "i think i'll go" →
/// "I think I'll go".
///
/// The styler already does this for text styled on the device. This is for
/// text a gateway styled, which the styler never sees (`DictatedTranscript`
/// step 5). English only: the caller decides that, because "i" is an
/// article in Italian and a preposition in Danish.
///
/// Ported from VocaMac's `PronounCasing`, and the same as `PronounCasing` in
/// android/.../core/PronounCasing.kt. Both are checked by
/// `assets/dictation/capitals.json`.
enum PronounCasing {
    /// "i", "i'm", "i'll", "i've", "i'd" as whole words. Not "i.e.", "i)" (a
    /// list marker), "i-th", a path ("src/i") or an identifier ("i_count").
    private static let expression = try? NSRegularExpression(
        pattern: #"(?<![\p{L}\p{N}.'’\-/_])i(?=(?:['’](?:m|ll|ve|d))?(?![\p{L}\p{N}'’\-/_)])(?!\.\p{L}))"#
    )

    /// `text` with each standalone lowercase "i" capitalized. Addresses,
    /// decimals and initialisms are masked first (``ProtectedSpans``), so
    /// "i@example.com" keeps its "i".
    static func capitalizingPronoun(_ text: String) -> String {
        guard text.contains("i"), let expression else { return text }
        let spans = ProtectedSpans.mask(text)
        let masked = spans.text
        let result = NSMutableString(string: masked)
        let matches = expression.matches(in: masked, range: NSRange(location: 0, length: result.length))
        guard !matches.isEmpty else { return text }
        for match in matches.reversed() {
            result.replaceCharacters(in: match.range, with: "I")
        }
        return spans.restore(result as String)
    }
}
