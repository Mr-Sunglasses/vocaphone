package com.vocahq.vocaphone.core

/**
 * Chinese, Japanese and Korean letters, for telling where a word ends beside
 * them. They follow a word in another script with no space ("我用open code寫的"),
 * so a change between the two is a word boundary; between two of them nothing
 * says where a word ends, and none is assumed (#470). The marks written on them
 * count too: a voicing mark as its own character, a variation selector. Mirrors `CJKText` in
 * `SnippetExpander.swift`, range for range.
 */
internal object CjkText {
    private val RANGES = listOf(
        0x1100..0x11FF, 0x2E80..0x2FDF, 0x3005..0x3007, 0x3021..0x302F,
        0x3031..0x3035, 0x3038..0x303C, 0x3041..0x309A, 0x309D..0x309F,
        0x30A1..0x30FA, 0x30FC..0x30FF, 0x3105..0x318F, 0x31A0..0x31BF,
        0x31F0..0x31FF, 0x3400..0x4DBF, 0x4E00..0x9FFF, 0xA960..0xA97F,
        0xAC00..0xD7FF, 0xF900..0xFAFF, 0xFF66..0xFFDC, 0x16FE3..0x16FE3,
        0x16FF0..0x16FF1, 0x1AFF0..0x1B16F, 0x20000..0x3FFFD, 0xE0100..0xE01EF,
    )

    /** The same letters as a regex class, spelled out so the JVM and Android's ICU agree. */
    val PATTERN: String = RANGES.joinToString("", "[", "]") { range ->
        "\\x{%X}-\\x{%X}".format(java.util.Locale.ROOT, range.first, range.last)
    }

    fun isCjk(codePoint: Int): Boolean = codePoint >= RANGES.first().first && RANGES.any { codePoint in it }
}
