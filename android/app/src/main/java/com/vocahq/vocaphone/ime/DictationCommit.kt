package com.vocahq.vocaphone.ime

import android.view.inputmethod.InputConnection
import com.vocahq.vocaphone.core.InsertionFit
import com.vocahq.vocaphone.core.TextInsertion
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.asExecutor
import kotlinx.coroutines.withTimeoutOrNull

/**
 * One bounded context read at each boundary per finished dictation, never per key.
 *
 * [composingActive] is whether the keyboard still owns a composing region in
 * the editor. `commitText` replaces that region, so a half-typed "hel" left
 * there when the mic was tapped would be overwritten by the transcript. It is
 * finished first, inside the same batch, so the editor reports one selection
 * change for the whole edit. When it is false the IPC is skipped.
 *
 * [selectionStart] and [selectionEnd] are the editor's last reported selection
 * (from onUpdateSelection, so no extra read). Several editors collapse a
 * highlight when composing is finished, which would drop the transcript at the
 * caret instead of replacing the selected text; a range selection is put back
 * before the commit, as cycleSelectionCase does.
 */
internal fun commitDictation(
    connection: InputConnection,
    transcript: String,
    composingActive: Boolean,
    selectionStart: Int = -1,
    selectionEnd: Int = -1,
): Boolean = commitDictationText(connection, transcript, composingActive, selectionStart, selectionEnd) != null

/**
 * [commitDictation], returning the text as committed — the transcript with
 * the spacing added around it, fitted to its sentence when [fit] allows — or
 * null when the editor refused it.
 *
 * [context] is the text the transcript lands between, read beforehand by
 * [InsertionContextRead] (up to [InsertionFit.BEFORE_LENGTH] characters
 * before, [InsertionFit.AFTER_LENGTH] after) and checked to still describe
 * this editor. Without it — the field may not be read, Use nearby text is
 * off, or the read failed, ran late or went stale — the commit reads one
 * character either side for spacing, as it always did, and only [field]'s own
 * rule applies: the text is a new sentence.
 */
internal fun commitDictationText(
    connection: InputConnection,
    transcript: String,
    composingActive: Boolean,
    selectionStart: Int = -1,
    selectionEnd: Int = -1,
    collapseTo: Int = -1,
    fit: InsertionFit.Style? = null,
    field: InsertionFit.Field = InsertionFit.Field.UNKNOWN,
    context: InsertionContextRead.Context? = null,
    keepsEdgeBreaks: Boolean = false,
): String? {
    // A dictation of only "new paragraph" is blank but asks for a break.
    if (transcript.isBlank() && !(keepsEdgeBreaks && '\n' in transcript)) return null
    runCatching { connection.beginBatchEdit() }
    try {
        if (composingActive) {
            runCatching { connection.finishComposingText() }
            if (selectionStart >= 0 && selectionEnd >= 0 && selectionStart != selectionEnd) {
                runCatching { connection.setSelection(selectionStart, selectionEnd) }
            }
        }
        // A selection that is not the one the dictation was started over is
        // left alone: the transcript goes in at its end instead of over it.
        if (collapseTo >= 0) runCatching { connection.setSelection(collapseTo, collapseTo) }
        // These APIs return context outside the selection being replaced. Missing
        // context is allowed; editors that omit it should still accept dictation.
        val prepared = if (fit != null && context != null) {
            TextInsertion.preparedTranscript(transcript, context.before, context.after, field, fit, keepsEdgeBreaks)
        } else {
            val before = runCatching { connection.getTextBeforeCursor(1, 0)?.toString() }.getOrNull().orEmpty()
            val after = runCatching { connection.getTextAfterCursor(1, 0)?.toString() }.getOrNull().orEmpty()
            // No sentence to fit to: a new sentence, with only the field's own rule.
            // A break the dictation opens or closes with stays (Spoken punctuation).
            val keepsBreaks = keepsEdgeBreaks && field != InsertionFit.Field.SINGLE_LINE
            val words = if (fit != null) {
                InsertionFit.fit(transcript.trim(), null, null, field, fit)
                    .let { if (keepsBreaks) TextInsertion.withEdgeBreaks(transcript, it) else it }
            } else {
                transcript
            }
            TextInsertion.preparedTranscript(words, before, after, field, keepsEdgeBreaks = keepsBreaks)
        }
        // Nothing left to write (a dictated "new paragraph" in a one-line
        // field): committing "" would replace the selection with nothing.
        if (prepared.isEmpty()) return null
        return prepared.takeIf { runCatching { connection.commitText(prepared, 1) }.getOrDefault(false) }
    } finally {
        runCatching { connection.endBatchEdit() }
    }
}

/**
 * The text a dictation lands between, read once at insertion to fit it to its
 * sentence ([InsertionFit]): at most [InsertionFit.BEFORE_LENGTH] characters
 * before the cursor and [InsertionFit.AFTER_LENGTH] after it, never the
 * selected text. Held in memory for the one commit and dropped; never
 * logged, stored or sent.
 *
 * `getTextBeforeCursor` is a blocking Binder call into the app being typed
 * into, so the read runs on an IO thread and the keyboard's thread only
 * suspends for it, at most [TIMEOUT_MS] — the cursor read a dictation starts
 * with is bounded the same way. Late or failed is null. The read happens
 * before the commit's batch edit, so the caller takes a [Mark] before it and
 * keeps the text only if the editor still looks the same afterwards.
 */
internal object InsertionContextRead {
    class Context(val before: String, val after: String)

    /**
     * What the text was read against: the editor session, the selection the
     * editor last reported, and whether the keyboard was composing. Any change
     * while the read was out means the text no longer surrounds the cursor.
     */
    data class Mark(val session: Int, val selectionStart: Int, val selectionEnd: Int, val composing: Boolean)

    const val TIMEOUT_MS = 300L

    suspend fun read(connection: InputConnection, timeoutMillis: Long = TIMEOUT_MS): Context? {
        val result = CompletableDeferred<Context?>()
        runCatching {
            Dispatchers.IO.asExecutor().execute {
                result.complete(
                    runCatching {
                        val before = connection.getTextBeforeCursor(InsertionFit.BEFORE_LENGTH, 0)
                        val after = connection.getTextAfterCursor(InsertionFit.AFTER_LENGTH, 0)
                        if (before == null || after == null) null else Context(before.toString(), after.toString())
                    }.getOrNull(),
                )
            }
        }.onFailure { return null }
        // A Binder call cannot be interrupted; a late one finishes on its own
        // thread and its answer is dropped.
        return withTimeoutOrNull(timeoutMillis) { result.await() }
    }

    /**
     * [context], read around the editor's selection, for where the transcript
     * goes: over the selection or at a plain cursor, as read; at the end of a
     * selection left alone ([collapses]), after the selected text, which the
     * keyboard already read ([selectedText]) — or nothing when it could not.
     */
    fun landing(context: Context, collapses: Boolean, selectedText: String?): Context? {
        if (!collapses) return context
        selectedText ?: return null
        return Context((context.before + selectedText).takeLast(InsertionFit.BEFORE_LENGTH), context.after)
    }
}

/**
 * Dictating over a selection: the transcript replaces it only if the editor
 * still has that same selection when the transcript arrives.
 */
internal object DictationSelection {
    data class Range(val start: Int, val end: Int, val text: String) {
        val isEmpty: Boolean get() = start == end
    }

    sealed interface Target {
        /** Commit as the editor stands: over the selection it still has, or at a plain cursor. */
        data object AsIs : Target

        /** Put the cursor at [position] first, leaving the selected text alone. */
        data class CollapseTo(val position: Int) : Target
    }

    /**
     * Where a saved transcript's Insert goes, given the selection when Insert
     * was tapped ([tapStart]..[tapEnd]) and the one the editor has once the
     * context read is back ([start]..[end]). As for a dictation: over the
     * selection only while it is the one there at the tap; a selection made
     * since is left alone and the transcript goes in at its end.
     */
    fun savedTarget(tapStart: Int, tapEnd: Int, start: Int, end: Int): Target {
        if (start < 0 || end < 0 || start == end) return Target.AsIs
        val same = minOf(start, end) == minOf(tapStart, tapEnd) && maxOf(start, end) == maxOf(tapStart, tapEnd)
        return if (same) Target.AsIs else Target.CollapseTo(maxOf(start, end))
    }

    /** The selection to remember when dictation starts, or null for a plain cursor. */
    fun remember(start: Int, end: Int, text: String?): Range? {
        if (start < 0 || end < 0 || start == end || text.isNullOrEmpty()) return null
        return Range(minOf(start, end), maxOf(start, end), text)
    }

    /**
     * Where the transcript goes, given the selection [remembered] at the start
     * and the one the editor has now ([current], read once at insert time).
     */
    fun target(remembered: Range?, current: Range?): Target = when {
        current == null || current.isEmpty -> Target.AsIs
        remembered != null && remembered == current -> Target.AsIs
        else -> Target.CollapseTo(current.end)
    }

    /**
     * As [target], from the editor's reported selection [start]..[end] and
     * its text as read ([text], null when the editor would not say). A
     * selection whose text cannot be read is never replaced: it might be one
     * the user made after the dictation started, so the transcript goes in at
     * its end instead.
     */
    fun target(remembered: Range?, start: Int, end: Int, text: String?): Target {
        if (start < 0 || end < 0 || start == end) return Target.AsIs
        val current = remember(start, end, text) ?: return Target.CollapseTo(maxOf(start, end))
        return target(remembered, current)
    }
}

/**
 * Taking back the last dictation this keyboard typed: only while exactly that
 * text is still right before the cursor, where it was put, with nothing
 * selected. Any edit since, by the user or the app, leaves it alone.
 */
internal object DictationUndo {
    /**
     * [before] is the text right before the cursor, read for the length of
     * the insertion; [cursor] the collapsed cursor the editor last reported,
     * or -1 when it has not.
     */
    fun matches(inserted: String, insertionStart: Int, before: String?, cursor: Int): Boolean {
        if (inserted.isEmpty() || before != inserted) return false
        return insertionStart < 0 || cursor < 0 || cursor == insertionStart + inserted.length
    }

    /**
     * What Undo should put back for a dictation that [replacesSelection]:
     * the selected text, only when it was read whole ([selectionLength] is
     * what the editor reported). Empty when nothing was replaced; null when
     * something was and Undo could not restore it faithfully.
     */
    fun replacedSelection(replacesSelection: Boolean, selectedText: String?, selectionLength: Int): String? {
        if (!replacesSelection) return ""
        return selectedText?.takeIf { it.isNotEmpty() && it.length == selectionLength }
    }
}
