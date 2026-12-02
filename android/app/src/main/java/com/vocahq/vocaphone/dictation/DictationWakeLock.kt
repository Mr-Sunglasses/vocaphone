package com.vocahq.vocaphone.dictation

import android.content.Context
import android.os.PowerManager
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Job

/**
 * Keeps the CPU running for one dictation pipeline, whichever way it was
 * started: through the microphone service, a voice shortcut calling the
 * controller directly, or a retry (#403). The microphone keeps the phone up
 * while it records; after that, a phone whose screen was switched off is free
 * to suspend, and an on-device decode or a gateway reply would stall until the
 * next unlock, which looked like a lost dictation.
 *
 * One lock per pipeline, not reference counted, released when the pipeline
 * ends or settles into a repair (a model download is progress, not a
 * dictation), and bounded in case neither is ever seen.
 */
internal class DictationWakeLock(private val context: Context) {

    fun holdWhile(pipeline: Job, until: Deferred<Unit>? = null) {
        val lock = runCatching {
            context.getSystemService(PowerManager::class.java)
                ?.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, TAG)
                ?.apply {
                    setReferenceCounted(false)
                    acquire(LIMIT_MILLIS)
                }
        }.getOrNull() ?: return
        val release = { runCatching { if (lock.isHeld) lock.release() } }
        pipeline.invokeOnCompletion { release() }
        until?.invokeOnCompletion { release() }
    }

    private companion object {
        const val TAG = "vocaphone:dictation"

        /** Past the longest recording plus a long on-device decode. */
        const val LIMIT_MILLIS = 45L * 60L * 1000L
    }
}
