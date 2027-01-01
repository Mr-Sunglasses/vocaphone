package com.vocahq.vocaphone.local

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Whether [text] still carries [sentence], allowing for misheard words: at least
 * two in five of its longer words are there. Short ones are in every sentence.
 * Below, the worst-heard sentence keeps 44% of them and a dropped one at most
 * 33%, from the words other sentences share with it.
 */
internal fun hearsSentence(sentence: String, text: String): Boolean {
    val heard = longerWords(text).toSet()
    val spoken = longerWords(sentence)
    return spoken.count { it in heard } * 5 >= spoken.size * 2
}

private fun longerWords(text: String): List<String> =
    Regex("[a-z]{4,}").findAll(text.lowercase()).map { it.value }.toList()

class HeardSentenceTest {

    /** What Whisper Base typed for the model test's script, sentence by sentence. */
    private val dictated = listOf(
        "The quick brown fox jumps over the lazy dog near the river bank." to
            "the quick round fox jump is over the lazy dog near the riverbank.",
        "I am checking whether the opening of this dictation survives transcription." to
            "i am checking where the opening of this dictation survives transcription.",
        "The weather today is warm and the sky is clear with a few clouds." to
            "but when are today is warm and the sky is clear with a few clouds?",
        "Please remember to buy milk, eggs, bread and coffee on the way home." to
            "please remember to my milk, eggs, bread and coffee on the way home.",
        "The meeting has been moved to Thursday afternoon at three o'clock." to
            "the meeting has been moved to thursday afternoon at 3 o'clock.",
        "Our train leaves from platform nine at half past seven in the morning." to
            "our train leads from platform i that have passed ever in the morning.",
        "This is the final sentence and it should appear at the very end." to
            "this is the final sentence and it should appear at the very end.",
        "After lunch I returned two novels to the public library downtown." to
            "after lunch i returned to harvls to the public library downtown.",
        "Take an umbrella because heavy rain is expected this evening." to
            "take umbrella because every raid in x-pected this evening.",
        "My appointment with the dentist was moved to next Monday." to
            "my appointment with an artist was moved to next monday.",
        "We planted tomatoes and basil in the small garden behind the house." to
            "we planted tomatoes and basil in the small garden behind the house.",
        "Do not forget to renew your passport before the trip in March." to
            "do not forget to renew your passport before the trip in march.",
        "We watched the sunset from the hill before walking back to the car." to
            "we watched the sunset from the hill before walking back to the car.",
    )

    @Test
    fun `a misheard word is not a lost sentence`() {
        val text = dictated.joinToString(" ") { it.second }
        dictated.forEach { (spoken, _) -> assertTrue(spoken, hearsSentence(spoken, text)) }
    }

    @Test
    fun `a dropped sentence is lost`() {
        dictated.forEach { (spoken, typed) ->
            val rest = dictated.filterNot { it.second == typed }.joinToString(" ") { it.second }
            assertFalse(spoken, hearsSentence(spoken, rest))
        }
    }
}
