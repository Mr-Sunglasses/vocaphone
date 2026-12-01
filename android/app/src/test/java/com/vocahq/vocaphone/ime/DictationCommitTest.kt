package com.vocahq.vocaphone.ime

import android.view.inputmethod.InputConnection
import com.vocahq.vocaphone.core.InsertionFit
import java.lang.reflect.Proxy
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class DictationCommitTest {
    /**
     * An editor holding [before] and [after] around the cursor, answering a
     * read with as much of them as was asked for. [readDelayMillis] makes the
     * wide read late.
     */
    private class Editor(
        val before: String?,
        val after: String?,
        val accepts: Boolean = true,
        val readDelayMillis: Long = 0,
    ) {
        var inserted: String? = null
        val reads = mutableListOf<String>()
        val readLengths = mutableListOf<Int>()
        val calls = mutableListOf<String>()
        var selection: Pair<Int, Int>? = null
        val connection = Proxy.newProxyInstance(
            InputConnection::class.java.classLoader,
            arrayOf(InputConnection::class.java),
        ) { _, method, args ->
            synchronized(this) { calls += method.name }
            when (method.name) {
                "getTextBeforeCursor", "getTextAfterCursor" -> {
                    val length = args!![0] as Int
                    assertEquals(0, args[1])
                    if (length > 1 && readDelayMillis > 0) Thread.sleep(readDelayMillis)
                    synchronized(this) {
                        reads += method.name
                        readLengths += length
                    }
                    if (method.name == "getTextBeforeCursor") before?.takeLast(length) else after?.take(length)
                }
                "commitText" -> {
                    inserted = args!![0].toString()
                    assertEquals(1, args[1])
                    accepts
                }
                "setSelection" -> {
                    selection = args!![0] as Int to args[1] as Int
                    true
                }
                "beginBatchEdit", "endBatchEdit", "finishComposingText" -> true
                else -> error("Unexpected editor call: ${method.name}")
            }
        } as InputConnection
    }

    @Test
    fun `correction after a sentence receives a leading space`() {
        val editor = Editor(".", "")
        assertTrue(commitDictation(editor.connection, "Corrected sentence.", composingActive = false))
        assertEquals(" Corrected sentence.", editor.inserted)
        assertEquals(listOf("getTextBeforeCursor", "getTextAfterCursor"), editor.reads)
    }

    @Test
    fun `selected replacement separates both neighboring words`() {
        val editor = Editor("o", "w")
        assertTrue(commitDictation(editor.connection, "there", composingActive = false))
        assertEquals(" there ", editor.inserted)
    }

    @Test
    fun `existing whitespace and following punctuation need no extra spaces`() {
        val editor = Editor(" ", ",")
        assertTrue(commitDictation(editor.connection, "corrected", composingActive = false))
        assertEquals("corrected", editor.inserted)
    }

    @Test
    fun `editor without context still accepts dictation`() {
        val editor = Editor(null, null)
        assertTrue(commitDictation(editor.connection, "hello", composingActive = false))
        assertEquals("hello", editor.inserted)
    }

    @Test
    fun `refused commit and empty transcript do not report insertion`() {
        assertFalse(commitDictation(Editor("", "", accepts = false).connection, "hello", composingActive = false))
        val editor = Editor("a", "b")
        assertFalse(commitDictation(editor.connection, " ", composingActive = true))
        assertEquals(null, editor.inserted)
        assertTrue(editor.calls.isEmpty())
    }

    @Test
    fun `half-typed word is finished before the transcript so it is not replaced`() {
        // "hel" is still the composing region when the mic is tapped. commitText
        // alone would replace it; finishing first keeps it and the transcript
        // lands after it, separated by a space.
        val editor = Editor("l", "")
        assertTrue(commitDictation(editor.connection, "Hello world", composingActive = true))
        assertEquals(" Hello world", editor.inserted)
        assertEquals(
            listOf(
                "beginBatchEdit",
                "finishComposingText",
                "getTextBeforeCursor",
                "getTextAfterCursor",
                "commitText",
                "endBatchEdit",
            ),
            editor.calls,
        )
    }

    @Test
    fun `no composing region costs no finishComposingText round trip`() {
        val editor = Editor("", "")
        assertTrue(commitDictation(editor.connection, "hello", composingActive = false))
        assertFalse("finishComposingText" in editor.calls)
        assertEquals("beginBatchEdit", editor.calls.first())
        assertEquals("endBatchEdit", editor.calls.last())
    }

    @Test
    fun `batch edit is closed even when the editor refuses the commit`() {
        val editor = Editor("", "", accepts = false)
        assertFalse(commitDictation(editor.connection, "hello", composingActive = true))
        assertEquals("endBatchEdit", editor.calls.last())
    }

    @Test
    fun `highlighted text survives finishing the composing region`() {
        // "hel" is still composing when the user highlights "world" (5..10)
        // and dictates. Editors that collapse the highlight on
        // finishComposingText would otherwise get the transcript at the caret.
        val editor = Editor(" ", "")
        assertTrue(
            commitDictation(
                editor.connection,
                "there",
                composingActive = true,
                selectionStart = 5,
                selectionEnd = 10,
            ),
        )
        assertEquals(5 to 10, editor.selection)
        assertEquals(
            listOf(
                "beginBatchEdit",
                "finishComposingText",
                "setSelection",
                "getTextBeforeCursor",
                "getTextAfterCursor",
                "commitText",
                "endBatchEdit",
            ),
            editor.calls,
        )
    }

    @Test
    fun `selection is left alone when nothing was composing`() {
        val editor = Editor(" ", "")
        assertTrue(
            commitDictation(
                editor.connection,
                "there",
                composingActive = false,
                selectionStart = 5,
                selectionEnd = 10,
            ),
        )
        assertFalse("setSelection" in editor.calls)
    }

    @Test
    fun `collapsed cursor is not re-selected after finishing composition`() {
        val editor = Editor("l", "")
        assertTrue(
            commitDictation(
                editor.connection,
                "Hello",
                composingActive = true,
                selectionStart = 3,
                selectionEnd = 3,
            ),
        )
        assertFalse("setSelection" in editor.calls)
    }

    @Test
    fun `a selection that is not the dictation's is left alone`() {
        val editor = Editor(" ", "")
        assertTrue(commitDictationText(editor.connection, "hello", composingActive = false, collapseTo = 12) != null)
        assertEquals(12 to 12, editor.selection)
        assertEquals("hello", editor.inserted)
    }

    @Test
    fun `a saved Insert replaces only the selection there at the tap`() {
        val asIs = DictationSelection.Target.AsIs
        // Nothing selected at either moment: at the cursor.
        assertEquals(asIs, DictationSelection.savedTarget(4, 4, 4, 4))
        // The tap's own selection, either direction: replaced.
        assertEquals(asIs, DictationSelection.savedTarget(2, 7, 2, 7))
        assertEquals(asIs, DictationSelection.savedTarget(7, 2, 2, 7))
        // A word selected while the context read was out: left alone, the
        // transcript goes in at its end.
        assertEquals(DictationSelection.Target.CollapseTo(15), DictationSelection.savedTarget(4, 4, 10, 15))
        assertEquals(DictationSelection.Target.CollapseTo(15), DictationSelection.savedTarget(2, 7, 10, 15))
        // A selection dropped meanwhile: at the cursor, nothing to replace.
        assertEquals(asIs, DictationSelection.savedTarget(2, 7, 9, 9))
    }

    @Test
    fun `a saved Insert after a new selection commits at its end without replacing it`() {
        val editor = Editor("word", " more")
        val target = DictationSelection.savedTarget(4, 4, 10, 15) as DictationSelection.Target.CollapseTo
        val committed = commitDictationText(
            editor.connection,
            "That works.",
            composingActive = true,
            collapseTo = target.position,
        )
        assertEquals(" That works.", committed)
        // The selection is collapsed to its end before the commit; never put
        // back as a range for the transcript to replace.
        assertEquals(15 to 15, editor.selection)
    }

    @Test
    fun `the transcript replaces the selection only while it is the same one`() {
        val started = DictationSelection.remember(4, 9, "quick")
        assertEquals(DictationSelection.Range(4, 9, "quick"), started)
        // Same range and text: replace it.
        assertEquals(
            DictationSelection.Target.AsIs,
            DictationSelection.target(started, DictationSelection.remember(9, 4, "quick")),
        )
        // Same range, different text: the user changed it; insert at its end.
        assertEquals(
            DictationSelection.Target.CollapseTo(9),
            DictationSelection.target(started, DictationSelection.remember(4, 9, "brown")),
        )
        // A new selection made during a plain dictation is not overwritten either.
        assertEquals(
            DictationSelection.Target.CollapseTo(20),
            DictationSelection.target(null, DictationSelection.remember(15, 20, "words")),
        )
        // No selection now: the cursor, as always.
        assertEquals(DictationSelection.Target.AsIs, DictationSelection.target(started, null))
        assertEquals(null, DictationSelection.remember(3, 3, ""))
        assertEquals(null, DictationSelection.remember(-1, 4, "text"))
    }

    @Test
    fun `a selection whose text cannot be read is never replaced`() {
        val started = DictationSelection.remember(4, 9, "quick")
        assertEquals(DictationSelection.Target.CollapseTo(9), DictationSelection.target(started, 4, 9, null))
        assertEquals(DictationSelection.Target.CollapseTo(20), DictationSelection.target(null, 20, 15, null))
        assertEquals(DictationSelection.Target.AsIs, DictationSelection.target(started, 4, 9, "quick"))
        assertEquals(DictationSelection.Target.AsIs, DictationSelection.target(started, 7, 7, null))
    }

    @Test
    fun `dictation undo needs the exact text right before the cursor where it was put`() {
        assertTrue(DictationUndo.matches("Hello there. ", 5, "Hello there. ", 18))
        assertTrue(DictationUndo.matches("Hello there. ", -1, "Hello there. ", 40))
        assertTrue(DictationUndo.matches("Hello there. ", 5, "Hello there. ", -1))
        assertFalse(DictationUndo.matches("Hello there. ", 5, "Hello there! ", 18))
        assertFalse(DictationUndo.matches("Hello there. ", 5, "Hello there. ", 20))
        assertFalse(DictationUndo.matches("Hello there. ", 5, null, 18))
        assertFalse(DictationUndo.matches("", 5, "", 5))
    }

    @Test
    fun `undo puts back a selection only when it was read whole`() {
        assertEquals("", DictationUndo.replacedSelection(replacesSelection = false, selectedText = null, selectionLength = 0))
        assertEquals("world", DictationUndo.replacedSelection(replacesSelection = true, selectedText = "world", selectionLength = 5))
        assertEquals(null, DictationUndo.replacedSelection(replacesSelection = true, selectedText = "wor", selectionLength = 5))
        assertEquals(null, DictationUndo.replacedSelection(replacesSelection = true, selectedText = null, selectionLength = 5))
    }

    // region Fitting to the sentence

    private val english = InsertionFit.Style(capitalizes = true, english = true)

    private fun read(editor: Editor, timeoutMillis: Long = InsertionContextRead.TIMEOUT_MS) =
        runBlocking { InsertionContextRead.read(editor.connection, timeoutMillis) }

    @Test
    fun `the context read is 200 before and 8 after, and nothing else`() {
        val editor = Editor("x".repeat(500) + "I think", " the plan works today")
        val context = read(editor)!!
        assertEquals(InsertionFit.BEFORE_LENGTH, context.before.length)
        assertEquals(" the pla", context.after)
        assertEquals(listOf(InsertionFit.BEFORE_LENGTH, InsertionFit.AFTER_LENGTH), editor.readLengths)
        assertEquals(listOf("getTextBeforeCursor", "getTextAfterCursor"), editor.calls)
    }

    @Test
    fun `a read context is fitted and committed in one batch, with no further reads`() {
        val editor = Editor("I think", " the plan works")
        val context = read(editor)
        editor.readLengths.clear()
        editor.calls.clear()
        val committed = commitDictationText(
            editor.connection,
            "We should ship.",
            composingActive = false,
            fit = english,
            field = InsertionFit.Field.MULTI_LINE,
            context = context,
        )
        assertEquals(" we should ship", committed)
        assertTrue(editor.readLengths.isEmpty())
        assertEquals(listOf("beginBatchEdit", "commitText", "endBatchEdit"), editor.calls)
    }

    @Test
    fun `without a context the one-character read stays and the dictation is a new sentence`() {
        // A field that may not be read, Use nearby text off, or a stale read.
        val editor = Editor("I think", "")
        val committed = commitDictationText(
            editor.connection,
            "That works.",
            composingActive = false,
            fit = english,
            field = InsertionFit.Field.MULTI_LINE,
            context = null,
        )
        assertEquals(" That works.", committed)
        assertEquals(listOf(1, 1), editor.readLengths)
    }

    @Test
    fun `a one-line field gets its rule even without a context`() {
        val editor = Editor("", "")
        val committed = commitDictationText(
            editor.connection,
            "Coffee near me.",
            composingActive = false,
            fit = english,
            field = InsertionFit.Field.SINGLE_LINE,
        )
        assertEquals("Coffee near me", committed)
    }

    @Test
    fun `an editor that will not say gives no context`() {
        assertEquals(null, read(Editor(null, null)))
    }

    @Test
    fun `a late read gives up at its limit without waiting for the editor`() {
        val editor = Editor("I think", "", readDelayMillis = 2_000)
        val started = System.nanoTime()
        val context = read(editor, timeoutMillis = 100)
        val waitedMillis = (System.nanoTime() - started) / 1_000_000
        assertEquals(null, context)
        assertTrue("waited $waitedMillis ms", waitedMillis < 1_000)
    }

    @Test
    fun `the read suspends the calling thread rather than blocking it`() {
        val editor = Editor("I think", "", readDelayMillis = 200)
        val ticks = java.util.concurrent.atomic.AtomicInteger()
        runBlocking {
            // One thread: the ticker only runs if the read gives the thread up.
            val ticker = launch {
                while (true) {
                    ticks.incrementAndGet()
                    delay(10)
                }
            }
            InsertionContextRead.read(editor.connection)
            ticker.cancel()
        }
        assertTrue("ticks ${ticks.get()}", ticks.get() > 5)
    }

    @Test
    fun `a selection left alone puts the selected text before the dictation`() {
        val read = InsertionContextRead.Context("I think ", " today")
        val asRead = InsertionContextRead.landing(read, collapses = false, selectedText = "that")
        assertEquals("I think ", asRead?.before)
        val after = InsertionContextRead.landing(read, collapses = true, selectedText = "that")
        assertEquals("I think that", after?.before)
        assertEquals(" today", after?.after)
        assertEquals(null, InsertionContextRead.landing(read, collapses = true, selectedText = null))
    }

    @Test
    fun `an editor that moved while the read was out is a different mark`() {
        val before = InsertionContextRead.Mark(session = 3, selectionStart = 7, selectionEnd = 7, composing = false)
        assertEquals(before, before.copy())
        assertTrue(before != before.copy(selectionStart = 8, selectionEnd = 8))
        assertTrue(before != before.copy(session = 4))
        assertTrue(before != before.copy(composing = true))
    }

    @Test
    fun `without a fit nothing but the spacing changes`() {
        val editor = Editor("I think", "the plan")
        val committed = commitDictationText(editor.connection, "That works.", composingActive = false)
        assertEquals(" That works. ", committed)
        assertEquals(listOf(1, 1), editor.readLengths)
    }

    @Test
    fun `undo matches exactly the fitted text it committed`() {
        val editor = Editor("I think ", "")
        val committed = commitDictationText(
            editor.connection,
            "That works.",
            composingActive = false,
            fit = english,
            context = read(editor),
        )!!
        assertEquals("that works.", committed)
        assertTrue(DictationUndo.matches(committed, 8, "that works.", 8 + committed.length))
    }

    // endregion

    /**
     * A dictation of only a break, in a one-line field, leaves nothing to
     * write: nothing is committed, so a selection is not replaced by nothing.
     */
    @Test
    fun `a break-only dictation in a one-line field commits nothing`() {
        val editor = Editor("Dear Sam,", "")
        val committed = commitDictationText(
            editor.connection,
            "\n\n",
            composingActive = false,
            selectionStart = 0,
            selectionEnd = 4,
            field = InsertionFit.Field.SINGLE_LINE,
            keepsEdgeBreaks = true,
        )
        assertEquals(null, committed)
        assertEquals(null, editor.inserted)
        assertFalse("commitText" in editor.calls)
        // In a field that takes lines, the break goes in.
        val multiLine = Editor("Dear Sam,", "")
        assertEquals(
            "\n\n",
            commitDictationText(multiLine.connection, "\n\n", composingActive = false, keepsEdgeBreaks = true),
        )
        assertEquals("\n\n", multiLine.inserted)
    }
}
