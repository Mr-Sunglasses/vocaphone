package com.vocahq.vocaphone.local

import com.vocahq.vocaphone.core.SentenceAbbreviations
import com.vocahq.vocaphone.core.TranscriptRepair

/**
 * Mends the join between two pieces of one recording that were decoded on
 * their own.
 *
 * A long recording is decoded in windows of ten to fourteen seconds
 * ([SherpaLongAudio]). A cut made in a pause joins cleanly. A cut made inside
 * running speech -- the boundary search found no quiet run to cut in -- leaves
 * each side decoded as if it were the whole recording: the first ends "...we
 * should move the meeting.", the second starts "To Friday." The model wrote
 * that stop and that capital only because its audio ended or began there.
 *
 * Where the cut was in speech and the second piece opens with a word that
 * seldom starts an English sentence, the stop and the capital are taken back
 * out. Nothing else: never a "?" or "!", never the dot of an abbreviation or
 * an ellipsis, never "I" or a name, and never outside English. Every other
 * seam is joined exactly as it decoded.
 *
 * Ported from VocaMac's `SeamRepair`, and the same as `SeamRepair` in
 * ios/VocaPhoneShared/SeamRepair.swift. Both are checked by
 * `assets/dictation/seams.json`.
 */
internal object SeamRepair {

    /**
     * Words that seldom open an English sentence right after a full stop the
     * speaker did not pause for. "I", names, and anything ambiguous ("So",
     * "Then") are left out: those often do start one. VocaMac's list,
     * unchanged.
     */
    val CONTINUATION_WORDS: Set<String> = setOf(
        "the", "a", "an", "of", "to", "in", "on", "at", "for", "with", "from", "by", "into", "about",
        "and", "or", "but", "nor", "than", "that", "which", "who", "whom", "whose",
        "is", "are", "was", "were", "be", "been", "being", "am",
        "has", "have", "had", "do", "does", "did",
        "its", "their", "our", "your", "his", "her", "my",
        "as", "because", "though", "although", "unless", "until", "while", "whether",
        "not", "too", "also", "will", "would", "can", "could", "should", "might", "must",
    )

    /** Half the window measured on each side of a cut: 100 ms. */
    private const val PROBE_SAMPLES = 1_600

    /** The speech around a cut that "quiet" is judged against: one second each side. */
    private const val CONTEXT_SAMPLES = 16_000

    /** A cut is in a pause when the audio at it is at least 10 dB quieter than around it. */
    private const val PAUSE_RATIO = 0.1

    /**
     * Whether the cut at [index] lands in a pause in [samples].
     *
     * Asked only of a cut the boundary search had to guess at. A guessed cut
     * that happens to fall in a short gap between sentences is still a gap,
     * and the stop either side of it may well be the speaker's own, so it is
     * left alone. An edge of the recording is no seam at all.
     */
    fun isPause(samples: FloatArray, index: Int): Boolean {
        if (index <= 0 || index >= samples.size) return true
        val probe = meanSquare(
            samples,
            (index - PROBE_SAMPLES).coerceAtLeast(0),
            (index + PROBE_SAMPLES).coerceAtMost(samples.size),
        )
        val context = meanSquare(
            samples,
            (index - CONTEXT_SAMPLES).coerceAtLeast(0),
            (index + CONTEXT_SAMPLES).coerceAtMost(samples.size),
        )
        if (context <= 0.0) return true
        return probe <= context * PAUSE_RATIO
    }

    /**
     * [left] and [right], two pieces either side of a cut made in running
     * speech, with the stop and capital the cut made taken back out; or both
     * unchanged.
     *
     * [left] may end in a plain full stop, a letter, a digit or a comma: the
     * last three are what the merger leaves when the repeated overlap took the
     * stopped word with it ("move the" + "The meeting"). [right] must open
     * with a capitalized continuation word. [language] is the code the engine
     * reported, or empty; the text has to be English either way, judged as
     * [TranscriptRepair.isEnglish] judges it.
     */
    fun mend(left: String, right: String, language: String = ""): Pair<String, String> {
        val unchanged = left to right
        val before = left.trimEnd()
        val after = right.trimStart()
        if (before.isEmpty() || after.isEmpty()) return unchanged

        val word = after.takeWhile { !it.isWhitespace() }.trimEnd { !it.isLetterOrDigit() }
        // "The" opens a sentence; "THE" is shouted or an acronym.
        if (word.isEmpty() || !word[0].isUpperCase() || word.drop(1).any(Char::isUpperCase)) return unchanged
        if (word.lowercase() !in CONTINUATION_WORDS) return unchanged

        val last = before.last()
        val mendedLeft = when {
            last == '.' -> {
                // One full stop: not an ellipsis, not an abbreviation's or an
                // initialism's dot, and not a dot inside the word ("3.5.",
                // "example.com.") whose meaning is anyone's guess.
                if (before.endsWith("..")) return unchanged
                val lastWord = before.substring(before.indexOfLast(Char::isWhitespace) + 1)
                if (lastWord.dropLast(1).contains('.')) return unchanged
                if (SentenceAbbreviations.isNonTerminal(lastWord)) return unchanged
                before.dropLast(1).trimEnd()
            }
            last.isLetterOrDigit() || last == ',' -> before
            else -> return unchanged
        }
        if (mendedLeft.isEmpty()) return unchanged
        if (!TranscriptRepair.isEnglish("$mendedLeft $after", language.ifEmpty { "auto" })) return unchanged
        return mendedLeft to (after.substring(0, 1).lowercase() + after.substring(1))
    }

    private fun meanSquare(samples: FloatArray, start: Int, endExclusive: Int): Double {
        if (endExclusive <= start) return 0.0
        var sum = 0.0
        for (index in start until endExclusive) {
            val sample = samples[index].toDouble()
            sum += sample * sample
        }
        return sum / (endExclusive - start)
    }
}
