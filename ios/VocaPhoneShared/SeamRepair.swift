import Foundation

/// Mends the join between two pieces of one recording that were decoded on
/// their own.
///
/// A long recording is decoded in windows: ten to fourteen seconds for the
/// sherpa families (``SherpaLongAudio``), up to thirty for Whisper. A cut made
/// in a pause joins cleanly. A cut made inside running speech — the boundary
/// search found no quiet run to cut in — leaves each side decoded as if it
/// were the whole recording: the first ends "…we should move the meeting.",
/// the second starts "To Friday." The model wrote that stop and that capital
/// only because its audio ended or began there.
///
/// Where the cut was in speech and the second piece opens with a word that
/// seldom starts an English sentence, the stop and the capital are taken back
/// out. Nothing else: never a "?" or "!", never the dot of an abbreviation or
/// an ellipsis, never "I" or a name, and never outside English. Every other
/// seam is joined exactly as it decoded.
///
/// Ported from VocaMac's `SeamRepair`, and the same as `SeamRepair` in
/// android/.../local/SeamRepair.kt. Both are checked by
/// `assets/dictation/seams.json`.
enum SeamRepair {
    /// Words that seldom open an English sentence right after a full stop the
    /// speaker did not pause for. "I", names, and anything ambiguous ("So",
    /// "Then") are left out: those often do start one. VocaMac's list,
    /// unchanged.
    static let continuationWords: Set<String> = [
        "the", "a", "an", "of", "to", "in", "on", "at", "for", "with", "from", "by", "into", "about",
        "and", "or", "but", "nor", "than", "that", "which", "who", "whom", "whose",
        "is", "are", "was", "were", "be", "been", "being", "am",
        "has", "have", "had", "do", "does", "did",
        "its", "their", "our", "your", "his", "her", "my",
        "as", "because", "though", "although", "unless", "until", "while", "whether",
        "not", "too", "also", "will", "would", "can", "could", "should", "might", "must",
    ]

    /// Half the window measured on each side of a cut: 100 ms.
    private static let probeSamples = 1_600
    /// The speech around a cut that "quiet" is judged against: one second each side.
    private static let contextSamples = 16_000
    /// A cut is in a pause when the audio at it is at least 10 dB quieter than around it.
    private static let pauseRatio = 0.1

    /// Whether the cut at `index` lands in a pause in `samples`.
    ///
    /// Asked only of a cut the boundary search had to guess at. A guessed cut
    /// that happens to fall in a short gap between sentences is still a gap,
    /// and the stop either side of it may well be the speaker's own, so it is
    /// left alone. An edge of the recording is no seam at all.
    static func isPause(at index: Int, in samples: [Float]) -> Bool {
        guard index > 0, index < samples.count else { return true }
        let probe = meanSquare(
            samples, start: max(0, index - probeSamples), end: min(samples.count, index + probeSamples)
        )
        let context = meanSquare(
            samples, start: max(0, index - contextSamples), end: min(samples.count, index + contextSamples)
        )
        guard context > 0 else { return true }
        return probe <= context * pauseRatio
    }

    /// `left` and `right`, two pieces either side of a cut made in running
    /// speech, with the stop and capital the cut made taken back out; or both
    /// unchanged.
    ///
    /// `left` may end in a plain full stop, a letter, a digit or a comma: the
    /// last three are what the merger leaves when the repeated overlap took
    /// the stopped word with it ("move the" + "The meeting"). `right` must
    /// open with a capitalized continuation word. `language` is the code the
    /// engine reported, or empty; the text has to be English either way,
    /// judged as ``TranscriptRepair/isEnglish(_:language:isDictionaryWord:)``
    /// judges it.
    static func mend(left: String, right: String, language: String = "") -> (left: String, right: String) {
        let unchanged = (left: left, right: right)
        let before = trimmingTrailingWhitespace(left)
        let after = String(right.drop(while: \.isWhitespace))
        guard let last = before.last, let opening = after.first else { return unchanged }

        var word = Substring(after.prefix(while: { !$0.isWhitespace }))
        while let end = word.last, !(end.isLetter || end.isNumber) { word = word.dropLast() }
        // "The" opens a sentence; "THE" is shouted or an acronym.
        guard let first = word.first, first.isUppercase,
              !word.dropFirst().contains(where: \.isUppercase),
              continuationWords.contains(word.lowercased())
        else { return unchanged }

        let mendedLeft: String
        if last == "." {
            // One full stop: not an ellipsis, not an abbreviation's or an
            // initialism's dot, and not a dot inside the word ("3.5.",
            // "example.com.") whose meaning is anyone's guess.
            guard !before.hasSuffix("..") else { return unchanged }
            let lastWord = before.split(whereSeparator: \.isWhitespace).last ?? Substring(before)
            guard !lastWord.dropLast().contains("."),
                  !SentenceAbbreviations.isNonTerminal(lastWord)
            else { return unchanged }
            mendedLeft = trimmingTrailingWhitespace(String(before.dropLast()))
        } else if last.isLetter || last.isNumber || last == "," {
            mendedLeft = before
        } else {
            return unchanged
        }
        guard !mendedLeft.isEmpty,
              TranscriptRepair.isEnglish(
                  "\(mendedLeft) \(after)", language: language.isEmpty ? "auto" : language
              )
        else { return unchanged }
        return (mendedLeft, String(opening).lowercased() + after.dropFirst())
    }

    private static func trimmingTrailingWhitespace(_ text: String) -> String {
        var end = text.endIndex
        while end > text.startIndex, text[text.index(before: end)].isWhitespace {
            end = text.index(before: end)
        }
        return String(text[..<end])
    }

    private static func meanSquare(_ samples: [Float], start: Int, end: Int) -> Double {
        guard end > start else { return 0 }
        var sum = 0.0
        for index in start..<end {
            let sample = Double(samples[index])
            sum += sample * sample
        }
        return sum / Double(end - start)
    }
}
