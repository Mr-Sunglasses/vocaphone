package com.vocahq.vocaphone.core

/**
 * The full stops that do not end a sentence: abbreviations and ellipses.
 *
 * Capitalizing after every full stop turned "pears, etc. and then" into
 * "pears, etc. And then" and "wait... maybe" into "wait... Maybe". The styler
 * consults this before it adds a capital, and only ever declines to *add* one:
 * a capital the speech engine wrote after "etc." stays, because there the
 * abbreviation really did end the sentence.
 *
 * Dotted initialisms ("p.m.", "e.g.", "U.S.") are usually already hidden by
 * [ProtectedSpans] before the styler looks; they are listed here as well so
 * the answer does not depend on that.
 *
 * Not the keyboard's typing table (`ime/SentenceBoundary`). That one may skip
 * a capital after "Inc.", "Co." or "p." because a typist who wanted one
 * presses Shift; nobody corrects a dictation as it is written, so this list
 * keeps only forms that almost never end a sentence.
 *
 * Ported from VocaMac's `SentenceAbbreviations`, and the same as
 * `SentenceAbbreviations` in ios/VocaPhoneShared/SentenceAbbreviations.swift.
 * Both are checked by `assets/dictation/capitals.json`.
 */
object SentenceAbbreviations {
    /**
     * Abbreviations written with a final dot, lowercased. Only forms that
     * rarely end a sentence and are never ordinary words once the dot is gone:
     * "no." and "min." are left out because "No. That's wrong." and "Give it
     * a min. Then…" are as likely.
     */
    val WORDS: Set<String> = setOf(
        "e.g.", "i.e.", "etc.", "vs.", "approx.", "a.m.", "p.m.", "cf.", "fig.", "al.",
        "mr.", "mrs.", "ms.", "dr.", "prof.", "st.", "sr.", "jr.",
    )

    /**
     * Titles that lead into a name ("Dr. Patel"): a full stop after one never
     * ends a sentence, whatever is capitalized after it.
     */
    val TITLES: Set<String> = setOf("mr", "mrs", "ms", "dr", "st", "vs", "prof", "sr", "jr")

    private const val OPENERS = "([\"'“‘"

    /**
     * Whether [word], the text from the last whitespace up to and including a
     * terminal mark, ends in a dot that is not a sentence end: a listed
     * abbreviation, an initialism ("U.S.", "e.g."), or an ellipsis.
     */
    fun isNonTerminal(word: CharSequence): Boolean {
        val trimmed = word.trimStart { it in OPENERS }
        if (trimmed.lastOrNull() != '.') return false
        // "wait..." — the thought trails off; what follows need not start a sentence.
        if (trimmed.endsWith("..")) return true
        val lowered = trimmed.toString().lowercase()
        if (lowered in WORDS) return true
        return isInitialism(lowered)
    }

    /** The word ending at [endingAt] (inclusive) in [text], back to the previous whitespace. */
    fun isNonTerminal(text: CharSequence, endingAt: Int): Boolean {
        var start = endingAt
        while (start > 0 && !text[start - 1].isWhitespace()) start--
        return isNonTerminal(text.subSequence(start, endingAt + 1))
    }

    /** Whether the word whose full stop is at [endingAt] is one of [TITLES]. */
    fun isTitle(text: CharSequence, endingAt: Int): Boolean {
        var start = endingAt
        while (start > 0 && !text[start - 1].isWhitespace()) start--
        val word = text.subSequence(start, endingAt).trimStart { it in OPENERS }
        return word.toString().lowercase() in TITLES
    }

    /** Single letters each followed by a dot, two or more: "u.s.", "e.g.". */
    private fun isInitialism(word: String): Boolean {
        if (word.length < 4 || word.length % 2 != 0) return false
        return word.withIndex().all { (offset, character) ->
            if (offset % 2 == 0) character.isLetter() else character == '.'
        }
    }
}
