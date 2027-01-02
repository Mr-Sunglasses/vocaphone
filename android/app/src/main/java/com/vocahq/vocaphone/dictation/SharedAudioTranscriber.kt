package com.vocahq.vocaphone.dictation

import android.content.Context
import android.net.Uri
import com.vocahq.vocaphone.audio.SharedAudioDecoder
import com.vocahq.vocaphone.audio.SharedAudioException
import com.vocahq.vocaphone.core.CustomVocabulary
import com.vocahq.vocaphone.core.DictatedTranscript
import com.vocahq.vocaphone.core.ModelLanguageSupport
import com.vocahq.vocaphone.core.RecordingLimit
import com.vocahq.vocaphone.core.WordReplacements
import com.vocahq.vocaphone.gateway.GatewayClient
import com.vocahq.vocaphone.grammar.GrammarCorrector
import com.vocahq.vocaphone.local.LocalModelCatalog
import com.vocahq.vocaphone.local.LocalModelManager
import com.vocahq.vocaphone.settings.SettingsRepository
import com.vocahq.vocaphone.settings.VocaPhoneSettings
import com.vocahq.vocaphone.writing.PosTagger
import java.io.File
import java.util.UUID
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

/** Where a shared file is on its way to text, for the screen. */
sealed interface SharedAudioPhase {
    /** Decoding the file; [progress] is 0…1, or null when its length is unknown. */
    data class Reading(val progress: Float?) : SharedAudioPhase
    data class LoadingModel(val modelName: String) : SharedAudioPhase
    data class Transcribing(val onGateway: Boolean) : SharedAudioPhase
}

internal sealed interface SharedAudioRoute {
    data class OnDevice(val modelID: String) : SharedAudioRoute
    data object Gateway : SharedAudioRoute
    data class Unavailable(val message: String) : SharedAudioRoute
}

data class SharedAudioTranscript(
    val text: String,
    val language: String,
    val style: String,
    val onGateway: Boolean,
)

/**
 * The one temporary file a shared recording becomes, and the rule that it is
 * never kept: the decoded WAV (and any upload copy made beside it) is deleted
 * when transcription ends, whether it succeeded, failed or was cancelled.
 * Anything a killed process left behind is swept before the next file starts.
 *
 * One shared file at a time: they would queue on the same engine anyway, and
 * the sweep must not reach a file another transcription is still reading.
 */
internal object SharedAudioScratch {
    private val lock = Mutex()

    suspend fun <D, T> withTemporaryWav(
        directory: File,
        decode: suspend (File) -> D,
        use: suspend (File, D) -> T,
    ): T = lock.withLock {
        sweep(directory)
        directory.mkdirs()
        val wav = File(directory, "${UUID.randomUUID()}.wav")
        try {
            use(wav, decode(wav))
        } finally {
            sweep(directory)
        }
    }

    /**
     * Removes what a killed process left in [directory]: the decoded WAV of a
     * file whose transcription never finished. Under the lock, so a process
     * started by a share cannot sweep the WAV its own transcription is writing.
     */
    suspend fun sweepLeftovers(directory: File) = lock.withLock { sweep(directory) }

    /** Removes everything under [directory], keeping the directory. */
    fun sweep(directory: File) {
        directory.listFiles()?.forEach { it.deleteRecursively() }
    }
}

/**
 * One shared file at a time, the newest first: a file shared while another is
 * still transcribing cancels that one, which stops at its next window instead
 * of making the new file wait for the whole of it. The superseded screen is
 * told why rather than left spinning.
 */
internal class SharedAudioTurns {
    private var current: Job? = null

    @Synchronized
    fun claim(job: Job) {
        current?.takeIf { it != job }?.cancel(SupersededException())
        current = job
    }

    @Synchronized
    fun release(job: Job) {
        if (current == job) current = null
    }

    companion object {
        val shared = SharedAudioTurns()
    }
}

/** Why a shared file's transcription stopped: a newer one took its place. */
class SupersededException : CancellationException("Another recording was opened")

/**
 * Whether this cancellation is [SupersededException], directly or as the cause
 * a suspension point wrapped it in.
 */
internal fun CancellationException.isSuperseded(): Boolean =
    generateSequence<Throwable>(this) { it.cause.takeIf { cause -> cause !== it } }
        .take(8)
        .any { it is SupersededException }

/**
 * Runs [block] against gateway session [id] and, if it fails or is cancelled,
 * deletes that session so the gateway drops the audio it may already hold.
 * Bounded, so a gateway that went away cannot hold the next file for long.
 */
internal suspend fun <T> withGatewaySession(
    id: UUID,
    delete: suspend (UUID) -> Unit,
    block: suspend () -> T,
): T = try {
    block()
} catch (error: Throwable) {
    withContext(NonCancellable) {
        withTimeoutOrNull(GATEWAY_CLEANUP_MILLIS) { runCatching { delete(id) } }
    }
    throw error
}

internal const val GATEWAY_CLEANUP_MILLIS = 5_000L

/**
 * Turns an audio file shared to VocaPhone into a transcript, with the route the
 * user already chose for dictation: the selected on-device model, or their own
 * gateway when that is their route. The transcript goes through the same
 * finishing as a dictation, and nothing is saved here; History gets it only if
 * the user taps Save.
 */
class SharedAudioTranscriber(
    private val context: Context,
    private val settings: SettingsRepository,
    private val localModels: LocalModelManager,
    private val grammar: GrammarCorrector?,
    private val isDictionaryWord: (String) -> Boolean,
    /**
     * The launch's retired-model migration. A share can be the first thing a
     * cold process does, and settings read before it finishes can name a model
     * the catalog no longer has.
     */
    private val awaitSettingsMigration: suspend () -> Unit = {},
    private val scratchDirectory: File = File(context.cacheDir, SCRATCH_DIRECTORY),
) {

    suspend fun transcribe(uri: Uri, onPhase: (SharedAudioPhase) -> Unit): SharedAudioTranscript {
        awaitSettingsMigration()
        val configuration = settings.current()
        val token = if (configuration.localTranscriptionEnabled) null else settings.token()
        // A stat pass, not the downloaded set: on a cold launch that set is
        // still empty until the background refresh fills it in.
        val modelID = when (val route = route(configuration, token, localModels::modelFilesPresent)) {
            is SharedAudioRoute.OnDevice -> route.modelID
            SharedAudioRoute.Gateway -> null
            is SharedAudioRoute.Unavailable -> throw SharedAudioException(route.message)
        }
        onPhase(SharedAudioPhase.Reading(null))
        return SharedAudioScratch.withTemporaryWav(
            directory = scratchDirectory,
            decode = { wav ->
                SharedAudioDecoder.decodeToWav(context, uri, wav) { onPhase(SharedAudioPhase.Reading(it)) }
            },
            use = { wav, durationMillis ->
                if (modelID != null) {
                    transcribeLocally(wav, modelID, configuration, onPhase)
                } else {
                    transcribeOnGateway(wav, durationMillis, configuration, checkNotNull(token), onPhase)
                }
            },
        )
    }

    private suspend fun transcribeLocally(
        wav: File,
        modelID: String,
        configuration: VocaPhoneSettings,
        onPhase: (SharedAudioPhase) -> Unit,
    ): SharedAudioTranscript {
        localModels.beginUse()
        try {
            if (configuration.fixGrammar) grammar?.warm()
            val local = coroutineScope {
                val progress = launch {
                    localModels.state.collect { state ->
                        onPhase(
                            state.preparing?.let { SharedAudioPhase.LoadingModel(it) }
                                ?: SharedAudioPhase.Transcribing(onGateway = false),
                        )
                    }
                }
                try {
                    localModels.transcribe(
                        wav,
                        modelID,
                        configuration.effectiveLanguage.wireValue,
                        configuration.transcriptionQuality,
                        configuration.whisperVocabulary,
                        translateTo = configuration.translationTarget,
                        replacementTargets = WordReplacements.hintTargets(configuration.replacements),
                    )
                } finally {
                    progress.cancel()
                }
            }
            val language = ModelLanguageSupport.outputLanguage(
                requested = configuration.effectiveLanguage.wireValue,
                reported = local.language,
                translateTo = configuration.translationTarget,
            )
            val text = finish(
                local.text,
                configuration,
                language = language,
                styledUpstream = false,
                lowConfidenceWords = local.confidence.lowConfidenceWords,
            )
            return SharedAudioTranscript(text, configuration.effectiveLanguage.wireValue, configuration.style.wireValue, false)
        } finally {
            localModels.endUse(configuration.modelIdleTimeout.delayMs)
        }
    }

    private suspend fun transcribeOnGateway(
        wav: File,
        durationMillis: Long,
        configuration: VocaPhoneSettings,
        token: String,
        onPhase: (SharedAudioPhase) -> Unit,
    ): SharedAudioTranscript {
        onPhase(SharedAudioPhase.Transcribing(onGateway = true))
        val client = GatewayClient(configuration.gatewayUrl, token)
        val limitSeconds = RecordingLimit.gatewaySeconds(client.health().maximumDurationSeconds)
        if (durationMillis > limitSeconds * 1_000L) {
            throw SharedAudioException(
                "This recording is ${minutesLabel(durationMillis)} long and your gateway accepts up to " +
                    "${minutesLabel(limitSeconds * 1_000L)}. Turn on an on-device model to transcribe it on this phone.",
            )
        }
        val sessionId = UUID.randomUUID()
        val language = configuration.effectiveLanguage.wireValue
        val session = withGatewaySession(sessionId, client::delete) {
            client.createSession(sessionId, language, configuration.style.wireValue)
            val uploaded = client.uploadAudio(sessionId, wav, finishOnUpload = true)
            client.finishUploaded(sessionId, uploaded)
        }
        val text = finish(session.transcript, configuration, language = language, styledUpstream = true)
        return SharedAudioTranscript(text, language, configuration.style.wireValue, true)
    }

    /**
     * The same finishing a dictation gets, minus the cursor's context terms.
     * Off the main thread: on a long transcript the tagger and grammar model
     * take long enough to freeze the screen's progress and Close button.
     */
    private suspend fun finish(
        raw: String?,
        configuration: VocaPhoneSettings,
        language: String,
        styledUpstream: Boolean,
        lowConfidenceWords: Set<String>? = null,
    ): String = withContext(Dispatchers.Default) {
        val text = DictatedTranscript.finished(
            raw,
            style = configuration.style,
            language = language,
            styledUpstream = styledUpstream,
            repairSpeech = configuration.repairSpeech,
            pauseStopRepair = configuration.pauseStopRepair,
            posTagger = ::tagger,
            spokenPunctuation = configuration.spokenPunctuation,
            numbersAsDigits = configuration.numbersAsDigits,
            smallNumbersAsWords = configuration.smallNumbersAsWords,
            spokenEmoji = configuration.spokenEmoji,
            chineseScript = configuration.chineseScript,
            serbianLatin = configuration.serbianLatin,
            snippets = configuration.snippets,
            vocabulary = CustomVocabulary.terms(configuration.whisperVocabulary),
            replacements = configuration.replacements,
            lowConfidenceWords = lowConfidenceWords,
            isDictionaryWord = isDictionaryWord,
            // As for dictation: Fix grammar runs on this phone's transcripts only.
            grammar = grammar?.takeIf { configuration.fixGrammar && !styledUpstream },
        )
        if (text.isBlank()) throw SharedAudioException("No speech was found in this recording.")
        text
    }

    private fun tagger(): PosTagger? =
        runCatching { PosTagger.parse(context.assets.open("en-pos.bin").use { it.readBytes() }) }.getOrNull()

    companion object {
        /**
         * Which route a shared file takes: the user's dictation route, and
         * only once it can actually run. [modelFilesPresent] is a stat check
         * of the model's files.
         */
        internal fun route(
            configuration: VocaPhoneSettings,
            token: String?,
            modelFilesPresent: (String) -> Boolean,
        ): SharedAudioRoute {
            if (configuration.localTranscriptionEnabled) {
                val model = LocalModelCatalog.find(configuration.localModelId)
                return if (model != null && modelFilesPresent(model.id)) {
                    SharedAudioRoute.OnDevice(model.id)
                } else {
                    SharedAudioRoute.Unavailable(
                        "Download an on-device model in VocaPhone first, then share the file again.",
                    )
                }
            }
            return if (configuration.isConfigured && !token.isNullOrEmpty()) {
                SharedAudioRoute.Gateway
            } else {
                SharedAudioRoute.Unavailable(
                    "Choose a speech model in VocaPhone first: an on-device model, or your gateway.",
                )
            }
        }

        /** Under the cache directory: never backed up, and the system may clear it. */
        const val SCRATCH_DIRECTORY = "shared-audio"

        internal fun minutesLabel(millis: Long): String {
            val minutes = (millis + 59_999) / 60_000
            return if (minutes == 1L) "1 minute" else "$minutes minutes"
        }
    }
}
