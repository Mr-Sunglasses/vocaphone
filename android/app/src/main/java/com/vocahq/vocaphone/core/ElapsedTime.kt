package com.vocahq.vocaphone.core

/**
 * How long a recording has run, as every Android surface shows it: the
 * keyboard's dictation bar and the floating mic both read "m:ss".
 */
object ElapsedTime {
    fun format(millis: Long): String {
        val totalSeconds = (millis / 1_000).coerceAtLeast(0)
        val seconds = (totalSeconds % 60).toString().padStart(2, '0')
        return "${totalSeconds / 60}:$seconds"
    }
}
