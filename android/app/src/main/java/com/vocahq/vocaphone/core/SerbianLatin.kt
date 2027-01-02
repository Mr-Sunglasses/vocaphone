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
     * [text] in Latin letters. [language] is the language it is written in:
     * another language is never converted, and with Automatic neither is a
     * sentence holding a Cyrillic letter Serbian does not have, which is
     * Russian, Ukrainian, Bulgarian or Macedonian.
     */
    fun apply(text: String, language: String): String =
        when (language.lowercase().substringBefore('-')) {
            "sr" -> convert(text)
            "", "auto" -> sentences(text).joinToString("") { sentence ->
                if (sentence.any { isCyrillic(it) && it.lowercaseChar() !in LETTERS }) sentence else convert(sentence)
            }
            else -> text
        }

    /** Each sentence with the mark that ends it, so that joined they are [text] again. */
    private fun sentences(text: String): List<String> {
        val parts = mutableListOf<String>()
        var start = 0
        text.forEachIndexed { index, letter ->
            if (letter in SENTENCE_ENDS) {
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

    private fun isCyrillic(letter: Char): Boolean = letter in '\u0400'..'\u04FF'

    private const val SENTENCE_ENDS = ".!?…\n"

    private val LETTERS = mapOf(
        'а' to "a", 'б' to "b", 'в' to "v", 'г' to "g", 'д' to "d", 'ђ' to "đ",
        'е' to "e", 'ж' to "ž", 'з' to "z", 'и' to "i", 'ј' to "j", 'к' to "k",
        'л' to "l", 'љ' to "lj", 'м' to "m", 'н' to "n", 'њ' to "nj", 'о' to "o",
        'п' to "p", 'р' to "r", 'с' to "s", 'т' to "t", 'ћ' to "ć", 'у' to "u",
        'ф' to "f", 'х' to "h", 'ц' to "c", 'ч' to "č", 'џ' to "dž", 'ш' to "š",
    )
}
