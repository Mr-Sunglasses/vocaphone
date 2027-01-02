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
    /// `text` in Latin letters. `language` is the language it is written in:
    /// another language is never converted, and with Automatic neither is a
    /// sentence holding a Cyrillic letter Serbian does not have, which is
    /// Russian, Ukrainian, Bulgarian or Macedonian.
    static func apply(_ text: String, language: String) -> String {
        let scalars = Array(text.unicodeScalars)
        switch language.lowercased().prefix(while: { $0 != "-" }) {
        case "sr":
            return convert(scalars)
        case "", "auto":
            return sentences(scalars).map { sentence in
                let foreign = sentence.contains { isCyrillic($0) && letters[lowercased($0)] == nil }
                return foreign ? string(sentence) : convert(sentence)
            }.joined()
        default:
            return text
        }
    }

    /// Each sentence with the mark that ends it, so that joined they are the text again.
    private static func sentences(_ text: [Unicode.Scalar]) -> [[Unicode.Scalar]] {
        var parts: [[Unicode.Scalar]] = [[]]
        for letter in text {
            parts[parts.count - 1].append(letter)
            if sentenceEnds.contains(letter) { parts.append([]) }
        }
        return parts
    }

    private static func convert(_ text: [Unicode.Scalar]) -> String {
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

    private static func string(_ scalars: [Unicode.Scalar]) -> String {
        var view = String.UnicodeScalarView()
        view.append(contentsOf: scalars)
        return String(view)
    }

    private static func isCyrillic(_ letter: Unicode.Scalar) -> Bool {
        (0x0400...0x04FF).contains(letter.value)
    }

    private static let sentenceEnds: Set<Unicode.Scalar> = [".", "!", "?", "…", "\n"]

    private static let letters: [Unicode.Scalar: String] = [
        "а": "a", "б": "b", "в": "v", "г": "g", "д": "d", "ђ": "đ",
        "е": "e", "ж": "ž", "з": "z", "и": "i", "ј": "j", "к": "k",
        "л": "l", "љ": "lj", "м": "m", "н": "n", "њ": "nj", "о": "o",
        "п": "p", "р": "r", "с": "s", "т": "t", "ћ": "ć", "у": "u",
        "ф": "f", "х": "h", "ц": "c", "ч": "č", "џ": "dž", "ш": "š",
    ]
}
