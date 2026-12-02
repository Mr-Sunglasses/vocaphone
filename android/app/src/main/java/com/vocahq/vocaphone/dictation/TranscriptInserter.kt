package com.vocahq.vocaphone.dictation

import com.vocahq.vocaphone.core.CustomVocabulary
import com.vocahq.vocaphone.core.InsertionFit
import com.vocahq.vocaphone.settings.VocaPhoneSettings

/** What was written into a field, and where, so Undo can check it is still there. */
data class AppliedInsertion(
    val packageName: String?,
    val insertionStart: Int,
    val inserted: String,
    /**
     * The selection the transcript took the place of, for Undo to put back:
     * empty when nothing was selected, null when something was but could not
     * be read whole — Undo is then refused rather than losing it.
     */
    val replaced: String? = "",
)

enum class InsertionOutcome {
    /** The transcript is in the field and the cursor is after it. */
    INSERTED,

    /** No safe editable target: the transcript stays in history for the user. */
    NO_TARGET,

    /** A custom editor that does not implement the text actions. */
    UNSUPPORTED_EDITOR,

    /**
     * The editor accepted the write, but reading the field back did not find
     * the transcript in it. The transcript stays in history, and the bubble
     * offers to copy it.
     */
    UNCONFIRMED,
}

data class InsertionReport(
    val outcome: InsertionOutcome,
    val applied: AppliedInsertion? = null,
)

/**
 * Implemented by the IME. Kept as an interface so the dictation pipeline can be
 * exercised without the keyboard service running.
 */
interface TranscriptInserter {
    /**
     * Writes [transcript] into the focused field. With [fit], its words are
     * fitted to the sentence they land in ([InsertionFit]) where the field
     * may be read; null (Raw) is spacing only.
     */
    suspend fun insert(transcript: String, fit: InsertionFit.Style? = null): InsertionReport
    suspend fun undo(insertion: AppliedInsertion): Boolean
    fun currentTargetPackage(): String?
}

/**
 * How a dictation finished with these settings may be fitted to the sentence
 * it lands in: by its style and the language it is written in, never recasing
 * the user's own text (snippet expansions, custom vocabulary, replacements).
 * Null for Raw. A translated dictation is written in [VocaPhoneSettings.translationTarget],
 * not the language that was spoken (empty on a gateway, which never translates).
 */
fun VocaPhoneSettings.insertionFit(
    text: String,
    isDictionaryWord: (String) -> Boolean = { false },
): InsertionFit.Style? = InsertionFit.Style.dictation(
    style = style,
    language = translationTarget.ifEmpty { effectiveLanguage.wireValue },
    text = text,
    protected = snippets.map { it.expansion } +
        CustomVocabulary.terms(whisperVocabulary) +
        replacements.map { it.written },
    isDictionaryWord = isDictionaryWord,
)
