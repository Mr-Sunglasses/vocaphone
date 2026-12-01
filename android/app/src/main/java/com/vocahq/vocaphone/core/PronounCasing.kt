package com.vocahq.vocaphone.core

/**
 * Writes the English pronoun "I" with its capital: "i think i'll go" →
 * "I think I'll go".
 *
 * The styler already does this for text styled on the device. This is for text
 * a gateway styled, which the styler never sees ([DictatedTranscript] step 5).
 * English only: the caller decides that, because "i" is an article in Italian
 * and a preposition in Danish.
 *
 * Ported from VocaMac's `PronounCasing`, and the same as `PronounCasing` in
 * ios/VocaPhoneShared/PronounCasing.swift. Both are checked by
 * `assets/dictation/capitals.json`.
 */
object PronounCasing {
    /**
     * "i", "i'm", "i'll", "i've", "i'd" as whole words. Not "i.e.", "i)" (a
     * list marker), "i-th", a path ("src/i") or an identifier ("i_count").
     */
    private val PRONOUN = Regex("""(?<![\p{L}\p{N}.'’\-/_])i(?=(?:['’](?:m|ll|ve|d))?(?![\p{L}\p{N}'’\-/_)])(?!\.\p{L}))""")

    /**
     * [text] with each standalone lowercase "i" capitalized. Addresses,
     * decimals and initialisms are masked first ([ProtectedSpans]), so
     * "i@example.com" keeps its "i".
     */
    fun capitalizingPronoun(text: String): String {
        if ('i' !in text) return text
        val spans = ProtectedSpans.mask(text)
        if (!PRONOUN.containsMatchIn(spans.text)) return text
        return spans.restore(PRONOUN.replace(spans.text, "I"))
    }
}
