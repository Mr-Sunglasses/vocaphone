package com.vocahq.vocaphone.core

/**
 * Serbian in Latin letters, for people who write it that way.
 *
 * Serbian is written in both alphabets and a model writes the one it learned:
 * TinyASR only Cyrillic. The thirty Cyrillic letters each have one Latin
 * spelling, so converting the finished transcript cannot add a mistake.
 *
 * A choice of writing system, like [ChineseScript], so it applies to every
 * writing style, [WritingStyle.RAW] included. The iOS port is
 * `SerbianLatin.swift`; both read `assets/dictation/serbian_latin.json`.
 */
object SerbianLatin {
    /**
     * [text] with its Serbian in Latin letters. [language] is the one the model
     * or the user named, which is wrong for part of a recording that switches
     * languages. So "sr" settles it only while every letter is a Serbian one;
     * otherwise a sentence is Serbian when it has a letter only Serbian uses,
     * and none it does not. Macedonian shares those letters.
     *
     * Web addresses say nothing about the language and are never rewritten;
     * neither is anything in [kept]. [finish] gets each converted part.
     */
    fun apply(
        text: String,
        language: String,
        kept: List<IntRange> = emptyList(),
        finish: (String) -> String = { it },
    ): String {
        val code = language.lowercase().substringBefore('-')
        if (code == "mk") return text
        val addresses = WEB_ADDRESS.findAll(text).map { it.range }.toList()
        fun letters(part: IntRange) = part.filter { index -> addresses.none { index in it } }.map(text::get)
        val whole = letters(text.indices).none(::isForeign)
        val parts = if (whole) listOf(text.indices) else sentences(text, addresses)
        return parts.joinToString("") { part ->
            val letters = letters(part)
            val serbian = letters.any(::isOnlySerbian) || (whole && code == "sr" && letters.any(::isSerbian))
            if (serbian && letters.none(::isForeign)) {
                finish(convert(text, part, addresses + kept))
            } else {
                text.substring(part)
            }
        }
    }

    /**
     * "sr" when every letter of [text] is Serbian and one is only Serbian, else
     * [language]. Asked of the model's own text, before a replacement can take
     * the letter that says so.
     */
    fun detect(text: String, language: String): String {
        val letters = WEB_ADDRESS.replace(text, "")
        val serbian = !language.startsWith("mk", ignoreCase = true) &&
            letters.any(::isOnlySerbian) && letters.none(::isForeign)
        return if (serbian) "sr" else language
    }

    /** Each sentence with the marks and quotes that close it; together they are all of [text]. */
    private fun sentences(text: String, addresses: List<IntRange>): List<IntRange> {
        val parts = mutableListOf<IntRange>()
        var start = 0
        var index = 0
        while (index < text.length) {
            var end = index + 1
            val closes = when {
                addresses.any { index in it } -> false
                text[index] == '\n' -> true
                text[index] in SENTENCE_ENDS -> {
                    while (end < text.length && (text[end] in SENTENCE_ENDS || text[end] in CLOSERS)) end++
                    end == text.length || text[end].isWhitespace()
                }
                else -> false
            }
            if (closes) {
                parts += start until end
                start = end
            }
            index = end
        }
        if (start < text.length) parts += start until text.length
        return parts
    }

    private fun convert(text: String, part: IntRange, kept: List<IntRange>): String = buildString {
        for (index in part) {
            val letter = text[index]
            val latin = LETTERS[letter.lowercaseChar()]
            when {
                latin == null || kept.any { index in it } -> append(letter)
                !letter.isUpperCase() -> append(latin)
                // Љ is "Lj" in Љубав and "LJ" in ЉУБАВ.
                inCapitals(text, index) -> append(latin.uppercase())
                else -> append(latin[0].uppercaseChar()).append(latin, 1, latin.length)
            }
        }
    }

    private fun inCapitals(text: String, index: Int): Boolean {
        val next = text.getOrNull(index + 1)
        if (next != null && next.isLetter()) return next.isUpperCase()
        return text.getOrNull(index - 1)?.isUpperCase() == true
    }

    private fun isSerbian(letter: Char): Boolean = letter.lowercaseChar() in LETTERS

    private fun isOnlySerbian(letter: Char): Boolean = letter.lowercaseChar() in "јљњђћџ"

    private fun isForeign(letter: Char): Boolean = letter in '\u0400'..'\u04FF' && !isSerbian(letter)

    private const val SENTENCE_ENDS = ".!?…"
    private const val CLOSERS = "\"'”“’»)]"

    /** Without the mark after it, which may end the sentence. */
    private val WEB_ADDRESS = Regex("(?i:https?)://\\S*[^\\s.,;:!?…\"'”“’»)\\]]")

    private val LETTERS = mapOf(
        'а' to "a", 'б' to "b", 'в' to "v", 'г' to "g", 'д' to "d", 'ђ' to "đ",
        'е' to "e", 'ж' to "ž", 'з' to "z", 'и' to "i", 'ј' to "j", 'к' to "k",
        'л' to "l", 'љ' to "lj", 'м' to "m", 'н' to "n", 'њ' to "nj", 'о' to "o",
        'п' to "p", 'р' to "r", 'с' to "s", 'т' to "t", 'ћ' to "ć", 'у' to "u",
        'ф' to "f", 'х' to "h", 'ц' to "c", 'ч' to "č", 'џ' to "dž", 'ш' to "š",
    )
}
