package com.vocahq.vocaphone.dictation

import android.content.BroadcastReceiver
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.widget.Toast
import com.vocahq.vocaphone.VocaPhoneApplication
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * The recording notification's "Copy last" action: the newest transcript in
 * History goes onto the clipboard, and only because the user tapped it. Nothing
 * here reads the clipboard or pastes anywhere.
 *
 * Not exported; the notification's immutable PendingIntent is the only way in.
 */
class CopyLastTranscriptReceiver : BroadcastReceiver() {

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != ACTION_COPY_LAST) return
        val pending = goAsync()
        val app = context.applicationContext
        CoroutineScope(Dispatchers.IO).launch {
            try {
                val transcript = runCatching {
                    VocaPhoneApplication.container(app).history.latestTranscript()
                }.getOrNull()
                withContext(Dispatchers.Main) {
                    if (transcript == null) {
                        Toast.makeText(app, "No transcript to copy yet", Toast.LENGTH_SHORT).show()
                    } else {
                        app.getSystemService(ClipboardManager::class.java)
                            ?.setPrimaryClip(ClipData.newPlainText("VocaPhone transcript", transcript))
                        // No toast: Android 13 (the minimum) confirms a copy itself.
                    }
                }
            } finally {
                pending.finish()
            }
        }
    }

    companion object {
        const val ACTION_COPY_LAST = "com.vocahq.vocaphone.COPY_LAST_TRANSCRIPT"
    }
}
