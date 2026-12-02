package com.vocahq.vocaphone.core

/**
 * Writes the punctuation and layout a speaker dictates by name: "comma",
 * "period" / "full stop", "question mark", "exclamation mark", "colon",
 * "semicolon", "new line" and "new paragraph".
 *
 * Every one of those is also an ordinary English word, so a name is only taken
 * for a mark when its neighbours say it is one, and left as spoken otherwise:
 *
 * - A mark needs a word right before it: "comma" opening a dictation is the
 *   word. Nor a determiner ("the period", "a comma", "my period") or, for
 *   "period", a word it makes a span of time with ("trial period", "the
 *   Jurassic period": a capital in mid-sentence is a name's). A word after it
 *   that makes it a noun ("period of", "comma separated", "colon cancer")
 *   leaves it alone too.
 * - A mark the engine already wrote beside the name is not doubled: "see you
 *   tomorrow, comma we should" types one comma, and a different mark the
 *   engine guessed from the pause gives way to the one the speaker named.
 * - "new line" and "new paragraph" follow VocaMac's guards: not after a
 *   determiner or preposition ("draw a new line", "skip to next paragraph"),
 *   and not before a word that makes the phrase a subject ("new line of
 *   thinking").
 *
 * A sentence a named mark ends opens with a capital when the text writes
 * capitals at all (its first letter is one), which is what the gateway's
 * already-styled text needs; on-device text is styled after this anyway.
 *
 * English only, and a setting of its own: VocaMac writes dictated marks only
 * through its opt-in cleanup model, and line breaks only in the styles that ask
 * for them, so this is off until the user turns it on. Mirrors
 * `SpokenPunctuation.swift`; both read `assets/dictation/spoken_punctuation.json`.
 */
object SpokenPunctuation {

    /** What a dictated name writes: a mark after the word before it, or a break. */
    private data class Command(val words: List<String>, val text: String, val isLayout: Boolean)

    /** Names, longest first so "new paragraph" is not read as "new" and "full stop" is matched whole. */
    private val COMMANDS = listOf(
        Command(listOf("exclamation", "mark"), "!", false),
        Command(listOf("exclamation", "point"), "!", false),
        Command(listOf("question", "mark"), "?", false),
        Command(listOf("full", "stop"), ".", false),
        Command(listOf("new", "paragraph"), "\n\n", true),
        Command(listOf("next", "paragraph"), "\n\n", true),
        Command(listOf("new", "line"), "\n", true),
        Command(listOf("next", "line"), "\n", true),
        Command(listOf("newline"), "\n", true),
        Command(listOf("comma"), ",", false),
        Command(listOf("period"), ".", false),
        Command(listOf("colon"), ":", false),
        Command(listOf("semicolon"), ";", false),
    )

    /** Words that make the name after them a noun: "the period", "a new line". */
    val DETERMINERS: Set<String> = setOf(
        "a", "an", "the", "this", "that", "these", "those", "each", "every", "another",
        "my", "your", "our", "their", "its", "his", "her", "some", "any", "per", "no",
        "same", "whole", "entire", "single", "blank", "empty", "one", "first", "last",
        "extra", "missing",
    )

    /** Prepositions that make "new line" / "next paragraph" a place: "skip to next paragraph", "on new line". */
    val LAYOUT_PREPOSITIONS: Set<String> = setOf(
        "to", "on", "in", "at", "from", "into", "onto", "for", "with", "by",
    )

    /** Words that make "period" a span of time rather than a full stop. */
    val PERIOD_MODIFIERS: Set<String> = setOf(
        "trial", "grace", "waiting", "time", "cooling", "notice", "probation", "probationary",
        "billing", "reporting", "transition", "transitional", "warranty", "holding", "review",
        "lockup", "rest", "refractory", "incubation", "gestation", "study", "school", "class",
        "second", "third", "fourth", "fifth", "next", "short", "long", "brief", "extended",
        "specified", "given", "certain", "set", "initial", "early", "late", "historical",
        "historic", "medieval", "modern", "colonial", "classical", "ice", "free", "sample",
        "payment", "accounting", "fiscal", "summer", "winter", "spring", "autumn", "fall",
        "busy", "quiet", "peak", "off", "post", "pre", "interim", "recovery", "settling",
        "honeymoon", "adjustment", "evaluation", "assessment", "election", "voting", "final",
    )

    /** Words that make the name of another mark after them the mark itself: "the serial comma". */
    val MARK_MODIFIERS: Set<String> = setOf(
        "oxford", "serial", "inverted", "decimal", "trailing", "leading", "double", "single",
        "stray", "extra", "missing", "big", "huge", "little", "small",
    )

    /** Words that, right after a name, make it a noun or a subject. */
    val CONTINUATIONS: Set<String> = setOf(
        "of", "between", "across", "through", "versus", "vs", "is", "was", "are", "were",
        "has", "have", "had", "reads", "read", "looks", "seems", "means", "works", "counts",
        "separated", "delimited", "splice", "splices", "key", "sign", "symbol", "symbols",
        "character", "characters", "button", "cancer", "pain", "pains", "cramps", "tracker",
        "marks", "points", "ends", "ended", "starts", "started", "lasts", "lasted", "covers",
    )

    /**
     * Words that, right after a mark's name, make it a noun: "comma separated",
     * "colon cancer". Narrower than [CONTINUATIONS], which guards "new line": a
     * verb after a mark is the next clause ("Hi Sam comma are you free"), so
     * only nouns and participles that compound with the name count. "period
     * of" is checked on its own.
     */
    val MARK_NOUNS: Set<String> = setOf(
        "separated", "delimited", "splice", "splices", "key", "sign", "symbol", "symbols",
        "character", "characters", "button", "cancer", "pain", "pains", "cramps", "tracker",
        "marks", "points",
    )

    /** Sentence and clause marks the engine may have written beside a name. */
    private const val REPLACEABLE_MARKS = ",.;:!?…"

    /** `text` with every dictated name its neighbours prove is a command written as its mark or break. */
    fun apply(text: String): String = dictate(text).text

    /**
     * A mark the speaker named, and the word it went on: the [occurrence]-th of
     * the [count] words spelled [word] (lowercased) in the dictation.
     */
    data class DictatedMark(val word: String, val occurrence: Int, val count: Int, val mark: String)

    /** The text [dictate] wrote, and the marks it named. */
    data class Dictation(val text: String, val marks: List<DictatedMark>)

    /** [apply], and the marks it wrote, for [reassert] once the later stages have run. */
    fun dictate(text: String): Dictation {
        val chunks = split(text)
        if (chunks.isEmpty()) return Dictation(text, emptyList())
        val capitalizes = text.firstOrNull { it.isLetter() }?.isUpperCase() ?: false
        var index = 0
        while (index < chunks.size) {
            val command = match(chunks, index)
            if (command == null) {
                index += 1
                continue
            }
            val length = command.words.size
            // Inside quotes or brackets a name is what someone said or wrote:
            // `He wrote "milk comma eggs"` keeps its words.
            if (isQuoted(chunks, index)) {
                index += 1
                continue
            }
            if (!command.isLayout) {
                if (!isMark(chunks, index, length)) {
                    index += 1
                    continue
                }
                val previous = chunks[markTarget(chunks, index)]
                previous.trailing = previous.trailing.trimEnd { it in REPLACEABLE_MARKS } + command.text
                previous.dictated = command.text
                repeat(length) { chunks.removeAt(index) }
                if (index < chunks.size) {
                    if (capitalizes && command.text in ".?!") capitalizeFirstLetter(chunks[index])
                    if (chunks[index].space.isEmpty()) chunks[index].space = " "
                }
            } else {
                if (!isLayout(chunks, index, length)) {
                    index += 1
                    continue
                }
                // A break already written before this one stays: "new line new
                // line" is a blank line, not one break.
                val breaks = chunks[index].space.filter { it == '\n' } + command.text
                repeat(length) { chunks.removeAt(index) }
                if (index < chunks.size) {
                    chunks[index].space = breaks
                    if (capitalizes) capitalizeFirstLetter(chunks[index])
                } else {
                    chunks += Chunk(breaks, "", "", "")
                }
            }
        }
        val result = StringBuilder()
        val marks = ArrayList<DictatedMark>()
        val seen = HashMap<String, Int>()
        chunks.forEachIndexed { position, chunk ->
            if (position != 0 || '\n' in chunk.space) result.append(chunk.space)
            result.append(chunk.leading).append(chunk.core).append(chunk.trailing)
            if (chunk.core.isNotEmpty()) {
                val occurrence = seen[chunk.key] ?: 0
                chunk.dictated?.let { marks += DictatedMark(chunk.key, occurrence, 0, it) }
                seen[chunk.key] = occurrence + 1
            }
        }
        return Dictation(result.toString(), marks.map { it.copy(count = seen[it.word] ?: 0) })
    }

    /**
     * [text] with every mark the speaker named back on its word, as named.
     *
     * Repair, grammar and the styles read marks as a model's guesses and
     * rewrite them: a sentence that opens "is it" gets a question mark, a line
     * may not end on a colon, Casual drops a final full stop, Excited turns it
     * into "!". A named mark is not a guess, so once they have run each one is
     * put back after the word it went on, replacing whatever mark is there now;
     * after a named "." "?" or "!" the next word gets its capital when
     * [capitalizing]. Only when the word is still there as many times as it
     * was dictated: repair dropping a false start or a stutter ("we comma we
     * should ship", "I I comma think") or a correction dropping a value would
     * otherwise move the mark onto another copy of the word, so there the
     * funnel's text is left as it is.
     */
    fun reassert(marks: List<DictatedMark>, text: String, capitalizing: Boolean): String {
        if (marks.isEmpty()) return text
        val runs = RUN.findAll(text).map { it.range }.toList()
        if (runs.isEmpty()) return text
        val pieces = runs.map { text.substring(it) }.toMutableList()
        val keys = pieces.map { parts(it).second.lowercase() }
        for (mark in marks) {
            if (keys.count { it == mark.word } != mark.count) continue
            var seen = 0
            var target = -1
            for (index in keys.indices) {
                if (keys[index] != mark.word) continue
                if (seen == mark.occurrence) {
                    target = index
                    break
                }
                seen += 1
            }
            if (target < 0) continue
            val (leading, core, trailing) = parts(pieces[target])
            pieces[target] = leading + core + trailing.trimEnd { it in REPLACEABLE_MARKS } + mark.mark
            val next = pieces.getOrNull(target + 1)
            val first = next?.firstOrNull()
            if (capitalizing && mark.mark in ".?!" && next != null && first != null && first.isLowerCase()) {
                pieces[target + 1] = first.uppercase() + next.substring(1)
            }
        }
        val result = StringBuilder(text.substring(0, runs[0].first))
        runs.forEachIndexed { index, run ->
            result.append(pieces[index])
            val end = if (index + 1 < runs.size) runs[index + 1].first else text.length
            result.append(text, run.last + 1, end)
        }
        return result.toString()
    }

    private val RUN = Regex("\\S+")

    /**
     * The lines of [text] whose last word is one the speaker named a full stop
     * after, by the same count [reassert] checks: a list item keeps that stop
     * where [SpokenLists.mark] drops the ones the styles add.
     */
    fun namedStopLines(marks: List<DictatedMark>, text: String): Set<Int> {
        val stops = marks.filter { it.mark == "." }
        if (stops.isEmpty()) return emptySet()
        val runs = RUN.findAll(text).toList()
        val keys = runs.map { parts(it.value).second.lowercase() }
        val lines = HashSet<Int>()
        for (mark in stops) {
            if (keys.count { it == mark.word } != mark.count) continue
            val target = keys.indices.filter { keys[it] == mark.word }.getOrNull(mark.occurrence) ?: continue
            val end = runs[target].range.last + 1
            val next = runs.getOrNull(target + 1)
            // Only the line's last word: a stop inside an item is the item's own sentence.
            if (next == null || '\n' in text.substring(end, next.range.first)) {
                lines += text.substring(0, end).count { it == '\n' }
            }
        }
        return lines
    }

    /** The punctuation before a word, the word, and the punctuation after it. */
    private fun parts(piece: String): Triple<String, String, String> {
        var start = 0
        while (start < piece.length && !isWordCharacter(piece[start])) start += 1
        var end = piece.length
        while (end > start && !isWordCharacter(piece[end - 1])) end -= 1
        return Triple(piece.substring(0, start), piece.substring(start, end), piece.substring(end))
    }

    /**
     * [text] with [transform] applied to each line on its own, empty lines kept.
     *
     * A line that a break follows and that ends in a comma, colon or semicolon
     * keeps it: "Dear Sam,", "Items:". Repair and the styles read a line as a
     * sentence and would drop it and end the line with a full stop, so the mark
     * is set aside while [transform] runs, and any full stop [transform] added
     * in its place goes.
     */
    fun eachLine(text: String, transform: (String) -> String): String {
        if ('\n' !in text) return transform(text)
        val source = text.split("\n")
        return source.mapIndexed { position, line ->
            val trimmed = line.trim(' ', '\t')
            val mark = trimmed.lastOrNull()
            when {
                trimmed.isEmpty() -> ""
                position < source.size - 1 && mark != null && mark in ",:;" &&
                    trimmed.dropLast(1).any { it.isLetterOrDigit() } ->
                    keeping(mark, trimmed.dropLast(1), transform)
                else -> transform(trimmed)
            }
        }.joinToString("\n")
    }

    /** [transform] of [body], then [mark], without a sentence stop [transform] added that [body] did not have. */
    private fun keeping(mark: Char, body: String, transform: (String) -> String): String {
        var finished = transform(body)
        val had = body.takeLastWhile { it in ".!?…" }.length
        while (finished.takeLastWhile { it in ".!?…" }.length > had) finished = finished.dropLast(1)
        return finished + mark
    }

    /** A whitespace-delimited piece of the text: the whitespace before it, and the punctuation around the word inside. */
    private class Chunk(var space: String, val leading: String, var core: String, var trailing: String) {
        /** The mark the speaker named after this word, if any. */
        var dictated: String? = null
        val key: String get() = core.lowercase()
        val isWord: Boolean get() = core.any { it.isLetterOrDigit() }
    }

    private fun split(text: String): MutableList<Chunk> {
        val chunks = ArrayList<Chunk>()
        val space = StringBuilder()
        val word = StringBuilder()
        fun flush() {
            if (word.isEmpty()) return
            val characters = word.toString()
            var start = 0
            while (start < characters.length && !isWordCharacter(characters[start])) start += 1
            var end = characters.length
            while (end > start && !isWordCharacter(characters[end - 1])) end -= 1
            chunks += Chunk(
                space.toString(),
                characters.substring(0, start),
                characters.substring(start, end),
                characters.substring(end),
            )
            space.setLength(0)
            word.setLength(0)
        }
        for (character in text) {
            if (character.isWhitespace()) {
                flush()
                space.append(character)
            } else {
                word.append(character)
            }
        }
        flush()
        return chunks
    }

    private fun isWordCharacter(character: Char): Boolean =
        character.isLetterOrDigit() || character == '\'' || character == '’'

    /** The command whose words start at [index]. */
    private fun match(chunks: List<Chunk>, index: Int): Command? {
        for (command in COMMANDS) {
            val words = command.words
            if (index + words.size > chunks.size) continue
            var matches = true
            for (offset in words.indices) {
                val chunk = chunks[index + offset]
                // A phrase is one phrase only when nothing but a space parts its words.
                if (chunk.key != words[offset] ||
                    (offset > 0 && (chunk.leading.isNotEmpty() || '\n' in chunk.space)) ||
                    (offset < words.size - 1 && chunk.trailing.isNotEmpty())
                ) {
                    matches = false
                    break
                }
            }
            if (matches && chunks[index].leading.isEmpty()) return command
        }
        return null
    }

    /**
     * Hesitations a speaker may say before naming a mark. Repair drops them,
     * and the commas around them, so the mark goes on the word before: "hello
     * um comma there" is "hello, um there", then "hello, there".
     */
    val HESITATIONS: Set<String> = setOf("um", "umm", "uh", "uhh", "uhm", "er", "erm", "hm", "hmm")

    /** The word a mark named at [index] attaches to: the one before it, past any hesitation sounds. */
    private fun markTarget(chunks: List<Chunk>, index: Int): Int {
        var target = index - 1
        while (target > 0 && chunks[target].key in HESITATIONS && chunks[target].leading.isEmpty() &&
            '\n' !in chunks[target].space && chunks[target].trailing.all { it in REPLACEABLE_MARKS }
        ) {
            target -= 1
        }
        return target
    }

    private fun isMark(chunks: List<Chunk>, index: Int, length: Int): Boolean {
        if (index == 0 || '\n' in chunks[index].space) return false
        val target = markTarget(chunks, index)
        val previous = chunks[target]
        if (!previous.isWord || previous.key in DETERMINERS) return false
        // Punctuation that is not a sentence mark — a bracket, a quote — says
        // the word is part of something the speaker quoted.
        if (previous.trailing.any { it !in REPLACEABLE_MARKS }) return false
        // A capital in mid-sentence is a name's, and a name before a mark's
        // name is usually one it belongs to: "the Jurassic period", "the
        // Oxford comma". "Hi Sarah comma" still types its comma, since only
        // "period" or a determiner before the name makes that call.
        val name = chunks[index].key
        val capitalized = previous.core.firstOrNull()?.isUpperCase() == true && previous.core != "I" &&
            !opensSentence(chunks, target)
        val determined = target >= 1 && chunks[target - 1].trailing.isEmpty() &&
            chunks[target - 1].key in DETERMINERS
        if (name == "period") {
            if (previous.key in PERIOD_MODIFIERS || capitalized) return false
        } else if (previous.key in MARK_MODIFIERS || (capitalized && determined)) {
            return false
        }
        // A mark trailing the name is the engine's pause; anything else is not.
        val last = chunks[index + length - 1]
        if (last.trailing.any { it !in REPLACEABLE_MARKS }) return false
        if (index + length < chunks.size) {
            val next = chunks[index + length]
            if (last.trailing.isEmpty() && '\n' !in next.space &&
                (next.key in MARK_NOUNS || (name == "period" && next.key == "of"))
            ) {
                return false
            }
        }
        return true
    }

    private fun isLayout(chunks: List<Chunk>, index: Int, length: Int): Boolean {
        if (index > 0) {
            val previous = chunks[index - 1]
            if (previous.trailing.isEmpty() &&
                (previous.key in DETERMINERS || previous.key in LAYOUT_PREPOSITIONS)
            ) {
                return false
            }
        }
        val last = chunks[index + length - 1]
        if (last.trailing.any { it != ',' && it != '.' }) return false
        if (index + length < chunks.size) {
            val next = chunks[index + length]
            if (last.trailing.isEmpty() && next.key in CONTINUATIONS) return false
        }
        return true
    }

    /**
     * Whether a quote or bracket opened before the word at [index] is still
     * open. Straight double quotes toggle; curly ones and brackets nest. Single
     * quotes are left out: an apostrophe cannot be told from one.
     */
    private fun isQuoted(chunks: List<Chunk>, index: Int): Boolean {
        var straight = false
        var depth = 0
        for (chunk in chunks.subList(0, index)) {
            for (character in chunk.leading + chunk.trailing) {
                when (character) {
                    '"' -> straight = !straight
                    '“', '(', '[', '{' -> depth += 1
                    '”', ')', ']', '}' -> depth = maxOf(0, depth - 1)
                }
            }
        }
        return straight || depth > 0
    }

    /** Whether the word at [index] is the first of its sentence. */
    private fun opensSentence(chunks: List<Chunk>, index: Int): Boolean {
        if (index == 0) return true
        if ('\n' in chunks[index].space) return true
        val last = chunks[index - 1].trailing.lastOrNull() ?: return false
        return last in ".!?"
    }

    private fun capitalizeFirstLetter(chunk: Chunk) {
        val first = chunk.core.firstOrNull() ?: return
        if (!first.isLowerCase()) return
        chunk.core = first.uppercase() + chunk.core.substring(1)
    }
}
