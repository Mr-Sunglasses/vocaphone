import Foundation

/// Serbian in Latin letters, for people who write it that way.
///
/// Serbian is written in both alphabets and a model writes the one it learned:
/// TinyASR only Cyrillic. The thirty Cyrillic letters each have one Latin
/// spelling, so converting the finished transcript cannot add a mistake.
///
/// A choice of writing system, like ``ChineseScript``, so it applies to every
/// writing style, `raw` included. The Android port is `SerbianLatin.kt`; both
/// read `assets/dictation/serbian_latin.json`.
enum SerbianLatin {
    /// `text` with its Serbian in Latin letters. `language` is the one the model
    /// or the user named, which is wrong for part of a recording that switches
    /// languages. So "sr" settles it only while every letter is a Serbian one;
    /// otherwise a sentence is Serbian when it has a letter only Serbian uses,
    /// and none it does not. Macedonian shares those letters.
    ///
    /// Web addresses say nothing about the language and are never rewritten;
    /// neither is anything in `kept`. `finish` gets each converted part.
    static func apply(
        _ text: String,
        language: String,
        kept: [Range<String.Index>] = [],
        finish: (String) -> String = { $0 }
    ) -> String {
        let code = language.lowercased().prefix { $0 != "-" }
        guard code != "mk" else { return text }
        let scalars = Array(text.unicodeScalars)
        let places = Array(text.unicodeScalars.indices)
        let addresses = webAddress?.matches(in: text, range: NSRange(text.startIndex..., in: text))
            .compactMap { Range($0.range, in: text) } ?? []
        let inAddress = places.map { place in addresses.contains { $0.contains(place) } }
        let fixed = places.indices.map { index in
            inAddress[index] || kept.contains { $0.contains(places[index]) }
        }
        func letters(_ part: Range<Int>) -> [Unicode.Scalar] {
            part.filter { !inAddress[$0] }.map { scalars[$0] }
        }
        let whole = !letters(scalars.indices).contains(where: isForeign)
        let parts = whole ? [scalars.indices] : sentences(scalars, inAddress: inAddress)
        return parts.map { part in
            let letters = letters(part)
            let serbian = letters.contains(where: isOnlySerbian)
                || (whole && code == "sr" && letters.contains(where: isSerbian))
            guard serbian, !letters.contains(where: isForeign) else {
                var view = String.UnicodeScalarView()
                view.append(contentsOf: scalars[part])
                return String(view)
            }
            return finish(convert(scalars, part, fixed: fixed))
        }.joined()
    }

    /// "sr" when every letter of `text` is Serbian and one is only Serbian, else
    /// `language`. Asked of the model's own text, before a replacement can take
    /// the letter that says so.
    static func detect(_ text: String, language: String) -> String {
        let range = NSRange(text.startIndex..., in: text)
        let letters = webAddress?.stringByReplacingMatches(in: text, range: range, withTemplate: "") ?? text
        let serbian = !language.lowercased().hasPrefix("mk")
            && letters.unicodeScalars.contains(where: isOnlySerbian)
            && !letters.unicodeScalars.contains(where: isForeign)
        return serbian ? "sr" : language
    }

    /// Each sentence with the marks and quotes that close it; together they are all of the text.
    private static func sentences(_ text: [Unicode.Scalar], inAddress: [Bool]) -> [Range<Int>] {
        var parts: [Range<Int>] = []
        var start = 0
        var index = 0
        while index < text.count {
            var end = index + 1
            var closes = text[index] == "\n"
            if sentenceEnds.contains(text[index]) {
                while end < text.count, sentenceEnds.contains(text[end]) || closers.contains(text[end]) { end += 1 }
                closes = end == text.count || text[end].properties.isWhitespace
            }
            if inAddress[index] {
                end = index + 1
                closes = false
            }
            if closes {
                parts.append(start..<end)
                start = end
            }
            index = end
        }
        if start < text.count { parts.append(start..<text.count) }
        return parts
    }

    private static func convert(_ text: [Unicode.Scalar], _ part: Range<Int>, fixed: [Bool]) -> String {
        var output = String.UnicodeScalarView()
        for index in part {
            let letter = text[index]
            guard !fixed[index], let latin = letters[lowercased(letter)] else {
                output.append(letter)
                continue
            }
            if !letter.properties.isUppercase {
                output.append(contentsOf: latin.unicodeScalars)
            } else if inCapitals(text, index) {
                output.append(contentsOf: latin.uppercased().unicodeScalars)
            } else {
                // Љ is "Lj" in Љубав and "LJ" in ЉУБАВ.
                output.append(contentsOf: latin.prefix(1).uppercased().unicodeScalars)
                output.append(contentsOf: latin.dropFirst().unicodeScalars)
            }
        }
        return String(output)
    }

    private static func inCapitals(_ text: [Unicode.Scalar], _ index: Int) -> Bool {
        if index + 1 < text.count, text[index + 1].properties.isAlphabetic {
            return text[index + 1].properties.isUppercase
        }
        return index > 0 && text[index - 1].properties.isUppercase
    }

    private static func lowercased(_ letter: Unicode.Scalar) -> Unicode.Scalar {
        letter.properties.lowercaseMapping.unicodeScalars.first ?? letter
    }

    private static func isSerbian(_ letter: Unicode.Scalar) -> Bool {
        letters[lowercased(letter)] != nil
    }

    private static func isOnlySerbian(_ letter: Unicode.Scalar) -> Bool {
        onlySerbian.contains(lowercased(letter))
    }

    private static func isForeign(_ letter: Unicode.Scalar) -> Bool {
        (0x0400...0x04FF).contains(letter.value) && !isSerbian(letter)
    }

    private static let onlySerbian: Set<Unicode.Scalar> = ["ј", "љ", "њ", "ђ", "ћ", "џ"]
    private static let sentenceEnds: Set<Unicode.Scalar> = [".", "!", "?", "…"]
    private static let closers: Set<Unicode.Scalar> = ["\"", "'", "”", "“", "’", "»", ")", "]"]

    /// Without the mark after it, which may end the sentence.
    private static let webAddress = try? NSRegularExpression(
        pattern: "(?i:https?)://\\S*[^\\s.,;:!?…\"'”“’»)\\]]"
    )

    private static let letters: [Unicode.Scalar: String] = [
        "а": "a", "б": "b", "в": "v", "г": "g", "д": "d", "ђ": "đ",
        "е": "e", "ж": "ž", "з": "z", "и": "i", "ј": "j", "к": "k",
        "л": "l", "љ": "lj", "м": "m", "н": "n", "њ": "nj", "о": "o",
        "п": "p", "р": "r", "с": "s", "т": "t", "ћ": "ć", "у": "u",
        "ф": "f", "х": "h", "ц": "c", "ч": "č", "џ": "dž", "ш": "š",
    ]
}
