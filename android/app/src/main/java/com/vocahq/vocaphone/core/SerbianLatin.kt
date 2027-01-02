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
     */
    fun apply(text: String, language: String): String {
        val code = language.lowercase().substringBefore('-')
        if (code == "mk") return text
        if (text.none(::isForeign)) {
            return if (code == "sr" || text.any(::isOnlySerbian)) letters(text) else text
        }
        return sentences(text).joinToString("") { sentence ->
            if (sentence.any(::isOnlySerbian) && sentence.none(::isForeign)) letters(sentence) else sentence
        }
    }

    /** Every Serbian Cyrillic letter in [text] as its Latin one, except in a web address. */
    fun letters(text: String): String = buildString(text.length) {
        var cursor = 0
        for (address in WEB_ADDRESS.findAll(text)) {
            append(convert(text.substring(cursor, address.range.first))).append(address.value)
            cursor = address.range.last + 1
        }
        append(convert(text.substring(cursor)))
    }

    /** Each sentence with the mark that ends it, so that joined they are [text] again. */
    private fun sentences(text: String): List<String> {
        val parts = mutableListOf<String>()
        var start = 0
        text.forEachIndexed { index, letter ->
            val ends = letter == '\n' ||
                (letter in SENTENCE_ENDS && text.getOrNull(index + 1)?.isWhitespace() != false)
            if (ends) {
                parts += text.substring(start, index + 1)
                start = index + 1
            }
        }
        return parts + text.substring(start)
    }

    private fun convert(text: String): String = buildString(text.length) {
        text.forEachIndexed { index, letter ->
            val latin = LETTERS[letter.lowercaseChar()]
            when {
                latin == null -> append(letter)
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

    private fun isOnlySerbian(letter: Char): Boolean = letter.lowercaseChar() in "јљњђћџ"

    private fun isForeign(letter: Char): Boolean =
        letter in '\u0400'..'\u04FF' && letter.lowercaseChar() !in LETTERS

    private const val SENTENCE_ENDS = ".!?…"

    /** As [TraditionalChinese] reads one: its path in other letters names another page. */
    private val WEB_ADDRESS = Regex("(?i:https?)://\\S+")

    private val LETTERS = mapOf(
        'а' to "a", 'б' to "b", 'в' to "v", 'г' to "g", 'д' to "d", 'ђ' to "đ",
        'е' to "e", 'ж' to "ž", 'з' to "z", 'и' to "i", 'ј' to "j", 'к' to "k",
        'л' to "l", 'љ' to "lj", 'м' to "m", 'н' to "n", 'њ' to "nj", 'о' to "o",
        'п' to "p", 'р' to "r", 'с' to "s", 'т' to "t", 'ћ' to "ć", 'у' to "u",
        'ф' to "f", 'х' to "h", 'ц' to "c", 'ч' to "č", 'џ' to "dž", 'ш' to "š",
    )
}
