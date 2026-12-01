package com.vocahq.vocaphone.core

import java.util.regex.Matcher
import java.util.regex.Pattern

/**
 * Keeps only the corrected value when a speaker fixes themselves mid-sentence:
 * "let's do it tomorrow, oh, no, Wednesday" becomes "let's do it Wednesday".
 *
 * A correction is three parts: the value said first, an explicit cue ("no",
 * "or no", "wait", "sorry", "I mean", "actually", "make that", …), and the
 * replacement. Both values must be the same kind of thing — a day
 * ("tomorrow", "Wednesday", "next Friday"), a month, or a number or time ("5",
 * "6 pm", "3:30", "fifteen minutes") — so an ordinary "no" is never taken for
 * a correction: in "Monday no problem" the word after "no" is not a day. A
 * question before the cue ("tomorrow? No, Wednesday") is an answer, not a
 * correction; a negative clause ("I can't do Monday, no, Tuesday works") is
 * left alone, since there "no" agrees; a line break or a full stop between the
 * values ends the chance, unless the replacement is a fragment that ends its
 * own sentence ("…tomorrow. Sorry, actually Wednesday."). Cues that are
 * everyday words ("no", "wait") count only when punctuation sets them off on
 * both sides, which is how an engine writes a speaker correcting themselves.
 *
 * The conservative half of VocaMac's corrections: its
 * `SpokenCorrectionResolver`, English only, with "um" and "uh" allowed where
 * it allows "oh" before the cue, since the phone resolves before filler removal. Looser corrections ("send it to
 * John, no, Mary"), which VocaMac leaves to `ChangeOfMindResolver` and its
 * cleanup model, stay as spoken. Mirrors `SpokenCorrections.swift`; both read
 * `assets/dictation/spoken_corrections.json`.
 */
object SpokenCorrections {

    /** [text] with its corrections resolved when it is English, or [text]. */
    fun resolve(text: String, language: String, isDictionaryWord: (String) -> Boolean): String =
        if (TranscriptRepair.isEnglish(text, language, isDictionaryWord)) resolve(text) else text

    /** [text] with its corrections resolved, whatever language it is in. */
    fun resolve(text: String): String {
        var result = text
        // Repeatedly, since one sentence can correct itself twice, and each
        // replacement shifts everything after it.
        repeat(8) {
            val matcher = EXPRESSION.matcher(result)
            var found: Matcher? = null
            while (matcher.find()) {
                if (isCorrection(matcher, result)) {
                    found = matcher
                    break
                }
            }
            val match = found ?: return result
            val first = match.group("first")
            val said = match.group("replacement")
            val replacement = carryingLeadingWords(first, said) + (carriedUnit(first, said) ?: "")
            result = result.substring(0, match.start("correction")) + replacement +
                result.substring(match.end("correction"))
        }
        return result
    }

    /**
     * "at 5, no, 6" → "at 6"; "next Monday, no, Tuesday" → "next Tuesday";
     * "by Monday, no, next Tuesday" → "by next Tuesday". The preposition and
     * the day modifier carry separately: a replacement that brings its own
     * "next" still keeps the "by" the deadline was set with. One that brings
     * its own preposition ("in March, no, by April") is kept as said.
     */
    private fun carryingLeadingWords(first: String, replacement: String): String {
        val said = leading(replacement)
        if (said.prepositions.isNotEmpty()) return replacement
        val earlier = leading(first)
        val carried = earlier.prepositions + said.modifiers.ifEmpty { earlier.modifiers }
        if (carried.isEmpty()) return replacement
        return (carried + said.rest).joinToString(" ")
    }

    private class Leading(val prepositions: List<String>, val modifiers: List<String>, val rest: List<String>)

    private fun leading(value: String): Leading {
        val prepositions = ArrayList<String>()
        val modifiers = ArrayList<String>()
        val rest = ArrayList<String>()
        for (word in value.split(' ').filter { it.isNotEmpty() }) {
            val lowered = word.lowercase()
            when {
                rest.isEmpty() && modifiers.isEmpty() && lowered in ARTICLES -> prepositions += word
                rest.isEmpty() && lowered in DAY_MODIFIERS -> modifiers += word
                else -> rest += word
            }
        }
        return Leading(prepositions, modifiers, rest)
    }

    private fun isCorrection(match: Matcher, text: String): Boolean {
        val first = match.group("first")
        val replacement = match.group("replacement")
        val firstKind = kind(first) ?: return false
        if (firstKind != kind(replacement) || first.lowercase() == replacement.lowercase()) return false
        if (carriedUnit(first, replacement) == null) return false
        // A full stop between the values is a pause the engine wrote as a
        // sentence end only when the replacement is a fragment that ends its
        // own sentence: "We need 2. Sorry, 3 of us can't make it." is an
        // apology, then a new sentence.
        val gap = text.substring(match.end("first"), match.start("replacement"))
        if (endsASentence(gap)) {
            val after = text.substring(match.end("replacement")).trimStart(' ', '\t')
            if (after.isNotEmpty() && after.first() !in ".!\n") return false
        }
        // A value that is only part of a number: "1,2|00, no, 2|,000",
        // "two hundred and |fifty". Correcting it would type a quantity
        // nobody said.
        val before = text.substring(0, match.start("correction"))
        val after = text.substring(match.end("replacement"))
        if (continuesANumberBefore(before) || continuesANumberAfter(after)) return false
        // Only the clause the first value sits in: from the last sentence end.
        return !containsNegation(clause(before))
    }

    /** Whether [before] ends in part of a number the value continues. */
    private fun continuesANumberBefore(before: String): Boolean {
        val trimmed = before.trimEnd(' ', '\t')
        val last = trimmed.lastOrNull() ?: return false
        if (last.isDigit()) return true
        // "1," of "1,200", "1/" of "1/2", "9-" of "9-5": a separator straight
        // after a digit, no space.
        if (trimmed.length == before.length && last in NUMBER_JOINS &&
            trimmed.getOrNull(trimmed.length - 2)?.isDigit() == true
        ) {
            return true
        }
        val words = before.lowercase().split(NOT_LETTER_OR_DIGIT).filter { it.isNotEmpty() }
        val word = words.lastOrNull() ?: return false
        if (word in NUMBER_WORDS) return true
        if ((word == "and" || word == "point") && words.size >= 2) {
            val previous = words[words.size - 2]
            return previous in NUMBER_WORDS || previous.last().isDigit()
        }
        return false
    }

    /** Whether [after] carries on the number the replacement starts. */
    private fun continuesANumberAfter(after: String): Boolean {
        if (after.length >= 2 && after[0] in NUMBER_JOINS && after[1].isDigit()) return true
        if (after.firstOrNull() != ' ' && after.firstOrNull() != '\t') return false
        val words = after.lowercase().split(NOT_WORD_OR_APOSTROPHE).filter { it.isNotEmpty() }
        val word = words.firstOrNull() ?: return false
        if (word in NUMBER_WORDS || word.first().isDigit()) return true
        if ((word == "and" || word == "point") && words.size >= 2) {
            val next = words[1]
            return next in NUMBER_WORDS || next.first().isDigit()
        }
        return false
    }

    /** What joins two digits into one value: "1,200", "2.5", "3:30", "1/2", "9-5". */
    private const val NUMBER_JOINS = ",.:/-–"

    private val NOT_LETTER_OR_DIGIT = Regex("[^\\p{L}\\p{N}]")
    private val NOT_WORD_OR_APOSTROPHE = Regex("[^\\p{L}\\p{N}']")

    /**
     * The clause [before] ends in: from its last sentence end. A full stop in
     * an abbreviation or a time ("5 p.m.", "Dr.", "e.g.") does not end one, so
     * "I can't meet at 5 p.m. on Monday, no, Tuesday works" still reads its
     * "can't".
     */
    private fun clause(before: String): String {
        var start = before.length
        while (start > 0) {
            val character = before[start - 1]
            if (character == '\n' || character == '!' || character == '?') break
            if (character == '.' && endsASentence(before, start - 1)) break
            start -= 1
        }
        return before.substring(start)
    }

    private fun endsASentence(text: String, index: Int): Boolean {
        if (index + 1 < text.length && !text[index + 1].isWhitespace()) return false
        var start = index
        while (start > 0 && !text[start - 1].isWhitespace()) start -= 1
        val token = text.substring(start, index + 1).lowercase()
        val body = token.dropLast(1)
        if ('.' in body) return false
        if (body.length == 1 && body[0].isLetter()) return false
        return token !in ABBREVIATIONS
    }

    /** Titles and Latin shorthand whose full stop is not a sentence's. */
    val ABBREVIATIONS: Set<String> = setOf(
        "mr.", "mrs.", "ms.", "dr.", "st.", "jr.", "sr.", "vs.", "etc.", "approx.", "no.", "prof.",
    )

    /**
     * The unit or time of day the first value had and the replacement left
     * out, to carry over: "15 minutes, no, 20" is "20 minutes", "5 pm, no, 6"
     * is "6 pm". Empty when there is nothing to carry; null when carrying it
     * would take a different form ("1 minute, no, 2" needs "minutes"), and the
     * correction is left as said rather than guessed.
     */
    private fun carriedUnit(first: String, replacement: String): String? {
        if (unit(replacement) != null) return ""
        val carried = unit(first) ?: return ""
        val word = carried.trim(' ', '\t').lowercase()
        val last = replacement.split(' ').lastOrNull()?.lowercase()
        val one = last == "1" || last == "one"
        if ((word in SINGULAR_UNITS || word in PLURAL_UNITS) && (word in SINGULAR_UNITS) != one) return null
        return carried
    }

    /** The unit a value ends in, as written with the space before it. */
    private fun unit(value: String): String? = UNIT.find(value)?.value

    private val UNIT = Regex("(?i)[ \\t]*(?<![\\p{L}])(?:a\\.?m\\.?|p\\.?m\\.?|o'clock|minutes?|mins?|hours?|days?|weeks?|percent|%)$")
    private val SINGULAR_UNITS = setOf("minute", "min", "hour", "day", "week")
    private val PLURAL_UNITS = setOf("minutes", "mins", "hours", "days", "weeks")

    /** A full stop between the value and its replacement; an ellipsis is a hesitation. */
    private fun endsASentence(gap: String): Boolean =
        gap.replace("…", "").replace(ELLIPSIS, "").any { it in ".!?" }

    private val ELLIPSIS = Regex("\\.{2,}")

    private enum class Kind { DAY, MONTH, NUMBER }

    private fun kind(value: String): Kind? {
        val words = value.lowercase().split(' ').filter { it.isNotEmpty() }
        val core = words.lastOrNull { it !in ARTICLES && it !in DAY_MODIFIERS } ?: return null
        if (core in DAYS) return Kind.DAY
        if (core in MONTHS) return Kind.MONTH
        // "twenty-five" is two number words.
        for (word in words) {
            if (word.firstOrNull()?.isDigit() == true) return Kind.NUMBER
            if (word.split('-').any { it in NUMBER_WORDS }) return Kind.NUMBER
        }
        return null
    }

    private fun containsNegation(clause: String): Boolean {
        val words = clause.lowercase().replace('’', '\'').split(NOT_A_WORD_CHARACTER)
        return words.any { it in NEGATIONS || it.endsWith("n't") }
    }

    private val NOT_A_WORD_CHARACTER = Regex("[^\\p{L}\\p{M}']")

    val DAYS: Set<String> = setOf(
        "today", "tomorrow", "yesterday", "tonight", "monday", "tuesday", "wednesday", "thursday",
        "friday", "saturday", "sunday", "weekend",
    )

    val MONTHS: Set<String> = setOf(
        "january", "february", "march", "april", "may", "june", "july", "august", "september",
        "october", "november", "december",
    )

    val NUMBER_WORDS: Set<String> = setOf(
        "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven",
        "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen",
        "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety",
        "hundred", "thousand", "million", "billion", "noon", "midnight",
    )

    /** Allowed before a value and carried into the replacement. */
    val ARTICLES: Set<String> = setOf("the", "on", "at", "in", "by")

    val DAY_MODIFIERS: Set<String> = setOf("next", "this", "last", "coming")

    val NEGATIONS: Set<String> = setOf(
        "not", "no", "never", "cannot", "can't", "won't", "don't", "doesn't", "didn't", "isn't", "aren't",
    )

    /** Cue phrases, longest first so "or no" wins over "no". */
    val CUES: List<String> = listOf(
        "no no", "oh no", "no wait", "wait no", "no actually", "actually no", "actually wait",
        "or no", "oh sorry", "or rather", "i mean", "make that", "scratch that",
        "no sorry", "sorry", "wait", "actually", "rather", "correction", "no",
    )

    /** Cues that count only beside another cue: alone, "Monday not actually Tuesday" says Tuesday is wrong. */
    val CHAIN_ONLY_CUES: List<String> = listOf("not actually")

    /** Cues that are also everyday words; they count only when set off by punctuation on both sides. */
    val PUNCTUATED_CUES: Set<String> = setOf("no", "wait")

    /** Spaces and tabs only: a line break is structure, so no part of the pattern may cross one. */
    private const val SPACE = "[ \\t]"

    private fun escaped(word: String): String =
        word.replace(Regex("[\\\\^$.|?*+()\\[\\]{}]")) { "\\" + it.value }

    /** Longest first, then alphabetical, so both ports build the same pattern. */
    private fun alternation(words: Set<String>): String =
        words.sortedWith(compareByDescending<String> { it.length }.thenBy { it }).joinToString("|") { escaped(it) }

    private fun value(group: String): String {
        val day = "(?:(?:" + alternation(DAY_MODIFIERS) + ")" + SPACE + "+)?(?:" + alternation(DAYS) + ")"
        val month = alternation(MONTHS)
        // "six thousand", "eleven thirty", "5 million": a spoken number is
        // often several words.
        val numberWord = "(?:" + alternation(NUMBER_WORDS) + ")"
        // "1,200" whole, and "two hundred and fifty": a value is the whole
        // number said, never its last part.
        val number = "(?:(?:\\d{1,3}(?:,\\d{3})+(?:\\.\\d+)?|\\d+(?:[:.]\\d+)?)(?:" + SPACE +
            "(?:hundred|thousand|million|billion))?" +
            "|" + numberWord + "(?:(?:" + SPACE + "|-)" + numberWord + "|" + SPACE + "+and" + SPACE + "+" +
            numberWord + ")*)" +
            "(?:" + SPACE + "*(?:a\\.?m\\.?|p\\.?m\\.?|o'clock|minutes?|mins?|hours?|days?|weeks?|percent|%))?"
        return "(?<" + group + ">(?:(?:" + alternation(ARTICLES) + ")" + SPACE + "+)?(?:" + day + "|" + month +
            "|" + number + "))"
    }

    private fun cuePattern(phrases: List<String>): String =
        phrases.joinToString("|") { phrase ->
            phrase.split(' ').joinToString("[,$SPACE]+") { escaped(it) }
        }

    /**
     * "<first value> [oh,] <cue> <replacement>", with the cue set off by
     * commas, periods, dashes, or spaces — never a question mark. A cue that is
     * also an everyday word needs punctuation on both sides. The whole span is
     * replaced by the replacement value.
     */
    val PATTERN: String = run {
        val plainCues = CUES.filter { it !in PUNCTUATED_CUES }
        val punctuated = CUES.filter { it in PUNCTUATED_CUES }
        val separators = "[,.;…—–\\-$SPACE]"
        val punctuation = "$SPACE*[,.;…—–\\-]$separators*"
        // "oh", and the hesitations repair would later drop: "tomorrow, um, no, Wednesday".
        val interjection = "(?:(?:oh|um|uh)[,$SPACE]+)?"
        val plain = "$separators*$interjection(?:" + cuePattern(plainCues) + ")(?![\\p{L}])$separators+"
        val punctuatedCue = "$punctuation$interjection(?:" + cuePattern(punctuated) + ")(?![\\p{L}])$punctuation"
        // Two or more cues in a row: a run of cues is never everyday speech,
        // so any cue may join one, without punctuation.
        val anyCue = "(?:" + cuePattern(CUES + CHAIN_ONLY_CUES) + ")(?![\\p{L}])"
        val chain = "$separators*$interjection$anyCue(?:$separators+$interjection$anyCue)+$separators+"
        "(?i)(?<![\\p{L}\\p{N}])(?<correction>" + value("first") +
            "(?:$plain|$punctuatedCue|$chain)" + value("replacement") + ")(?![\\p{L}\\p{N}])"
    }

    private val EXPRESSION: Pattern = Pattern.compile(PATTERN)
}
