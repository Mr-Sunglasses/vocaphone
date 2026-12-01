package com.vocahq.vocaphone.core

import android.text.InputType
import java.io.File
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * `assets/dictation/insertion_fit.json`, which `InsertionFitFixtureTests.swift`
 * reads too, so both apps fit a dictation to its sentence the same way.
 */
class InsertionFitFixtureTest {
    private val document = JSONObject(File(root, "insertion_fit.json").readText())

    @Test
    fun `everyday words match the fixture`() {
        val array = document.getJSONArray("everydayWords")
        val words = List(array.length()) { array.getString(it) }.toSet()
        assertTrue(words.isNotEmpty())
        assertEquals(words, InsertionFit.EVERYDAY_WORDS)
    }

    @Test
    fun fit() {
        val array = document.getJSONArray("fit")
        assertTrue(array.length() > 0)
        val mismatches = mutableListOf<String>()
        for (index in 0 until array.length()) {
            val case = array.getJSONObject(index)
            val protected = case.optJSONArray("protected")
                ?.let { list -> List(list.length()) { list.getString(it) } }
                .orEmpty()
            val style = InsertionFit.Style(
                capitalizes = case.optBoolean("capitalizes", true),
                english = case.optBoolean("english", true),
                protected = protected,
            )
            var before = case.optStringOrNull("before")
            // The accessibility path reads the field's text, which may be its
            // placeholder; the keyboard's InputConnection never returns one.
            case.optStringOrNull("hint")?.let { hint ->
                before = TextInsertion.fieldContents(before, showingHintText = false, hintText = hint)
            }
            val field = InsertionFit.Field.entries.first { it.wireValue == case.optString("field", "multiLine") }
            val fitted = InsertionFit.fit(case.getString("text"), before, case.optStringOrNull("after"), field, style)
            val expected = case.getString("expected")
            if (fitted != expected) {
                mismatches += "${case.getString("name")}\n  expected: $expected\n  actual:   $fitted"
            }
        }
        assertTrue(mismatches.joinToString("\n"), mismatches.isEmpty())
    }

    // region Through the insertion paths

    private val english = InsertionFit.Style(capitalizes = true, english = true)

    @Test
    fun `insertion fits and spaces together`() {
        assertEquals(" that works.", TextInsertion.preparedTranscript("That works.", "I think", "", fit = english))
        assertEquals(
            "we should ship ",
            TextInsertion.preparedTranscript("We should ship.", "I think ", "the plan", fit = english),
        )
        assertEquals(" That works.", TextInsertion.preparedTranscript("That works.", "Done.", "", fit = english))
    }

    @Test
    fun `without a fit only the spacing changes`() {
        assertEquals(" That works. ", TextInsertion.preparedTranscript("That works.", "I think", "the plan"))
    }

    @Test
    fun `a spliced field is fitted from the same bounded window`() {
        val existing = "x".repeat(500) + " I think "
        val plan = TextInsertion.plan(existing, existing.length, existing.length, "That works.", fit = english)!!
        assertEquals("that works.", plan.inserted)
        assertEquals(existing + "that works.", plan.updatedText)
        // Undo takes back exactly what was fitted.
        assertEquals(existing, TextInsertion.undo(plan.updatedText, plan.insertionStart, plan.inserted))
    }

    @Test
    fun `a placeholder-only field is a new sentence`() {
        val existing = TextInsertion.fieldContents("Message", showingHintText = false, hintText = "Message")
        val plan = TextInsertion.plan(existing, 0, 0, "That works.", fit = english)!!
        assertEquals("That works.", plan.updatedText)
    }

    @Test
    fun `raw is never fitted`() {
        assertNull(InsertionFit.Style.dictation(WritingStyle.RAW, "en", "That works", emptyList()))
        assertEquals(english, InsertionFit.Style.dictation(WritingStyle.CASUAL, "en", "That works", emptyList()))
        assertEquals(false, InsertionFit.Style.dictation(WritingStyle.VERY_CASUAL, "en", "that", emptyList())?.capitalizes)
        assertEquals(false, InsertionFit.Style.dictation(WritingStyle.CASUAL, "de", "Das geht", emptyList())?.english)
    }

    @Test
    fun `field kind from the input type`() {
        val text = InputType.TYPE_CLASS_TEXT
        assertEquals(InsertionFit.Field.SINGLE_LINE, InsertionFit.Field.of(text))
        assertEquals(
            InsertionFit.Field.SINGLE_LINE,
            InsertionFit.Field.of(text or InputType.TYPE_TEXT_VARIATION_URI),
        )
        assertEquals(
            InsertionFit.Field.MULTI_LINE,
            InsertionFit.Field.of(text or InputType.TYPE_TEXT_FLAG_MULTI_LINE),
        )
        assertEquals(
            InsertionFit.Field.MULTI_LINE,
            InsertionFit.Field.of(text or InputType.TYPE_TEXT_FLAG_IME_MULTI_LINE),
        )
        assertEquals(InsertionFit.Field.UNKNOWN, InsertionFit.Field.of(InputType.TYPE_NULL))
        assertEquals(InsertionFit.Field.UNKNOWN, InsertionFit.Field.of(InputType.TYPE_CLASS_NUMBER))
    }

    // endregion

    private fun JSONObject.optStringOrNull(key: String): String? = if (isNull(key)) null else optString(key)

    private companion object {
        val root: File = generateSequence(File("").absoluteFile) { it.parentFile }
            .map { File(it, "assets/dictation") }
            .first { File(it, "insertion_fit.json").isFile }
    }
}
