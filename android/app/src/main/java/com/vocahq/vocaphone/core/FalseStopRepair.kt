package com.vocahq.vocaphone.core

import com.vocahq.vocaphone.writing.PosTagger
import com.vocahq.vocaphone.writing.WritingText

/**
 * Joins a sentence the speech engine split at a thinking pause.
 *
 * Parakeet and Whisper write a pause in the middle of a clause as a full stop:
 * "We can meet this week. But not today." This repairs the stops the words
 * alone prove wrong, and leaves the rest:
 *
 * - The sentence before ends on a word no sentence ends on ("the", "my",
 *   "and"): "check the. Logs" → "check the logs".
 * - The sentence after is a dependent clause with nothing after it ("Because
 *   the server was down."): joined, with a comma before "although" and
 *   "whereas". Only when the tagger shows there is no main clause after it
 *   ("Because of the rain we stayed inside." stays). Not "Which": "Which is
 *   best depends on the task." is a full sentence.
 * - The sentence after opens with "and", "but", "or" or a preposition and has
 *   no verb ("And eggs.", "But not today.", "On the table."), after a sentence
 *   of three words or more: joined.
 *
 * A full clause after "And" or "But" is ordinary spoken English and stays as
 * spoken: there is no cleanup model on the phone to judge it. A question or an
 * exclamation is never joined to, nor is a stop after an abbreviation or a
 * title ("etc.", "Dr.").
 *
 * The verb, clause and name questions go to the bundled [PosTagger]
 * (`assets/keyboard/en-pos.bin`), which answers exactly as the iOS port's
 * does. Without it only the first rule runs. Runs in the dictation funnel,
 * never on the keyboard's composition thread.
 *
 * English prose only; [TranscriptRepair] decides that (step 3b). Ported from
 * VocaMac's `FalseStopRepair`, and the same as `FalseStopRepair` in
 * ios/VocaPhoneShared/FalseStopRepair.swift. Both are checked by
 * `assets/dictation/false_stops.json`.
 */
object FalseStopRepair {
    /** [joined] counts the stops removed or turned into commas. */
    data class Result(val text: String, val joined: Int)

    /**
     * What the rules need to know about words beyond the text itself.
     *
     * [isKnownWord]: whether a lowercase word is ordinary English vocabulary
     * (the keyboard's `en.txt`); a word after a removed stop is lowercased only
     * when it is one. [userWords]: the user's own words, lowercased, never
     * lowercased in the text. [tagger]: the bundled tagger, asked for at most
     * once per repair and only when a rule gets as far as needing it, so a
     * dictation with no candidate stop never loads it.
     */
    class Lexicon(
        val isKnownWord: (String) -> Boolean,
        val userWords: Set<String> = emptySet(),
        val tagger: () -> PosTagger? = { null },
    )

    fun repair(text: String, lexicon: Lexicon): Result {
        val stops = candidateStops(text)
        if (stops.isEmpty()) return Result(text, 0)
        val tagger = lazy(LazyThreadSafetyMode.NONE) { lexicon.tagger() }
        val result = StringBuilder(text)
        var joined = 0
        // From the end, so earlier offsets stay valid; each decision reads the
        // text as spoken.
        for (stop in stops.asReversed()) {
            val join = decide(stop, text, lexicon, tagger) ?: continue
            result.replace(stop.next.first, stop.next.last + 1, join.second)
            result.replace(stop.mark, stop.next.first, join.first)
            joined++
        }
        return Result(result.toString(), joined)
    }

    // ── Finding stops ──────────────────────────────────────────────────

    /** [mark] is the UTF-16 offset of the `.`; [next] the capitalised word after it. */
    private class Stop(val mark: Int, val previous: String, val next: IntRange)

    /**
     * A single full stop after a word, spaces, then a word with a capital first
     * letter only ("The", not "THE" or "iOS"). The next word is read in a
     * lookahead, not consumed, so it can be the word before the next stop:
     * "the. Very. Old" is two candidates.
     */
    private val CANDIDATE = Regex(
        "(?<![\\p{L}\\p{N}.'’-])([\\p{L}\\p{N}'’-]+)\\.[ \\t]+(?=(\\p{Lu}[\\p{Ll}'’]*)(?![\\p{L}\\p{N}]))",
    )

    private fun candidateStops(text: String): List<Stop> {
        val stops = ArrayList<Stop>()
        for (match in CANDIDATE.findAll(text)) {
            val previous = match.groups[1]!!
            // "Dr. Patel", "etc. And": the dot is the abbreviation's. The
            // titles ("mr", "dr", "st", "vs") are all in its list.
            if (SentenceAbbreviations.isNonTerminal(previous.value + ".")) continue
            stops += Stop(previous.range.last + 1, previous.value, match.groups[2]!!.range)
        }
        return stops
    }

    // ── Deciding ───────────────────────────────────────────────────────

    private fun decide(stop: Stop, text: String, lexicon: Lexicon, tagger: Lazy<PosTagger?>): Pair<String, String>? {
        val nextWord = text.substring(stop.next)
        val opener = nextWord.lowercase()
        val (body, terminator) = sentenceAfter(stop, text)

        // The sentence before ends on a word no sentence ends on.
        if (stop.previous.lowercase() in UNENDING_WORDS) {
            return " " to lowercasedIfSafe(nextWord, body, lexicon, tagger)
        }
        // Only a sentence that ends in a full stop (or the text's end): a "?"
        // or "!" says the speaker meant it on its own.
        if (terminator != '.' && terminator != null) return null

        SUBORDINATORS[opener]?.let { comma ->
            // "Because the server was down, we waited." is a full sentence:
            // its main clause follows the comma. Only a lone clause joins,
            // and only when the tagger can show it is one.
            if (',' in body) return null
            val loaded = tagger.value ?: return null
            if (!isLoneClause(tags(body, loaded))) return null
            return (if (comma) ", " else " ") to opener
        }
        // "That's it. And thanks." is two remarks; a phrase finishing a
        // sentence needs a sentence of some length before it to finish.
        if (opener !in COORDINATORS && opener !in PREPOSITIONS) return null
        if (wordCount(sentenceBefore(stop, text)) < 3) return null
        val loaded = tagger.value ?: return null
        if (hasVerb(tags(body, loaded))) return null
        return (if (opener == "but" || opener == "yet") ", " else " ") to opener
    }

    private const val NEWLINES = "\n\u000B\u000C\r\u0085  "
    private const val SPACES = " \t\n\u000B\u000C\r\u0085   "

    /**
     * The sentence that starts at the stop's next word: its text up to the
     * next sentence end or line break, and that end's mark.
     */
    private fun sentenceAfter(stop: Stop, text: String): Pair<String, Char?> {
        val start = stop.next.first
        var index = start
        while (index < text.length) {
            val unit = text[index]
            if (unit in NEWLINES) return text.substring(start, index) to null
            if (unit == '!' || unit == '?') return text.substring(start, index) to unit
            if (unit == '.') {
                var wordStart = index
                while (wordStart > 0 && text[wordStart - 1] !in SPACES) wordStart--
                if (!SentenceAbbreviations.isNonTerminal(text.substring(wordStart, index + 1))) {
                    return text.substring(start, index) to '.'
                }
            }
            index++
        }
        return text.substring(start) to null
    }

    /** The sentence that ends at the stop, back to the previous sentence end or line break. */
    private fun sentenceBefore(stop: Stop, text: String): String {
        var start = stop.mark
        while (start > 0 && text[start - 1] !in ".!?\n\r") start--
        return text.substring(start, stop.mark)
    }

    private val WORD = Regex("[\\p{L}\\p{N}']+")

    private fun wordCount(text: String): Int = WORD.findAll(text).count()

    /**
     * The tags of [sentence]'s words, read with its first letter in lowercase:
     * a capitalised opener reads as a name to the tagger ("Logs before lunch"
     * is NNP), a lowercase one by what the word is ("logs" NNS, "paris" NNP).
     *
     * [limit] tags only the first tokens: the tagger reads two words ahead and
     * none behind the first, so the first word's tag from its first three
     * tokens is the one the whole sentence would give it.
     */
    private fun tags(sentence: String, tagger: PosTagger, limit: Int = Int.MAX_VALUE): List<String> {
        val lowered = sentence.take(1).lowercase() + sentence.drop(1)
        val tokens = WritingText.tokenize(lowered).take(limit)
        val tagged = tagger.tag(tokens.map { it.text })
        return tokens.indices.filter { tokens[it].isWord }.map { tagged[it] }
    }

    /**
     * Whether any word is a verb or a modal. A token the treebank splits
     * carries its pieces' tags joined with "+" ("don't" is VBP+RB).
     */
    private fun hasVerb(tags: List<String>): Boolean =
        tags.any { tag -> tag.split('+').any { it.startsWith("VB") || it == "MD" } }

    private val NOMINAL_TAGS = setOf("DT", "PRP", "PRP$", "NN", "NNS", "NNP", "NNPS", "EX", "CD", "WP", "PDT")
    private val FINITE_TAGS = setOf("VBD", "VBP", "VBZ", "MD")

    /**
     * Whether a sentence opened by a subordinator (`tags[0]`) is only that
     * clause, with no main clause after it. Either it has no finite verb
     * ("Because of the rain.", "Than the old one.") or exactly one finite verb
     * group whose subject comes straight after the opener ("Because the server
     * was down.", "Than I thought."). Not "Because of the rain we stayed
     * inside." (the verb belongs to "we", after a phrase), nor "Although it
     * rained we went out." (two verb groups). A verb group is verbs in a row,
     * with "not" or another adverb inside ("was not working").
     */
    private fun isLoneClause(tags: List<String>): Boolean {
        var groups = 0
        var inGroup = false
        var finite = false
        for (tag in tags.drop(1)) {
            val pieces = tag.split('+')
            val verbal = pieces.any { it.startsWith("VB") || it == "MD" }
            if (verbal) {
                if (!inGroup) {
                    inGroup = true
                    finite = false
                }
                if (!finite && pieces.any { it in FINITE_TAGS }) {
                    finite = true
                    groups++
                }
            } else if (!(inGroup && pieces.first() == "RB")) {
                inGroup = false
            }
        }
        if (groups == 0) return true
        return groups == 1 && tags.size > 1 && tags[1].substringBefore('+') in NOMINAL_TAGS
    }

    /**
     * [word] lowercased when it is an ordinary word and not a name; as spoken
     * otherwise ("the. Priya" → "the Priya"). A name is a word that keeps its
     * capital mid-sentence ("May", "Monday"), is not in the English word list,
     * is one of the user's words, or that the tagger reads as a proper noun
     * ("paris", "google").
     */
    private fun lowercasedIfSafe(word: String, sentence: String, lexicon: Lexicon, tagger: Lazy<PosTagger?>): String {
        val lowered = word.lowercase()
        val base = lowered.replace('’', '\'').substringBefore('\'')
        if (base == "i" || base in KEEPS_CAPITAL) return word
        if (base in COORDINATORS || base in SUBORDINATORS || base in PREPOSITIONS || base in UNENDING_WORDS) {
            return lowered
        }
        if (!lexicon.isKnownWord(lowered) || lowered in lexicon.userWords) return word
        val loaded = tagger.value ?: return lowered
        val first = tags(sentence, loaded, limit = 3).firstOrNull()?.substringBefore('+')
        return if (first == "NNP" || first == "NNPS") word else lowered
    }

    // ── Word lists ─────────────────────────────────────────────────────

    /**
     * Words a sentence never ends on. Not "to", "in", "on", "of" or "is":
     * "log in.", "what it is." and "the one I was thinking of." are real
     * endings. Not "her" ("call her.") or "though" ("thanks, though.").
     */
    val UNENDING_WORDS: Set<String> = setOf(
        "a", "an", "the", "my", "your", "our", "their", "its",
        "and", "but", "or", "nor", "because", "although", "unless", "whereas", "than", "very",
    )

    /** Openers that join with no comma ("and eggs") or, for "but" and "yet", after one. */
    val COORDINATORS: Set<String> = setOf("and", "but", "or", "nor", "yet")

    /**
     * Openers of a dependent clause, and whether a comma goes before them.
     * Not "which": "Which is best depends on the task." is a sentence.
     */
    val SUBORDINATORS: Map<String, Boolean> = mapOf(
        "because" to false, "unless" to false, "than" to false,
        "although" to true, "whereas" to true,
    )

    /** Prepositions that open a phrase finishing the sentence before ("I left it. On the table."). */
    val PREPOSITIONS: Set<String> = setOf(
        "of", "to", "in", "on", "at", "for", "with", "from", "by", "into", "about", "until", "without",
    )

    /** Words that are names often enough to keep their capital mid-sentence (VocaMac's `EditMerge.keepsCapital`). */
    val KEEPS_CAPITAL: Set<String> = setOf(
        "may", "will", "mark", "bill", "pat", "sue", "rose", "june", "april", "august", "grace", "hope",
        "joy", "faith", "frank", "jack", "max", "art", "ray", "dawn", "summer", "victor", "chase",
        "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
        "january", "february", "march", "september", "october", "november", "december",
    )
}
