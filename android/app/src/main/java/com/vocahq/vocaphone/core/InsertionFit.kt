package com.vocahq.vocaphone.core

import android.text.InputType

/**
 * Fits a finished dictation to the sentence it lands in, from the text either
 * side of the cursor and the kind of field.
 *
 * Dictation is styled as if every dictation were a new sentence: a capital
 * first word and a closing full stop. Dropped into the middle of one, that
 * reads "I think That works. the plan". Three rules, each one-sided, put it
 * right; when the field says nothing, or something ambiguous, the text is left
 * as the style made it, which is a new sentence:
 *
 * - Mid-sentence, the first word loses its capital, but only when it is one of
 *   the everyday words that are never a name ("That", "And", "We"). A name,
 *   "I", an acronym and the user's own words keep theirs.
 * - Before text that goes on in lowercase, a one-sentence dictation's full
 *   stop goes. A "?", a "!", an ellipsis and an abbreviation's dot stay.
 * - A one-line field (a search box, a subject) gets no line breaks, and a
 *   single sentence loses its full stop.
 *
 * The spacing either side is [TextInsertion]'s; this changes only the words.
 * Ported from VocaMac's `InsertionFit`, without its chat-register mirroring and
 * its tagger, and the same as `InsertionFit` in
 * ios/VocaPhoneShared/InsertionFit.swift. Both are checked by
 * `assets/dictation/insertion_fit.json`.
 */
object InsertionFit {
    enum class Field(val wireValue: String) {
        /** One line: a search box, an address bar, a form field. */
        SINGLE_LINE("singleLine"),
        MULTI_LINE("multiLine"),

        /** The field did not say. */
        UNKNOWN("unknown"),
        ;

        companion object {
            /**
             * What an editor's `EditorInfo.inputType` says about it: a text
             * field without the multi-line flags is one line, as Android itself
             * lays it out. Anything that is not text is [UNKNOWN].
             */
            fun of(inputType: Int): Field {
                if (inputType and InputType.TYPE_MASK_CLASS != InputType.TYPE_CLASS_TEXT) return UNKNOWN
                val multiLine = InputType.TYPE_TEXT_FLAG_MULTI_LINE or InputType.TYPE_TEXT_FLAG_IME_MULTI_LINE
                return if (inputType and multiLine != 0) MULTI_LINE else SINGLE_LINE
            }
        }
    }

    /** What the dictation's style and language allow. */
    data class Style(
        /**
         * Whether the style starts sentences with a capital. A capital is only
         * ever taken back where the style put it.
         */
        val capitalizes: Boolean,
        /** The everyday-word list is English; another language keeps its capital. */
        val english: Boolean,
        /**
         * Text that must arrive as saved: snippet expansions, vocabulary terms
         * and replacements. Never recased, and its full stop stays.
         */
        val protected: List<String> = emptyList(),
    ) {
        companion object {
            /**
             * The fit for a dictation finished in [style], or null for Raw,
             * which promises exactly what the model returned.
             */
            fun dictation(
                style: WritingStyle,
                language: String,
                text: String,
                protected: List<String>,
                isDictionaryWord: (String) -> Boolean = { false },
            ): Style? {
                if (style == WritingStyle.RAW) return null
                return Style(
                    capitalizes = style != WritingStyle.VERY_CASUAL,
                    english = TranscriptRepair.isEnglish(text, language, isDictionaryWord),
                    protected = protected.filter { it.isNotBlank() },
                )
            }
        }
    }

    /**
     * The characters of context the rules look at, and the most the keyboard
     * reads for them: one read before the cursor and one after, at insertion.
     */
    const val BEFORE_LENGTH = 200
    const val AFTER_LENGTH = 8

    /**
     * [text] fitted to land between [before] and [after], either null when the
     * field would not say. [text] is expected trimmed.
     */
    fun fit(text: String, before: String?, after: String?, field: Field, style: Style): String {
        if (text.isBlank()) return text
        var result = text
        var protected = style.protected
        if (field == Field.SINGLE_LINE) {
            // The user's text is compared as it now reads: on one line.
            protected = protected.map(::flatteningLines)
            result = fittingOneLine(result, protected)
        }
        if (style.capitalizes && style.english && before != null && continuesSentence(before, result)) {
            result = lowercasingFirstWord(result, protected)
        }
        if (after != null) {
            result = droppingStopBeforeContinuation(result, after, protected)
        }
        return result
    }

    // region One-line fields

    private val LINE_BREAKS = Regex("[ \\t]*(?:\\r\\n|[\\n\\u000B\\u000C\\r\\u0085\\u2028\\u2029])+[ \\t]*")

    /**
     * A paragraph break becomes a space: a line break would split the text or
     * submit the form. A single sentence loses its full stop.
     */
    fun fittingOneLine(text: String, protected: List<String>): String {
        var result = flatteningLines(text)
        if (isOneSentence(result)) {
            result = strippingFullStop(result, protected.map(::flatteningLines))
        }
        return result
    }

    /** Line breaks, and the spaces around them, as one space; trimmed. */
    private fun flatteningLines(text: String): String =
        LINE_BREAKS.replace(text, " ").trim { it == ' ' || it == '\t' }

    // endregion

    // region The sentence before the cursor

    /**
     * Whether text placed after [before] is inside a sentence under way: after
     * a letter, a digit, a comma or a semicolon, or after a dot that belongs to
     * its word ("e.g.", "etc.", an ellipsis). Not after a colon, a sentence
     * end, a line break, an opening bracket or quote, or nothing.
     */
    fun continuesSentence(before: String, text: String): Boolean {
        val first = text.firstOrNull() ?: return false
        if (!first.isLetter() && !first.isDigit()) return false
        val last = before.lastOrNull() ?: return false
        if (isNewline(last)) return false
        if (last.isWhitespace()) {
            return continues(before.trimEnd { it == ' ' || it == '\t' })
        }
        if (last in OPENING_MARKS || isOpeningQuote(before)) return false
        return continues(before)
    }

    private fun continues(before: String): Boolean {
        val trimmed = before.trimEnd { it in CLOSING_MARKS || it == '"' || it == '\'' }
        val last = trimmed.lastOrNull() ?: return false
        if (last.isLetter() || last.isDigit() || last == ',' || last == ';') return true
        if (last != '.') return false
        return SentenceAbbreviations.isNonTerminal(lastWord(trimmed))
    }

    /** A straight quote with nothing or a space before it opens a quotation. */
    private fun isOpeningQuote(before: String): Boolean {
        val last = before.lastOrNull() ?: return false
        if (last != '"' && last != '\'') return false
        val previous = before.dropLast(1).lastOrNull() ?: return true
        return previous.isWhitespace() || previous in OPENING_MARKS
    }

    private const val OPENING_MARKS = "([{“‘«¿¡"
    private const val CLOSING_MARKS = ")]}”’»"

    // endregion

    // region Case

    /**
     * The first word in lowercase when it is a capitalized everyday word and
     * not the start of the user's own text.
     */
    fun lowercasingFirstWord(text: String, protected: List<String>): String {
        val start = text.indexOfFirst { !it.isWhitespace() }
        if (start < 0 || !text[start].isLetter()) return text
        val rest = text.substring(start)
        if (protected.any { startsWith(rest, it) }) return text
        var end = start
        while (end < text.length && (text[end].isLetter() || text[end] == '\'' || text[end] == '’')) end++
        val lowered = lowercasedIfEveryday(text.substring(start, end)) ?: return text
        return text.substring(0, start) + lowered + text.substring(end)
    }

    /** [text] begins with [phrase], ending at a word boundary. */
    private fun startsWith(text: String, phrase: String): Boolean {
        val trimmed = phrase.trim()
        if (trimmed.isEmpty() || !text.startsWith(trimmed)) return false
        val next = text.getOrNull(trimmed.length) ?: return true
        return !next.isLetter() && !next.isDigit()
    }

    /**
     * The word lowercased when it is a capitalized everyday word, else null.
     * "I", its contractions and an all-capitals word never qualify.
     */
    private fun lowercasedIfEveryday(word: String): String? {
        val first = word.firstOrNull() ?: return null
        if (!first.isUpperCase() || word.drop(1).any { it.isUpperCase() }) return null
        val lowered = word.lowercase()
        val base = lowered.replace('’', '\'').substringBefore('\'')
        if (base == "i" || base !in EVERYDAY_WORDS) return null
        return lowered
    }

    // endregion

    // region Full stop before the rest of a sentence

    /**
     * "I think |the plan works" + "We should ship." reads "we should ship the
     * plan works", not "…ship. the plan works": when the text after the cursor
     * goes on in lowercase, a one-sentence dictation is the middle of a
     * sentence, and its full stop goes.
     */
    fun droppingStopBeforeContinuation(text: String, after: String, protected: List<String>): String {
        val next = after.firstOrNull { !it.isWhitespace() || isNewline(it) } ?: return text
        if (!next.isLetter() || !next.isLowerCase()) return text
        val trimmed = text.trimEnd { it == ' ' || it == '\t' }
        val trailing = text.substring(trimmed.length)
        if (!isOneSentence(trimmed)) return text
        val stripped = strippingFullStop(trimmed, protected)
        return if (stripped == trimmed) text else stripped + trailing
    }

    /**
     * [text] without its closing full stop, unless the dot belongs to its word
     * ("p.m.", "etc.", "...") or to the user's own text.
     */
    private fun strippingFullStop(text: String, protected: List<String>): String {
        if (text.length <= 1 || !text.endsWith('.')) return text
        if (SentenceAbbreviations.isNonTerminal(lastWord(text))) return text
        if (protected.any { phrase -> phrase.trim().let { it.endsWith('.') && text.endsWith(it) } }) return text
        return text.dropLast(1)
    }

    /**
     * No sentence end before the last character: no ".", "!" or "?" followed
     * by a space and more text. A dot that belongs to its word ("Dr.", "e.g.",
     * an ellipsis; [SentenceAbbreviations]) ends no sentence.
     */
    private fun isOneSentence(text: String): Boolean {
        var index = 0
        while (index < text.length) {
            val mark = text[index]
            if (mark in ".!?" && !(mark == '.' && SentenceAbbreviations.isNonTerminal(text, index))) {
                var next = index + 1
                while (next < text.length && text[next] in "\"'”’)") next++
                var spaces = next
                while (spaces < text.length && text[spaces].isWhitespace()) spaces++
                if (spaces > next && spaces < text.length) return false
            }
            index++
        }
        return true
    }

    // endregion

    private fun lastWord(text: String): String =
        text.split(' ', '\t', '\n', '\r').lastOrNull { it.isNotEmpty() }.orEmpty()

    private fun isNewline(character: Char): Boolean = character in "\n\r\u000B\u000C\u0085  "

    /**
     * Everyday English words that are never a name, so lowering their capital
     * mid-sentence is safe. Deliberately closed: a word missing here keeps its
     * capital, which is what happens without this rule. "May" and "Will" are
     * left out: a month and a name as often as a verb. VocaMac's list; the
     * fixture holds the same list, so the two ports cannot drift.
     */
    val EVERYDAY_WORDS: Set<String> = setOf(
        // Articles, determiners, pronouns
        "a", "an", "the", "this", "that", "these", "those", "some", "any", "all", "each", "every", "no",
        "both", "either", "neither", "few", "many", "much", "more", "most", "less", "other", "another",
        "such", "what", "which", "who", "whom", "whose", "whatever", "whichever", "whoever",
        "we", "you", "he", "she", "it", "they", "me", "us", "him", "her", "them", "my", "your", "his",
        "its", "our", "their", "mine", "yours", "ours", "theirs", "myself", "yourself", "itself",
        "ourselves", "themselves", "someone", "something", "anyone", "anything", "everyone",
        "everything", "nobody", "nothing", "there", "here", "one",
        // Conjunctions and prepositions
        "and", "but", "or", "nor", "so", "yet", "for", "because", "since", "although", "though",
        "while", "whereas", "unless", "until", "if", "when", "whenever", "where", "wherever", "whether",
        "as", "than", "then", "after", "before", "once", "of", "to", "in", "on", "at", "by", "with",
        "without", "from", "into", "onto", "about", "above", "below", "under", "over", "between",
        "among", "through", "during", "against", "toward", "towards", "upon", "within", "around",
        "like", "plus", "via", "per", "instead", "including", "except", "unlike",
        // Auxiliaries and common verbs
        "is", "are", "was", "were", "be", "been", "being", "am", "do", "does", "did", "done", "have",
        "has", "had", "having", "would", "shall", "should", "can", "could", "might",
        "must", "need", "needs", "let", "lets", "get", "gets", "got", "make", "makes", "made", "go",
        "goes", "going", "went", "come", "comes", "came", "take", "takes", "took", "see", "saw", "seen",
        "know", "knew", "think", "thought", "say", "said", "says", "tell", "told", "want", "wants",
        "wanted", "look", "looks", "use", "used", "try", "tried", "keep", "kept", "give", "gave",
        "send", "sent", "check", "add", "fix", "put", "run", "start", "stop", "seems", "feel", "feels",
        "works", "work", "worked", "sounds", "sound", "means", "mean", "meant",
        // Adverbs and fillers people start with
        "also", "just", "only", "even", "still", "already", "again", "maybe", "perhaps", "probably",
        "actually", "really", "basically", "honestly", "anyway", "anyways", "otherwise", "however",
        "therefore", "thus", "hence", "now", "soon", "later", "today", "tomorrow",
        "yesterday", "tonight", "always", "never", "often", "sometimes", "usually", "not", "very",
        "too", "quite", "pretty", "rather", "almost", "especially", "definitely", "hopefully",
        "obviously", "apparently", "yes", "yeah", "yep", "nope", "ok", "okay", "sure", "well", "oh",
        "hey", "hi", "hello", "thanks", "thank", "please", "sorry", "how", "why", "lol", "haha",
        // Common nouns and adjectives a continuation opens with
        "good", "great", "fine", "nice", "cool", "new", "old", "first", "next", "last", "same",
        "different", "better", "best", "little", "lot", "lots", "bit", "time", "way", "thing",
        "things", "people", "day", "week", "half", "whole",
    )
}
