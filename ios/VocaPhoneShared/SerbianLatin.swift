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
    static func apply(_ text: String, language: String) -> String {
        let code = language.lowercased().prefix { $0 != "-" }
        guard code != "mk" else { return text }
        let scalars = text.unicodeScalars
        if !scalars.contains(where: isForeign) {
            return code == "sr" || scalars.contains(where: isOnlySerbian) ? latin(text) : text
        }
        return sentences(text).map { sentence in
            let serbian = sentence.unicodeScalars.contains(where: isOnlySerbian)
                && !sentence.unicodeScalars.contains(where: isForeign)
            return serbian ? latin(sentence) : sentence
        }.joined()
    }

    /// Every Serbian Cyrillic letter in `text` as its Latin one, except in a web address.
    static func latin(_ text: String) -> String {
        let string = text as NSString
        var output = ""
        var cursor = 0
        for match in webAddress?.matches(in: text, range: NSRange(location: 0, length: string.length)) ?? [] {
            output += convert(string.substring(with: NSRange(location: cursor, length: match.range.location - cursor)))
            output += string.substring(with: match.range)
            cursor = match.range.location + match.range.length
        }
        return output + convert(string.substring(from: cursor))
    }

    /// Each sentence with the mark that ends it, so that joined they are the text again.
    private static func sentences(_ text: String) -> [String] {
        let scalars = Array(text.unicodeScalars)
        var parts = [String.UnicodeScalarView()]
        for (index, letter) in scalars.enumerated() {
            parts[parts.count - 1].append(letter)
            let closes = index + 1 == scalars.count || scalars[index + 1].properties.isWhitespace
            if letter == "\n" || (sentenceEnds.contains(letter) && closes) { parts.append(.init()) }
        }
        return parts.map { String($0) }
    }

    private static func convert(_ string: String) -> String {
        let text = Array(string.unicodeScalars)
        var output = String.UnicodeScalarView()
        for (index, letter) in text.enumerated() {
            guard let latin = letters[lowercased(letter)] else {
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

    private static func isOnlySerbian(_ letter: Unicode.Scalar) -> Bool {
        onlySerbian.contains(lowercased(letter))
    }

    private static func isForeign(_ letter: Unicode.Scalar) -> Bool {
        (0x0400...0x04FF).contains(letter.value) && letters[lowercased(letter)] == nil
    }

    private static let onlySerbian: Set<Unicode.Scalar> = ["ј", "љ", "њ", "ђ", "ћ", "џ"]

    private static let sentenceEnds: Set<Unicode.Scalar> = [".", "!", "?", "…"]

    /// As ``TraditionalChinese`` reads one: its path in other letters names another page.
    private static let webAddress = try? NSRegularExpression(pattern: "(?i:https?)://\\S+")

    private static let letters: [Unicode.Scalar: String] = [
        "а": "a", "б": "b", "в": "v", "г": "g", "д": "d", "ђ": "đ",
        "е": "e", "ж": "ž", "з": "z", "и": "i", "ј": "j", "к": "k",
        "л": "l", "љ": "lj", "м": "m", "н": "n", "њ": "nj", "о": "o",
        "п": "p", "р": "r", "с": "s", "т": "t", "ћ": "ć", "у": "u",
        "ф": "f", "х": "h", "ц": "c", "ч": "č", "џ": "dž", "ш": "š",
    ]
}
