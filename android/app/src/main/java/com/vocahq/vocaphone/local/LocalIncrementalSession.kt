package com.vocahq.vocaphone.local

import com.vocahq.vocaphone.core.HallucinationGuard

/**
 * An on-device dictation decoded while it is still being recorded.
 *
 * Two engines implement it: [SherpaIncrementalSession], which decodes bounded
 * windows as they fill, and [WhisperIncrementalSession], which decodes at the
 * speaker's pauses. Both are latency optimizations, not a second source of
 * truth: the WAV keeps every frame, and a result that is not [LocalIncrementalResult.isSafe]
 * sends the caller to the complete-WAV decode.
 */
internal interface LocalIncrementalSession {
    /**
     * Non-blocking: called from the AudioRecord callback with every captured
     * frame, in order. [underCue] marks a frame captured while the start cue
     * was still sounding; the WAV keeps it, and each session decides whether
     * its model hears it.
     */
    fun offer(frame: ShortArray, underCue: Boolean = false): Boolean

    /** Called once the capture has stopped and every frame has been offered. */
    suspend fun finish(): LocalIncrementalResult

    fun cancel()
}

/** What an incremental session decoded, and the evidence needed before it can be trusted. */
internal data class LocalIncrementalResult(
    val transcription: LocalTranscription,
    /** A window that carried audio decoded to nothing. */
    val droppedAudibleChunk: Boolean = false,
    /** The streaming gain moved enough that one recording-wide gain would read differently. */
    val conditioningChanged: Boolean = false,
    val processingError: Throwable? = null,
    /**
     * What the speech detector says about whether anyone spoke, for
     * [HallucinationGuard]. Holds whether or not the result is safe: it is a
     * fact about the recording, not about this decode.
     */
    val speech: HallucinationGuard.Speech = HallucinationGuard.Speech.UNCHECKED,
    /** Whether the last stretch was decoded before Stop, during the pause at its end. */
    val reusedEarlyDecode: Boolean = false,
    /** Milliseconds of trailing non-speech left out of the decode. */
    val trimmedMillis: Int = 0,
) {
    /** A complete, stable result can bypass the post-capture WAV decode. */
    val isSafe: Boolean
        get() = processingError == null &&
            !droppedAudibleChunk &&
            !conditioningChanged &&
            transcription.text.isNotBlank()
}
