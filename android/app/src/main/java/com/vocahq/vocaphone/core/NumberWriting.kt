package com.vocahq.vocaphone.core

/**
 * Newspaper style for numbers in prose: one to nine as words, everything else
 * as digits. "two ideas" stays as said and "twenty three chairs" is "23
 * chairs", but a small number is still a figure where a figure is what a
 * reader expects: before a unit ("5 pm", "3 km"), after a word that numbers
 * ("version 2", "step 3"), or paired with a number of ten or more ("between 5
 * and 12").
 *
 * The "Spell out one to nine" setting, under "Write numbers as digits" and off
 * unless the user turns it on, so the digits they already get are unchanged.
 * VocaMac's `NumberWriting.automatic` in its prose styles, English only.
 * Mirrors `NumberWriting.swift`; both read `assets/dictation/numbers.json`.
 */
object NumberWriting {

    /** Words that number the thing after them: "version two" is "version 2". */
    val NUMBERING_WORDS: Set<String> = setOf(
        "version", "number", "page", "pages", "chapter", "step", "steps", "room", "gate", "floor",
        "level", "section", "part", "line", "channel", "size", "grade", "round", "phase", "season",
        "episode", "volume", "seat", "platform", "exit", "route", "verse", "figure", "tier", "stage",
        "option", "item", "issue", "ticket", "build", "release", "iphone", "ios", "macos",
    )

    /** Words that join two numbers into a pair or a range. */
    val PAIRING_WORDS: Set<String> = setOf("or", "to", "and")

    /** Months and weekdays, which a figure after them dates ("may 5"). */
    val CALENDAR_WORDS: Set<String> = setOf(
        "january", "february", "march", "april", "may", "june", "july", "august", "september",
        "october", "november", "december", "jan", "feb", "mar", "apr", "jun", "jul", "aug", "sep",
        "sept", "oct", "nov", "dec", "monday", "tuesday", "wednesday", "thursday", "friday",
        "saturday", "sunday",
    )

    private val SMALL_WORDS: Map<Int, String> = mapOf(
        1 to "one", 2 to "two", 3 to "three", 4 to "four", 5 to "five", 6 to "six", 7 to "seven",
        8 to "eight", 9 to "nine",
    )

    /**
     * Whether a number from one to nine is a figure even in prose, from the text
     * right [before] and right [after] it: a unit follows it ("5 pm", "5 p.m.",
     * "3 km"), a numbering word comes before it ("version 2"), or a pairing word
     * joins it to a number of ten or more, said or written, and of however many
     * words ("between 5 and 12", "twenty three or 5").
     */
    fun keepsFigure(before: String, after: String): Boolean {
        val next = followingWord(after)
        if (next != null && next.lowercase() in SpokenNumbers.quantifyingUnits) return true
        if (TIME_OF_DAY.containsMatchIn(after)) return true
        val previous = precedingWord(before)
        if (previous != null && previous.lowercase() in NUMBERING_WORDS) return true
        if (datesMonth(after)) return true
        return pairsWithLargeNumber(before, after)
    }

    /** A month right after the number, or after its "of": "5 June", "5 Jun", "5 of June" are dates. */
    private fun datesMonth(after: String): Boolean {
        var next = followingWord(after)?.lowercase() ?: return false
        if (next == "of") next = followingWord(after.drop(1 + next.length))?.lowercase() ?: return false
        return next in MONTH_WORDS
    }

    /** Months, full and short, which a figure before them dates ("5 June"). */
    val MONTH_WORDS: Set<String> = setOf(
        "january", "february", "march", "april", "may", "june", "july", "august", "september",
        "october", "november", "december", "jan", "feb", "mar", "apr", "jun", "jul", "aug", "sep",
        "sept", "oct", "nov", "dec",
    )

    /** "a.m." and "p.m." in any of the ways an engine writes them. */
    private val TIME_OF_DAY = Regex("^ ?[AaPp]\\.?[Mm]\\.?(?![A-Za-z])")

    /**
     * A pairing word right after the number and a number of ten or more after
     * it, or the same before. Read through [SpokenNumbers], so "twenty three"
     * counts as 23, not as "three".
     */
    fun pairsWithLargeNumber(before: String, after: String): Boolean {
        for (word in PAIRING_WORDS) {
            val joined = " $word "
            if (after.lowercase().startsWith(joined)) {
                val value = leadingNumber(SpokenNumbers.digitsIn(after.substring(joined.length)))
                if (value != null && value >= 10) return true
            }
            if (before.lowercase().endsWith(joined)) {
                val value = trailingNumber(SpokenNumbers.digitsIn(before.substring(0, before.length - joined.length)))
                if (value != null && value >= 10) return true
            }
        }
        return false
    }

    private fun leadingNumber(text: String): Long? =
        text.takeWhile { it.isDigit() || it == ',' }.filter { it.isDigit() }.ifEmpty { null }?.toLongOrNull()

    private fun trailingNumber(text: String): Long? =
        text.takeLastWhile { it.isDigit() || it == ',' }.filter { it.isDigit() }.ifEmpty { null }?.toLongOrNull()

    /** The word right after [after]'s single leading space. */
    private fun followingWord(after: String): String? {
        if (!after.startsWith(" ")) return null
        return after.drop(1).takeWhile { isWordCharacter(it) }.ifEmpty { null }
    }

    /** The word right before [before]'s single trailing space. */
    private fun precedingWord(before: String): String? {
        if (!before.endsWith(" ")) return null
        val head = before.dropLast(1)
        if (head.endsWith(" ")) return null
        return head.takeLastWhile { isWordCharacter(it) }.ifEmpty { null }
    }

    /**
     * Words for one to nine where an engine wrote figures: Parakeet writes "2
     * ideas" where Whisper writes "two ideas", and newspaper style asks for the
     * second.
     *
     * Deliberately narrow, since a wrong word is worse than a kept figure: only
     * a lone digit in running text, and only where a spoken number would also
     * have stayed a word, so "5 pm", "version 2" and "between 5 and 12" keep
     * their figures. Never part of a decimal, time, date, range, code or amount
     * ("2.5", "3:30", "1/2", "$5", "v2", "50%"), a list number ("1. Buy milk"),
     * or after a capitalised word, month or weekday ("Python 3", "May 5").
     *
     * [capitalizingSentenceStarts] is the writing style's: Very casual writes
     * "two ideas came up", not "Two ideas came up". Characters in the private
     * use area are placeholders for text an earlier stage protected (a snippet
     * expansion), and a figure touching one is part of it.
     */
    fun wordsForFigures(
        text: String,
        capitalizingSentenceStarts: Boolean = true,
        wasLowercase: (String) -> Boolean = { false },
    ): String {
        if (text.none { it.isDigit() }) return text
        val result = StringBuilder(text)
        // Back to front, so earlier ranges stay valid.
        for (match in FIGURE_PATTERN.findAll(text).toList().asReversed()) {
            val spelled = SMALL_WORDS[match.value.toInt()] ?: continue
            val before = text.substring(0, match.range.first)
            val after = text.substring(match.range.last + 1)
            val previous = lastWord(before)
            // A name or a date: "Python 3", "Windows 8", "May 5", also at the
            // start of a sentence, where a capital proves nothing either way.
            if (previous.joinedBySpace &&
                (previous.word.firstOrNull()?.isUpperCase() == true || previous.word.lowercase() in CALENDAR_WORDS)
            ) {
                continue
            }
            if (keepsFigure(before, after)) continue
            // "2 ideas" at the start of a sentence becomes "Two ideas", but a
            // list number stays: "1. Buy milk", "2) Call Sam", and inline after
            // a colon or between items, "bring: 1) milk, 2) bread".
            val atSentenceStart = previous.word.isEmpty() && previous.startsSentence
            if (after.startsWith(")")) continue
            if (after.startsWith(".") &&
                (atSentenceStart || before.endsWith(": ") || before.endsWith(", ") || before.endsWith("; "))
            ) {
                continue
            }
            val replacement = if (atSentenceStart && capitalizingSentenceStarts) {
                spelled.replaceFirstChar { it.uppercaseChar() }
            } else {
                spelled
            }
            // The styler capitalised the word after a sentence-start figure
            // ("2 Ideas came up"); once the figure is a word, the capital
            // belongs to it: "Two ideas came up". Only a word the text had in
            // lowercase before styling: "2 English books", "2 Paris hotels"
            // keep theirs.
            if (atSentenceStart && takesBackCapital(after, wasLowercase)) {
                val at = match.range.last + 2
                result.setCharAt(at, result[at].lowercaseChar())
            }
            result.replace(match.range.first, match.range.last + 1, replacement)
        }
        return result.toString()
    }

    /**
     * The words [text] writes in lowercase right after a figure from one to
     * nine ("2 ideas"), read before styling, which capitalises the one after a
     * sentence-start figure. [wordsForFigures] takes back only those capitals.
     */
    fun lowercaseAfterFigures(text: String): Set<String> =
        WORD_AFTER_FIGURE.findAll(text).map { it.groupValues[1] }.toSet()

    private val WORD_AFTER_FIGURE = Regex("(?<![\\p{L}\\p{N}])[1-9] (\\p{Ll}+)(?![\\p{L}])")

    /**
     * Whether [after] opens with one space and a capitalised word, such as
     * "Ideas", that [wasLowercase] before styling and is not "I", an acronym,
     * a weekday or a month.
     */
    private fun takesBackCapital(after: String, wasLowercase: (String) -> Boolean): Boolean {
        if (!after.startsWith(' ')) return false
        val word = after.drop(1).takeWhile { it.isLetter() }
        if (word.length < 2 || !word[0].isUpperCase() || word.drop(1).any { !it.isLowerCase() }) return false
        val next = after.getOrNull(1 + word.length)
        if (next == '\'' || next == '’') return false
        val lower = word.lowercase()
        return lower !in CALENDAR_WORDS && lower !in MONTH_WORDS && wasLowercase(lower)
    }

    /**
     * A digit from 1 to 9 not touching letters, other digits, or the marks that
     * make a figure part of something else (a decimal point, a time's colon, a
     * slash, a currency or percent sign, a hyphenated code).
     */
    private val FIGURE_PATTERN =
        Regex(
            "(?<![\\p{L}\\p{N}.,:/\$€£¥#+\\-–_@'’°%\uE000-\uF8FF])[1-9]" +
                "(?![\\p{L}\\p{N}%°\$€£¥:/_@'’+\\-–\uE000-\uF8FF]|[.,]\\p{N})",
        )

    private class Neighbour(val word: String, val joinedBySpace: Boolean, val startsSentence: Boolean)

    private fun isWordCharacter(character: Char): Boolean =
        character.isLetter() || character == '\'' || character == '’'

    /** The word right before the figure, with what sits between them. */
    private fun lastWord(before: String): Neighbour {
        var end = before.length
        while (end > 0 && before[end - 1] == ' ') end -= 1
        val gap = before.length - end
        var start = end
        while (start > 0 && isWordCharacter(before[start - 1])) start -= 1
        val word = before.substring(start, end)
        // No word right before: a sentence break, or the start of the text.
        if (word.isEmpty() || gap != 1) {
            val startsSentence = end == 0 || before[end - 1] in ".!?\n"
            return Neighbour("", false, startsSentence)
        }
        var rest = start
        while (rest > 0 && before[rest - 1] == ' ') rest -= 1
        val startsSentence = rest == 0 || before[rest - 1] in ".!?\n"
        return Neighbour(word, true, startsSentence)
    }
}
