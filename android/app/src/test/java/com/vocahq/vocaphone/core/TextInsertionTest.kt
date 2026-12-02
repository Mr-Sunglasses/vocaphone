package com.vocahq.vocaphone.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class TextInsertionTest {
    @Test
    fun `keyboard correction separates words and sentences at both cursor boundaries`() {
        assertEquals(" corrected", TextInsertion.preparedTranscript("corrected", ".", ""))
        assertEquals(" corrected ", TextInsertion.preparedTranscript("corrected", "d", "n"))
        assertEquals("corrected", TextInsertion.preparedTranscript("corrected", " ", ","))
        assertEquals("corrected", TextInsertion.preparedTranscript("corrected", "", "\n"))
        assertEquals(", now", TextInsertion.preparedTranscript(", now", "d", ""))
    }


    @Test
    fun `a field showing its placeholder is treated as empty`() {
        // Signal reports "Signal message" and Google reports "Ask Google" from
        // getText() while the field is empty; splicing after that put the app's
        // own placeholder into the user's message.
        assertEquals("", TextInsertion.fieldContents("Signal message", showingHintText = true))
        assertEquals("", TextInsertion.fieldContents("Ask Google", showingHintText = true))
        assertEquals("", TextInsertion.fieldContents(null, showingHintText = false))
        assertEquals("Real text", TextInsertion.fieldContents("Real text", showingHintText = false))
    }

    @Test
    fun `text matching the field's own hint is placeholder even without the flag`() {
        // WhatsApp's entry field reports its "Message" hint from getText()
        // with isShowingHintText false, which prefixed every dictation.
        assertEquals(
            "",
            TextInsertion.fieldContents("Message", showingHintText = false, hintText = "Message"),
        )
        // The two are reported through different paths, so case and spacing
        // may not agree even when they are the same placeholder.
        assertEquals(
            "",
            TextInsertion.fieldContents("Message", showingHintText = false, hintText = "message "),
        )
        assertEquals(
            "",
            TextInsertion.fieldContents("Type a message…", showingHintText = false, hintText = "Type a message…"),
        )
        assertEquals(
            "Message",
            TextInsertion.fieldContents("Message", showingHintText = false, hintText = "Type here"),
        )
        assertEquals(
            "Real text",
            TextInsertion.fieldContents("Real text", showingHintText = false, hintText = "Message"),
        )
    }

    @Test
    fun `dictating into an empty field produces only the transcript`() {
        val existing = TextInsertion.fieldContents("Signal message", showingHintText = true)
        val plan = TextInsertion.plan(existing, 0, 0, "Hey, we are using vocaphone app")!!

        assertEquals("Hey, we are using vocaphone app", plan.updatedText)
        assertEquals(0, plan.insertionStart)
    }

    @Test
    fun `inserts at the cursor and leaves the caret after the transcript`() {
        val plan = TextInsertion.plan("Hello world", 5, 5, "there")!!
        assertEquals("Hello there world", plan.updatedText)
        assertEquals(" there", plan.inserted)
        assertEquals(5, plan.insertionStart)
        assertEquals(11, plan.cursor)
    }

    @Test
    fun `replaces the selected range`() {
        val plan = TextInsertion.plan("Hello world", 6, 11, "everyone")!!
        assertEquals("Hello everyone", plan.updatedText)
        assertEquals(14, plan.cursor)
    }

    @Test
    fun `handles a reversed selection`() {
        val plan = TextInsertion.plan("Hello world", 11, 6, "everyone")!!
        assertEquals("Hello everyone", plan.updatedText)
    }

    @Test
    fun `adds no space next to punctuation or existing whitespace`() {
        assertEquals("Ready. Go", TextInsertion.plan("Ready. ", 7, 7, "Go")!!.updatedText)
        assertEquals("Wait, now", TextInsertion.plan("Wait", 4, 4, ", now")!!.updatedText)
    }

    @Test
    fun `separates the transcript from following text`() {
        val plan = TextInsertion.plan("ab", 1, 1, "middle")!!
        assertEquals("a middle b", plan.updatedText)
    }

    @Test
    fun `refuses a blank transcript or an out of range selection`() {
        assertNull(TextInsertion.plan("Hello", 0, 0, "   "))
        assertNull(TextInsertion.plan("Hello", 0, 99, "text"))
        assertNull(TextInsertion.plan("Hello", -1, 2, "text"))
    }

    @Test
    fun `a caret inside the span we just wrote is treated as the end`() {
        // Tokenized fields (Messages' recipient line) republish a mid-field
        // caret after our SET_TEXT; splicing there interleaves transcripts.
        val existing = "Hello there. Hello there."
        val lastInserted = " Hello there."
        assertEquals(
            existing.length to existing.length,
            TextInsertion.trustedCaret(existing, 8, 8, lastInserted),
        )
    }

    @Test
    fun `a caret at the end is trusted even after our write`() {
        val existing = "Hello there. Hello there."
        assertEquals(
            existing.length to existing.length,
            TextInsertion.trustedCaret(existing, existing.length, existing.length, " Hello there."),
        )
    }

    @Test
    fun `a user range selection over our own text is always honored`() {
        // Only a user can produce a range selection: dictating over it
        // replaces the range, even while the field still ends with our write.
        val existing = "Hello there. Hello there."
        assertEquals(
            5 to 12,
            TextInsertion.trustedCaret(existing, 5, 12, " Hello there."),
        )
    }

    @Test
    fun `a real user caret is kept once the field stops ending with our text`() {
        // The user typed or deleted after our insert: the tail no longer
        // matches, so their mid-field caret is theirs, not bookkeeping.
        val existing = "Hello there. Hello there.X"
        assertEquals(
            5 to 5,
            TextInsertion.trustedCaret(existing, 5, 5, " Hello there."),
        )
        assertEquals(
            5 to 5,
            TextInsertion.trustedCaret(existing, 5, 5, null),
        )
    }

    @Test
    fun `undo removes the exact transcript that was written`() {
        val plan = TextInsertion.plan("Hello world", 5, 5, "there")!!
        assertEquals(
            "Hello world",
            TextInsertion.undo(plan.updatedText, plan.insertionStart, plan.inserted),
        )
    }

    @Test
    fun `undo refuses once the inserted text has been edited`() {
        val plan = TextInsertion.plan("Hello world", 5, 5, "there")!!
        val edited = plan.updatedText.replace("there", "THERE")
        assertNull(TextInsertion.undo(edited, plan.insertionStart, plan.inserted))
    }

    @Test
    fun `undo refuses when the field has shrunk past the insertion`() {
        val plan = TextInsertion.plan("Hello world", 5, 5, "there")!!
        assertNull(TextInsertion.undo("Hi", plan.insertionStart, plan.inserted))
        assertNull(TextInsertion.undo(plan.updatedText, plan.insertionStart, ""))
    }

    @Test
    fun aWriteTheEditorDroppedIsNotConfirmed() {
        // #476: WhatsApp on Samsung accepted SET_TEXT and kept its placeholder,
        // which fieldContents reads as empty.
        val plan = TextInsertion.plan("", 0, 0, "See you at six.")!!
        assertFalse(TextInsertion.landed(before = "", fieldNow = "", inserted = plan.inserted))
        assertFalse(TextInsertion.landed(before = "", fieldNow = "Hi", inserted = plan.inserted))
    }

    @Test
    fun theSameWordsAlreadyInTheFieldDoNotConfirmADroppedWrite() {
        val plan = TextInsertion.plan("Hello.", 6, 6, "Hello.")!!
        assertFalse(TextInsertion.landed(before = "Hello.", fieldNow = "Hello.", inserted = plan.inserted))
        assertTrue(TextInsertion.landed(before = "Hello.", fieldNow = plan.updatedText, inserted = plan.inserted))
    }

    @Test
    fun aWriteInTheFieldIsConfirmedEvenWithItsSpacingTrimmed() {
        val plan = TextInsertion.plan("Hello", 5, 5, "there")!!
        assertTrue(TextInsertion.landed(before = "Hello", fieldNow = plan.updatedText, inserted = plan.inserted))
        // The editor dropped the space this service added before the words.
        assertTrue(TextInsertion.landed(before = "Hello", fieldNow = "Hellothere", inserted = plan.inserted))
        assertTrue(TextInsertion.landed(before = "", fieldNow = "", inserted = "  "))
    }
}
