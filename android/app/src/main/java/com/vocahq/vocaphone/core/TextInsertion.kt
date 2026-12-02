package com.vocahq.vocaphone.core

/**
 * Pure text arithmetic for direct insertion, kept away from Android types so the
 * splice and the undo rule can be tested exhaustively.
 */
object TextInsertion {

    data class Plan(
        /** The full field contents to hand to `ACTION_SET_TEXT`. */
        val updatedText: String,
        /** The transcript as it was actually written, including added spacing. */
        val inserted: String,
        val insertionStart: Int,
    ) {
        val cursor: Int get() = insertionStart + inserted.length
    }

    /**
     * An empty field reports its placeholder from `getText()`, so "Signal
     * message" or "Ask Google" would otherwise be spliced into the user's
     * message as if they had typed it. Not every editor sets the
     * showing-hint flag while doing this (WhatsApp's "Message" field does
     * not), so text that matches the field's own hint — ignoring case and
     * whitespace, since the two are reported through different paths — is
     * also placeholder.
     */
    fun fieldContents(text: String?, showingHintText: Boolean, hintText: String? = null): String {
        if (showingHintText) return ""
        val contents = text.orEmpty()
        if (contents.isBlank()) return ""
        if (hintText != null && normalizedForHintComparison(contents) == normalizedForHintComparison(hintText)) {
            return ""
        }
        return contents
    }

    private fun normalizedForHintComparison(value: String): String =
        value.filterNot(Char::isWhitespace).lowercase()

    /**
     * Splices [transcript] over the selection, adding the spacing a person would
     * have typed. Returns `null` when the transcript is blank or the selection is
     * not a range inside [existing]. With [fit], the words are fitted to the
     * sentence they land in from the same window the keyboard reads
     * ([InsertionFit.BEFORE_LENGTH] before, [InsertionFit.AFTER_LENGTH] after).
     */
    fun plan(
        existing: String,
        selectionStart: Int,
        selectionEnd: Int,
        transcript: String,
        field: InsertionFit.Field = InsertionFit.Field.UNKNOWN,
        fit: InsertionFit.Style? = null,
        keepsEdgeBreaks: Boolean = false,
    ): Plan? {
        val start = minOf(selectionStart, selectionEnd)
        val end = maxOf(selectionStart, selectionEnd)
        if (start < 0 || end > existing.length) return null

        val before = existing.substring(0, start)
        val after = existing.substring(end)
        val prepared = preparedTranscript(
            transcript,
            before.takeLast(InsertionFit.BEFORE_LENGTH),
            after.take(InsertionFit.AFTER_LENGTH),
            field,
            fit,
            keepsEdgeBreaks,
        )
        if (prepared.isEmpty()) return null

        return Plan(before + prepared + after, prepared, start)
    }

    /**
     * Mirrors the iOS spacing rule: separate the transcript from adjacent words,
     * but never from punctuation the user is dictating into.
     *
     * With [fit], the words are fitted to the sentence they land in first
     * ([InsertionFit]): mid-sentence "That" becomes "that", and a full stop
     * before text that goes on in lowercase goes. [before] and [after] null
     * means the field would not say: a new sentence, spaced as an empty field.
     *
     * [keepsEdgeBreaks] keeps the line breaks the transcript opens or closes
     * with, which only a dictated "new line" or "new paragraph" puts there
     * (Spoken punctuation): "hello new line" goes in as "Hello.\n", and a
     * dictation of only "new paragraph" as a blank line. Text after a dictated
     * break starts a new line and text before one ends its line, so neither is
     * fitted to the sentence around the cursor on that side. In a one-line
     * field a break would split the text or submit the form, so there the
     * edges are trimmed as before and the fit flattens the rest.
     */
    fun preparedTranscript(
        transcript: String,
        before: String?,
        after: String?,
        field: InsertionFit.Field = InsertionFit.Field.UNKNOWN,
        fit: InsertionFit.Style? = null,
        keepsEdgeBreaks: Boolean = false,
    ): String {
        var result = transcript.trim()
        val leading: String
        val trailing: String
        if (keepsEdgeBreaks && field != InsertionFit.Field.SINGLE_LINE) {
            leading = if (result.isEmpty()) transcript.filter { it == '\n' } else
                transcript.takeWhile { it.isWhitespace() }.filter { it == '\n' }
            trailing = if (result.isEmpty()) "" else transcript.takeLastWhile { it.isWhitespace() }.filter { it == '\n' }
        } else {
            leading = ""
            trailing = ""
        }
        if (result.isEmpty() && leading.isEmpty()) return result
        if (fit != null && result.isNotEmpty()) {
            result = InsertionFit.fit(
                result,
                before.takeIf { leading.isEmpty() },
                after.takeIf { trailing.isEmpty() },
                field,
                fit,
            )
        }
        result = leading + result + trailing
        if (result.isEmpty()) return result

        val previous = before?.lastOrNull()
        if (previous != null && !previous.isWhitespace() && !result.first().isWhitespace() &&
            !isPunctuation(result.first())
        ) {
            result = " $result"
        }

        val next = after?.firstOrNull()
        if (next != null && !next.isWhitespace() && !isPunctuation(next) && !result.last().isWhitespace()) {
            result += " "
        }
        return result
    }

    /** [trimmed] with the line breaks [original] opened and closed with. */
    fun withEdgeBreaks(original: String, trimmed: String): String {
        if (trimmed.isEmpty()) return original.filter { it == '\n' }
        val leading = original.takeWhile { it.isWhitespace() }.filter { it == '\n' }
        val trailing = original.takeLastWhile { it.isWhitespace() }.filter { it == '\n' }
        return leading + trimmed + trailing
    }

    /**
     * The caret a follow-up insert should trust. Editors that tokenize a
     * field's text (recipient pickers, chip fields — Messages' To: line is the
     * measured case) re-process the text `ACTION_SET_TEXT` wrote and then
     * publish a caret inside the span they moved. Splicing at that caret
     * interleaves the next dictation into the previous one. While the field
     * still ends with the transcript as it was written — padding included —
     * a collapsed caret that is not at the end is the editor's bookkeeping,
     * not the user's intent, so the end of the text is the safer write point.
     *
     * A range selection is different: it can only be the user's, and it is
     * always honored — dictating over a selection replaces it.
     */
    fun trustedCaret(
        existing: String,
        selectionStart: Int,
        selectionEnd: Int,
        lastInserted: String?,
    ): Pair<Int, Int> {
        if (lastInserted != null &&
            selectionStart == selectionEnd &&
            existing.endsWith(lastInserted) &&
            selectionStart != existing.length
        ) {
            return existing.length to existing.length
        }
        return selectionStart to selectionEnd
    }

    /**
     * Whether a write is really in the field, read back after `ACTION_SET_TEXT`
     * reported success. Some editors accept the action and drop the text
     * (WhatsApp on Samsung, #476), so the action's answer alone is not proof.
     * [before] and [fieldNow] are the field as [fieldContents] reads it,
     * placeholder already removed. The field has to have changed: the same
     * words already being there (dictating "Hello." again) proves nothing.
     * Spacing the editor trims is not a failure; the words are.
     */
    fun landed(before: String, fieldNow: String, inserted: String): Boolean {
        val words = inserted.trim()
        if (words.isEmpty()) return true
        if (fieldNow == before) return false
        return fieldNow.contains(words)
    }

    /**
     * Removes a previous insertion, but only when the exact transcript still sits
     * where it was written. If the user or the app has since edited that text,
     * returns `null` so Undo is disabled rather than destroying their edit.
     */
    fun undo(current: String, insertionStart: Int, inserted: String): String? {
        if (inserted.isEmpty()) return null
        val end = insertionStart + inserted.length
        if (insertionStart < 0 || end > current.length) return null
        if (!current.regionMatches(insertionStart, inserted, 0, inserted.length)) return null
        return current.removeRange(insertionStart, end)
    }

    private fun isPunctuation(character: Char): Boolean = when (character.category) {
        CharCategory.CONNECTOR_PUNCTUATION,
        CharCategory.DASH_PUNCTUATION,
        CharCategory.START_PUNCTUATION,
        CharCategory.END_PUNCTUATION,
        CharCategory.INITIAL_QUOTE_PUNCTUATION,
        CharCategory.FINAL_QUOTE_PUNCTUATION,
        CharCategory.OTHER_PUNCTUATION,
        -> true

        else -> false
    }
}
