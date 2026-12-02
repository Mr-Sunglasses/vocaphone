package com.vocahq.vocaphone.ui

import android.app.Application
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewModelScope
import com.vocahq.vocaphone.R
import com.vocahq.vocaphone.VocaPhoneApplication
import com.vocahq.vocaphone.audio.SharedAudioException
import com.vocahq.vocaphone.dictation.SharedAudioPhase
import com.vocahq.vocaphone.dictation.SharedAudioTranscriber
import com.vocahq.vocaphone.dictation.SharedAudioTranscript
import com.vocahq.vocaphone.dictation.SharedAudioTurns
import com.vocahq.vocaphone.dictation.isSuperseded
import com.vocahq.vocaphone.gateway.GatewayException
import com.vocahq.vocaphone.ui.theme.VocaPhoneTheme
import java.util.UUID
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.job
import kotlinx.coroutines.launch

/**
 * A voice message or audio file shared to VocaPhone (Share, or Open with),
 * turned into text the user can copy, share on, or save to History.
 *
 * The route is the one the user already picked for dictation. The decoded copy
 * of the audio lives only while it is transcribed ([SharedAudioTranscriber]),
 * and History gets the transcript only when the user taps Save.
 */
class SharedAudioActivity : ComponentActivity() {

    private val model: SharedAudioViewModel by viewModels()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        model.start(sharedUri(intent))
        setContent {
            VocaPhoneTheme(appSurfaces = true) {
                val state by model.state.collectAsStateWithLifecycle()
                SharedAudioScreen(state, onSave = model::save, onClose = ::finish)
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        model.start(sharedUri(intent), restart = true)
    }

    private fun sharedUri(intent: Intent): Uri? = when (intent.action) {
        Intent.ACTION_SEND -> intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
            ?: intent.clipData?.takeIf { it.itemCount > 0 }?.getItemAt(0)?.uri
        Intent.ACTION_VIEW -> intent.data
        else -> null
    }
}

enum class SharedAudioSave { Unsaved, Saving, Saved, Failed }

/**
 * Writes the transcript in [state] to History once. "Saved" is shown only after
 * [record] returns; a failed write goes back to a button the user can press
 * again instead of claiming a save that did not happen.
 */
internal suspend fun saveSharedTranscript(
    state: MutableStateFlow<SharedAudioState>,
    record: suspend (SharedAudioTranscript) -> Unit,
) {
    var transcript: SharedAudioTranscript? = null
    state.update { current ->
        val done = current as? SharedAudioState.Done
        if (done == null || done.save == SharedAudioSave.Saving || done.save == SharedAudioSave.Saved) {
            transcript = null
            current
        } else {
            transcript = done.transcript
            done.copy(save = SharedAudioSave.Saving)
        }
    }
    val text = transcript ?: return
    val outcome = try {
        record(text)
        SharedAudioSave.Saved
    } catch (error: CancellationException) {
        state.update { (it as? SharedAudioState.Done)?.copy(save = SharedAudioSave.Unsaved) ?: it }
        throw error
    } catch (error: Exception) {
        SharedAudioSave.Failed
    }
    state.update { (it as? SharedAudioState.Done)?.copy(save = outcome) ?: it }
}

sealed interface SharedAudioState {
    data class Working(val phase: SharedAudioPhase) : SharedAudioState
    data class Done(
        val transcript: SharedAudioTranscript,
        val save: SharedAudioSave = SharedAudioSave.Unsaved,
    ) : SharedAudioState
    data class Failed(val message: String) : SharedAudioState
}

class SharedAudioViewModel(application: Application) : AndroidViewModel(application) {
    private val container = VocaPhoneApplication.container(application)
    private val transcriber = SharedAudioTranscriber(
        context = application,
        settings = container.settings,
        localModels = container.localModels,
        grammar = container.grammar,
        isDictionaryWord = { it in container.englishWords },
        awaitSettingsMigration = container::awaitSettingsMigration,
    )
    private val _state = MutableStateFlow<SharedAudioState>(SharedAudioState.Working(SharedAudioPhase.Reading(null)))
    val state: StateFlow<SharedAudioState> = _state.asStateFlow()
    private var job: Job? = null

    /** Once per file: a rotation keeps the running transcription. */
    fun start(uri: Uri?, restart: Boolean = false) {
        if (job != null && !restart) return
        job?.cancel()
        if (uri == null) {
            _state.value = SharedAudioState.Failed("Nothing to transcribe: no audio file came with this share.")
            return
        }
        _state.value = SharedAudioState.Working(SharedAudioPhase.Reading(null))
        job = viewModelScope.launch {
            val run = coroutineContext.job
            SharedAudioTurns.shared.claim(run)
            try {
                val transcript = transcriber.transcribe(uri) { phase ->
                    // A cancelled run's last progress must not overwrite the
                    // run that replaced it.
                    if (run.isActive) _state.value = SharedAudioState.Working(phase)
                }
                _state.value = SharedAudioState.Done(transcript)
            } catch (error: CancellationException) {
                // Closed or replaced by onNewIntent: nothing to show. Replaced
                // by a share in another task: say so instead of spinning.
                if (!error.isSuperseded()) throw error
                _state.value = SharedAudioState.Failed(SUPERSEDED)
            } catch (error: SharedAudioException) {
                _state.value = SharedAudioState.Failed(error.message ?: GENERIC_FAILURE)
            } catch (error: GatewayException) {
                _state.value = SharedAudioState.Failed(error.userMessage)
            } catch (error: Throwable) {
                _state.value = SharedAudioState.Failed(error.message ?: GENERIC_FAILURE)
            } finally {
                SharedAudioTurns.shared.release(run)
            }
        }
    }

    fun save() {
        // The app's scope, not the view model's: closing the screen right
        // after tapping Save should not lose the entry.
        container.workScope.launch {
            saveSharedTranscript(_state) { transcript ->
                container.history.recordSuccess(
                    sessionId = UUID.randomUUID().toString(),
                    language = transcript.language,
                    style = transcript.style,
                    transcript = transcript.text,
                    targetPackage = null,
                    insertedIntoField = false,
                )
            }
        }
    }

    private companion object {
        const val GENERIC_FAILURE = "VocaPhone could not transcribe this recording."
        const val SUPERSEDED = "Stopped: another recording was opened in VocaPhone."
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun SharedAudioScreen(state: SharedAudioState, onSave: () -> Unit, onClose: () -> Unit) {
    val context = LocalContext.current
    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("Transcribe audio") },
                navigationIcon = {
                    IconButton(onClick = onClose) {
                        Icon(painterResource(R.drawable.ic_cancel), contentDescription = "Close")
                    }
                },
            )
        },
    ) { padding ->
        Column(
            Modifier
                .fillMaxSize()
                .padding(padding)
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 16.dp, vertical = 12.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            when (state) {
                is SharedAudioState.Working -> Working(state.phase)
                is SharedAudioState.Failed -> {
                    Notice(tone = NoticeTone.Attention) { Text(state.message) }
                    SecondaryButton("Close", onClick = onClose, modifier = Modifier.fillMaxWidth())
                }
                is SharedAudioState.Done -> {
                    Notice {
                        SelectionContainer {
                            Text(state.transcript.text, style = MaterialTheme.typography.bodyLarge)
                        }
                    }
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
                        PrimaryButton(
                            "Copy",
                            onClick = { context.copyToClipboard(state.transcript.text) },
                            modifier = Modifier.weight(1f),
                        )
                        SecondaryButton(
                            "Share",
                            onClick = { context.shareText(state.transcript.text) },
                            modifier = Modifier.weight(1f),
                        )
                    }
                    SecondaryButton(
                        when (state.save) {
                            SharedAudioSave.Saved -> "Saved to History"
                            SharedAudioSave.Saving -> "Saving…"
                            SharedAudioSave.Failed -> "Could not save. Try again"
                            SharedAudioSave.Unsaved -> "Save to History"
                        },
                        onClick = onSave,
                        enabled = state.save == SharedAudioSave.Unsaved || state.save == SharedAudioSave.Failed,
                        modifier = Modifier.fillMaxWidth(),
                    )
                    Text(
                        if (state.transcript.onGateway) {
                            "Transcribed by your gateway. VocaPhone kept no copy of the audio."
                        } else {
                            "Transcribed on this phone. VocaPhone kept no copy of the audio."
                        },
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            }
        }
    }
}

@Composable
private fun Working(phase: SharedAudioPhase) {
    val label = when (phase) {
        is SharedAudioPhase.Reading -> "Reading the recording…"
        is SharedAudioPhase.LoadingModel -> "Loading ${phase.modelName}… Please wait."
        is SharedAudioPhase.Transcribing ->
            if (phase.onGateway) "Transcribing on your gateway… Please wait." else "Transcribing on this phone… Please wait."
    }
    Text(label, style = MaterialTheme.typography.titleMedium)
    val progress = (phase as? SharedAudioPhase.Reading)?.progress
    if (progress != null) {
        LinearProgressIndicator(progress = { progress }, modifier = Modifier.fillMaxWidth())
    } else {
        LinearProgressIndicator(modifier = Modifier.fillMaxWidth())
    }
    Text(
        "Long recordings take a while. Keep this screen open until the text appears.",
        style = MaterialTheme.typography.bodySmall,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
    )
}
