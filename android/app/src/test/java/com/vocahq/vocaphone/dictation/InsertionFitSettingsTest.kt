package com.vocahq.vocaphone.dictation

import com.vocahq.vocaphone.core.Snippet
import com.vocahq.vocaphone.core.TranscriptionLanguage
import com.vocahq.vocaphone.core.WritingStyle
import com.vocahq.vocaphone.settings.VocaPhoneSettings
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** The fit a finished dictation carries to the field: its own style and output language. */
class InsertionFitSettingsTest {
    private val german = VocaPhoneSettings(
        style = WritingStyle.CASUAL,
        language = TranscriptionLanguage.GERMAN,
        localTranscriptionEnabled = true,
        localModelId = "canary-180m-flash",
    )

    @Test
    fun `a German dictation is not English`() {
        assertEquals(false, german.insertionFit("That works fine for me.")?.english)
    }

    @Test
    fun `a dictation translated into English is fitted as English`() {
        val translated = german.copy(translateTo = TranscriptionLanguage.ENGLISH)
        assertEquals("en", translated.translationTarget)
        assertEquals(true, translated.insertionFit("That works fine for me.")?.english)
    }

    @Test
    fun `Raw is never fitted`() {
        assertNull(german.copy(style = WritingStyle.RAW).insertionFit("That works."))
    }

    @Test
    fun `the user's own text is protected`() {
        val settings = german.copy(snippets = listOf(Snippet(id = "s1", trigger = "sig", expansion = "Best, Sam")))
        assertEquals(listOf("Best, Sam"), settings.insertionFit("That works.")?.protected)
    }
}
