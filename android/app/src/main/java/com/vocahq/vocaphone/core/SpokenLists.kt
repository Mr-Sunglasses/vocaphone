package com.vocahq.vocaphone.core

/**
 * Lays out a list the speaker dictated, and carries out "scratch that".
 *
 * - **Lists.** "first … second … third …", "one … two …", "number one …
 *   number two …" become a numbered list, and "bullet point …", "new bullet …"
 *   a bulleted one, one item per line, after the words that introduce it
 *   (which end on a colon). Every one of those is also an ordinary word, so a
 *   list needs two or more markers in sequence (1, 2, 3 …, or two bullets),
 *   each with words of its own after it; a single "First, I want to say…"
 *   stays as spoken. A marker counts only where it can open a clause: at the
 *   start, after a mark or a line break, or after a word that does not make it
 *   part of the sentence ("the first time", "came second", "a bullet point").
 *   A word after it that makes it a noun ("second time", "first of", "one
 *   more", "number one is") leaves it alone too. A bare "one", "two" needs
 *   more: the list must open the dictation or follow a mark, and once the
 *   engine writes punctuation each number must be set off by it ("One, buy
 *   milk. Two, call mom.").
 * - **"scratch that" / "delete that".** Removes the sentence before it in the
 *   same dictation, and itself. Only as a clause of its own: after a mark or a
 *   line break and before one or the end ("I'll come at five. Scratch that.
 *   I'll come at six."), so "can you delete that?" and "scratch that itch"
 *   stay. "delete that" must also end a sentence ("Delete that, please" is a
 *   request). A command with nothing before it is left as spoken, unless an
 *   earlier one in the same dictation emptied what was there.
 *
 * [shape] runs early in the funnel, so repair and styling finish each item as a
 * line of its own; [mark] numbers or bullets those lines once every later stage
 * has run, so nothing can take "1." for a sentence or a figure. English only,
 * rules only, and a setting of its own, off by default. Mirrors
 * `SpokenLists.swift`; both read `assets/dictation/spoken_lists.json`.
 */
object SpokenLists {

    /**
     * Where a shaped text's list is: each item starts on one of [starts] (line
     * numbers, in order) and runs to the next one, or to the last of [lines].
     * An item spans more than one line only where the speaker dictated a break.
     */
    data class Layout(val starts: List<Int>, val lines: Int, val numbered: Boolean) {
        val firstLine: Int get() = starts.first()
    }

    /** The text [shape] wrote, and where its list is, if it found one. */
    data class Shaped(val text: String, val layout: Layout?)

    /** [shape] and [mark] together: the stage on its own, as the fixtures' `apply` cases read it. */
    fun format(text: String): String {
        val shaped = shape(text)
        val layout = shaped.layout ?: return shaped.text
        val capitalizes = text.firstOrNull { it.isLetter() }?.isUpperCase() == true
        return mark(if (capitalizes) capitalizingItems(shaped.text, layout) else shaped.text, layout, keepingStops = emptySet())
    }

    /** [text] with its "scratch that" commands carried out and its list, if any, split into lines. */
    fun shape(text: String): Shaped = list(scratch(text))

    // region Scratch that

    private val COMMAND = Regex("\\b(scratch|delete) that\\b", RegexOption.IGNORE_CASE)
    private const val TERMINATORS = ".!?…"
    private const val CLAUSE_MARKS = ".!?…,;:"

    /** [text] with every "scratch that" that stands as its own clause carried out. */
    fun scratch(text: String): String {
        var result = text
        var deleted = false
        var from = 0
        val capitalizes = text.firstOrNull { it.isLetter() }?.isUpperCase() == true
        while (from <= result.length) {
            val match = COMMAND.find(result, from) ?: break
            from = match.range.last + 1
            val before = result.substring(0, match.range.first)
            val after = result.substring(match.range.last + 1)
            val trail = after.takeWhile { it in CLAUSE_MARKS }
            val rest = after.substring(trail.length)
            if (rest.isNotEmpty() && !rest.first().isWhitespace()) continue
            val endsClause = trail.isNotEmpty() || rest.trimStart(' ', '\t').let { it.isEmpty() || it.first() == '\n' }
            val endsSentence = trail.isEmpty() || trail.first() in TERMINATORS
            val head = before.trimEnd(' ', '\t')
            val opensClause = head.isEmpty() || head.last() == '\n' || head.last() in CLAUSE_MARKS
            val isDelete = match.groupValues[1].equals("delete", ignoreCase = true)
            if (!opensClause || !endsClause || (isDelete && !endsSentence) || isQuoted(before)) continue

            val body = head.trimEnd { it in ",;: \t\n" }
            val start = when {
                body.any { it.isLetterOrDigit() } -> sentenceStart(body)
                deleted -> head.length
                else -> continue
            }
            val prefix = result.substring(0, start).trimEnd(' ', '\t')
            var remainder = if (prefix.isEmpty()) rest.trimStart() else rest.trimStart(' ', '\t')
            if (capitalizes) remainder = capitalized(remainder)
            val joiner = if (prefix.isEmpty() || prefix.endsWith('\n') || remainder.isEmpty() || remainder.startsWith('\n')) "" else " "
            result = prefix + joiner + remainder
            from = prefix.length
            deleted = true
        }
        return result
    }

    /**
     * Where the sentence that [body] ends begins: after the last stop (and any
     * closing quote or bracket on it) or line break before its end. When a
     * stop might end a sentence it is taken to, so a command never removes
     * more than one: only a title before a name ("Dr. Smith") is passed over,
     * since nothing else is sure not to end one ("plan B.", "at 9 a.m.").
     */
    private fun sentenceStart(body: String): Int {
        for (index in body.length - 2 downTo 0) {
            if (body[index] == '\n') return index + 1
            if (body[index] !in TERMINATORS || isTitle(body, index)) continue
            var after = index + 1
            while (after < body.length - 1 && body[after] in CLOSERS) after += 1
            if (body[after].isWhitespace()) return after
        }
        return 0
    }

    /** Quotes and brackets that close on a sentence's stop: `She said "hello."` */
    private const val CLOSERS = "\"”’')]"

    /** Whether the full stop at [stop] in [text] closes a title that a name follows. */
    private fun isTitle(text: String, stop: Int): Boolean {
        if (text[stop] != '.') return false
        var start = stop
        while (start > 0 && text[start - 1].isLetter()) start -= 1
        if (start > 0 && !text[start - 1].isWhitespace() && text[start - 1] !in "\"“(") return false
        return text.substring(start, stop).lowercase() in TITLES
    }

    /** Titles written with a full stop before a name, which never end a sentence. */
    val TITLES: Set<String> = setOf("dr", "mr", "mrs", "ms", "mx", "prof", "rev", "capt", "lt", "sgt")

    /**
     * Whether [before] leaves a quotation open: what someone said is not a
     * command. A single quote opens one only at a word's start ("'Monday")
     * and closes one only at its end ("Monday.'"), so the apostrophe inside
     * "don't" is neither.
     */
    private fun isQuoted(before: String): Boolean {
        if (before.count { it == '"' } % 2 == 1 || before.count { it == '“' } > before.count { it == '”' }) return true
        var open = 0
        for (index in before.indices) {
            val character = before[index]
            if (character != '\'' && character != '‘' && character != '’') continue
            val previous = before.getOrNull(index - 1)
            val next = before.getOrNull(index + 1)
            val opens = character != '’' && (previous == null || previous.isWhitespace() || previous in "(\"“") &&
                next != null && next.isLetterOrDigit()
            val closes = character != '‘' && previous != null && !previous.isWhitespace() &&
                (next == null || !next.isLetterOrDigit())
            if (opens) open += 1 else if (closes && open > 0) open -= 1
        }
        return open > 0
    }

    // endregion

    // region Lists

    private enum class Family { ORDINAL, NUMBER, CARDINAL, BULLET }

    /** A list marker over words [start] until [end]; [start] includes a joining "and" or "then". */
    private class Marker(val start: Int, val end: Int, val family: Family, val value: Int)

    private class Word(
        val start: Int,
        val end: Int,
        val leading: String,
        val core: String,
        val trailing: String,
        val breakBefore: Boolean,
    )

    private val ORDINALS: Map<String, Int> = listOf(
        "first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth", "ninth", "tenth",
    ).withIndex().flatMap { (index, word) -> listOf(word to index + 1, "${word}ly" to index + 1) }.toMap()

    private val CARDINALS: Map<String, Int> = listOf(
        "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten",
    ).withIndex().flatMap { (index, word) -> listOf(word to index + 1, "${index + 1}" to index + 1) }.toMap()

    /** Words that join a marker to the item before it: "buy milk and then second call mom". */
    private val JOINERS = setOf("and", "then")

    /** Words that, right before a marker, make it part of the sentence: "the first time", "came second". */
    val PRECEDERS: Set<String> = setOf(
        "a", "an", "the", "my", "your", "his", "her", "its", "our", "their", "this", "that", "these", "those",
        "each", "every", "another", "any", "some", "very", "at", "in", "on", "for", "to", "of", "from", "by",
        "with", "into", "onto", "than", "or", "nor", "is", "was", "are", "were", "be", "been", "being", "am",
        "it's", "he's", "she's", "that's", "what's", "who's", "came", "come", "comes", "coming", "finished",
        "finish", "finishes", "ranked", "rank", "ranks", "placed", "born", "went", "go", "goes", "put", "get",
        "got", "gets", "take", "took", "takes", "just", "only", "not", "never", "no", "whose", "which", "number",
        "page", "chapter", "part", "level", "grade", "round", "floor", "room", "gate", "version", "season",
        "episode", "step", "phase", "row", "seat", "table", "track", "volume", "issue", "use", "add", "using",
    )

    /** Words that, right after a marker, make it a noun or a quantity: "second time", "one more", "number one is". */
    val FOLLOWERS: Set<String> = setOf(
        "of", "and", "or", "nor", "to", "than", "is", "was", "are", "were", "be", "has", "had", "have", "will",
        "would", "can", "could", "should", "time", "times", "place", "half", "hand", "handed", "guess",
        "guessing", "guessed", "opinion", "chance", "nature", "thought", "thoughts", "look", "rate", "class",
        "grade", "floor", "base", "cousin", "cousins", "person", "round", "try", "attempt", "day", "days",
        "week", "weeks", "month", "months", "year", "years", "hour", "hours", "minute", "minutes", "second",
        "seconds", "quarter", "thing", "things", "one", "ones", "two", "three", "date", "dates", "prize",
        "name", "language", "born", "degree", "gear", "edition", "draft", "season", "episode", "chapter",
        "period", "line", "lady", "aid", "impression", "impressions", "love", "step", "steps", "priority",
        "pick", "choice", "option", "fan", "fans", "hundred", "thousand", "million", "billion", "more", "less",
        "at", "in", "on", "by", "for", "from", "with", "sight", "glance", "list", "lists", "point", "points",
        "format", "formatting", "style", "best", "most", "last", "next", "other", "another", "come", "served",
    )

    private const val OPENING_MARKS = ".!?…:;,"

    private fun words(text: String): List<Word> {
        val words = ArrayList<Word>()
        var last = 0
        for (match in RUN.findAll(text)) {
            val piece = match.value
            var start = 0
            while (start < piece.length && !piece[start].isLetterOrDigit()) start += 1
            var end = piece.length
            while (end > start && !piece[end - 1].isLetterOrDigit()) end -= 1
            words += Word(
                match.range.first,
                match.range.last + 1,
                piece.substring(0, start),
                piece.substring(start, end).lowercase(),
                piece.substring(end),
                '\n' in text.substring(last, match.range.first),
            )
            last = match.range.last + 1
        }
        return words
    }

    private val RUN = Regex("\\S+")

    /** [text] with its first dictated list split into an introduction and one line per item. */
    private fun list(text: String): Shaped {
        val words = words(text)
        if (words.size < 4) return Shaped(text, null)
        val punctuated = text.any { it in ".!?,;:" }
        val markers = words.indices.mapNotNull { marker(words, it, punctuated) }
        for (first in markers) {
            if (first.family != Family.BULLET && first.value != 1) continue
            val run = mutableListOf(first)
            for (next in markers) {
                // Each item has a word of its own: "one, two, three" counts, it lists nothing.
                if (next.start <= run.last().end || next.family != first.family) continue
                // Out of order ("first … third … second") is not a dictated list: it ends the run.
                if (first.family != Family.BULLET && next.value != run.size + 1) break
                run += next
            }
            if (run.size >= 2) return build(text, words, run) ?: continue
        }
        return Shaped(text, null)
    }

    private fun build(text: String, words: List<Word>, run: List<Marker>): Shaped? {
        val intro = text.substring(0, words[run[0].start].start).trimEnd()
        val items = run.mapIndexed { index, marker ->
            val from = words[marker.end].start
            val to = if (index + 1 < run.size) words[run[index + 1].start].start else text.length
            // A break the speaker dictated inside an item stays; the ones at
            // its edges are the list's own.
            text.substring(from, to)
                .split('\n')
                .joinToString("\n") { it.replace(SPACE, " ").trim() }
                .trim()
                .trimStart { it in ",.:;)-–— " }
                .trimEnd { it in ",;: " }
                .trim()
        }
        if (items.any { item -> item.none { it.isLetterOrDigit() } }) return null
        var line = if (intro.isEmpty()) 0 else intro.count { it == '\n' } + 1
        val starts = items.map { item -> line.also { line += item.count { it == '\n' } + 1 } }
        val lines = if (intro.isEmpty()) items else listOf(intro) + items
        return Shaped(lines.joinToString("\n"), Layout(starts, line, run[0].family != Family.BULLET))
    }

    private val SPACE = Regex("[ \\t]+")

    private fun marker(words: List<Word>, index: Int, punctuated: Boolean): Marker? {
        val word = words[index]
        if (word.leading.isNotEmpty() && word.leading != "(") return null
        fun next(offset: Int) = words.getOrNull(index + offset)
        val family: Family
        val value: Int
        var end: Int
        val ordinal = ORDINALS[word.core]
        val cardinal = CARDINALS[word.core]
        when {
            ordinal != null -> {
                family = Family.ORDINAL
                value = ordinal
                end = index + 1
                if (value == 1 && word.trailing.isEmpty() && next(1)?.core == "of" &&
                    next(1)?.trailing?.isEmpty() == true && next(2)?.core == "all"
                ) {
                    end = index + 3
                }
            }
            word.core == "number" && word.trailing.isEmpty() && next(1)?.leading?.isEmpty() == true &&
                next(1)?.core?.let { CARDINALS[it] } != null -> {
                family = Family.NUMBER
                value = CARDINALS.getValue(next(1)!!.core)
                end = index + 2
            }
            cardinal != null -> {
                // Once the engine punctuates, a spoken number is set off by a mark: "One, buy milk."
                if (punctuated && (word.trailing.isEmpty() || word.trailing.first() !in ",.:)")) return null
                family = Family.CARDINAL
                value = cardinal
                end = index + 1
            }
            word.core == "bullet" && word.trailing.isEmpty() && next(1)?.core == "point" -> {
                family = Family.BULLET
                value = 0
                end = index + 2
            }
            (word.core == "new" || word.core == "next") && word.trailing.isEmpty() && next(1)?.core == "bullet" -> {
                family = Family.BULLET
                value = 0
                end = index + 2
                if (next(1)?.trailing?.isEmpty() == true && next(2)?.core == "point") end = index + 3
            }
            else -> return null
        }
        if (end >= words.size) return null
        // Only the last word of a marker may carry a mark: "bullet, point" is two words.
        if ((index until end - 1).any { words[it].trailing.isNotEmpty() }) return null
        val trailing = words[end - 1].trailing
        // "I came first." ends the sentence: nothing is listed after it.
        if ((family == Family.ORDINAL || family == Family.BULLET) && trailing.any { it in "!?" || it == '.' }) {
            return null
        }
        if (trailing.isEmpty() && words[end].core in FOLLOWERS) return null
        if (words[end].core.isEmpty()) return null

        var start = index
        if (family == Family.BULLET || value > 1) {
            while (start > 0 && index - start < 2 && words[start - 1].core in JOINERS &&
                words[start - 1].trailing.isEmpty() && !words[start].breakBefore
            ) {
                start -= 1
            }
        }
        fun opens(at: Int) = at == 0 || words[at].breakBefore || words[at - 1].trailing.any { it in OPENING_MARKS }
        fun follows(at: Int) = at > 0 && words[at - 1].trailing.isEmpty() && words[at - 1].core !in PRECEDERS
        val eligible = when {
            family == Family.CARDINAL && value == 1 -> opens(start)
            family == Family.CARDINAL -> opens(start) || (!punctuated && follows(start))
            // A joining "and" or "then" is itself a clause boundary.
            else -> start < index || opens(start) || opens(index) || follows(start)
        }
        return if (eligible) Marker(start, end, family, value) else null
    }

    /**
     * [text], shaped by [shape] and finished by the rest of the funnel, with
     * each item numbered or bulleted and the line before them ending on a
     * colon. A sentence stop the styles gave an item's last line goes; a
     * question or exclamation mark stays, and so does a stop the speaker named
     * on the lines in [keepingStops]. Left as it is if the line count no longer
     * matches.
     */
    fun mark(text: String, layout: Layout, keepingStops: Set<Int>): String {
        val lines = text.split("\n")
        if (lines.size != layout.lines) return text
        return lines.mapIndexed { index, line ->
            if (index == layout.firstLine - 1) return@mapIndexed introducing(line)
            if (index < layout.firstLine) return@mapIndexed line
            val position = layout.starts.indexOfLast { it <= index }
            val last = (layout.starts.getOrNull(position + 1) ?: layout.lines) - 1
            var item = line.trim()
            if (index == last) {
                if (index !in keepingStops && item.endsWith('.') && !item.endsWith("..") && !endsWithAbbreviation(item)) {
                    item = item.dropLast(1)
                }
                item = item.trimEnd { it in ",;:" }
            }
            if (index == layout.starts[position]) (if (layout.numbered) "${position + 1}. " else "- ") + item else item
        }.joinToString("\n")
    }

    /**
     * [text] with the first letter of each item a capital. The funnel runs it
     * right after styling, before the user's vocabulary, so a saved "iPhone"
     * opening an item keeps its spelling.
     */
    fun capitalizingItems(text: String, layout: Layout): String {
        val lines = text.split("\n")
        if (lines.size != layout.lines) return text
        return lines.mapIndexed { index, line -> if (index in layout.starts) capitalized(line) else line }
            .joinToString("\n")
    }

    /** Whether [item]'s final full stop belongs to its last word: "9 a.m.", "U.S.", "etc.". */
    private fun endsWithAbbreviation(item: String): Boolean {
        val word = item.substringAfterLast(' ').dropLast(1).trimStart { !it.isLetterOrDigit() }
        return '.' in word || word.lowercase() in ABBREVIATIONS || word.lowercase() in TITLES
    }

    /** Words whose full stop is part of the word, kept on a list item. */
    private val ABBREVIATIONS = setOf("etc", "inc", "ltd", "co", "corp", "jr", "sr", "vs", "approx")

    private fun introducing(line: String): String {
        val trimmed = line.trimEnd()
        val last = trimmed.lastOrNull() ?: return line
        return when {
            last in "?!:" || trimmed.endsWith("..") || last == '…' -> trimmed
            last in ".,;" -> trimmed.dropLast(1) + ":"
            last.isLetterOrDigit() -> "$trimmed:"
            else -> trimmed
        }
    }

    // endregion

    private fun capitalized(text: String): String {
        val index = text.indexOfFirst { it.isLetterOrDigit() }
        if (index < 0 || !text[index].isLowerCase()) return text
        return text.substring(0, index) + text[index].uppercase() + text.substring(index + 1)
    }
}
