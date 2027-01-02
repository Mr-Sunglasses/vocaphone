package com.vocahq.vocaphone.local

import android.app.ActivityManager
import android.content.Context
import android.os.Build
import android.os.SystemClock
import com.vocahq.vocaphone.audio.CaptureFormat
import com.vocahq.vocaphone.audio.SpeechAudioConditioning
import com.vocahq.vocaphone.core.CustomVocabulary
import com.vocahq.vocaphone.core.ModelLanguageSupport
import com.vocahq.vocaphone.core.RecognitionConfidence
import com.vocahq.vocaphone.core.RecognitionHints
import com.vocahq.vocaphone.core.TranscriptionQuality
import java.io.File
import java.io.FileInputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference
import kotlinx.coroutines.CoroutineExceptionHandler
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.yield
import okhttp3.Call
import okhttp3.OkHttpClient

/**
 * What an on-device engine produced, and the language that governs its output.
 *
 * The language matters because the writing styles punctuate by script — a
 * Devanagari sentence ends in a danda, not a full stop — and with Automatic
 * selected the request says only "auto". Whisper detects and reports; the
 * sherpa bridges do not expose it, so they leave this empty and the styler
 * falls back to inspecting the text. An explicit selection stays authoritative
 * even if an engine reports something contradictory.
 */
/** App-private folder that holds downloaded on-device models. */
const val LOCAL_MODELS_DIR = "local-models"

/** Under `noBackupFilesDir`: the bundled hotword vocabularies, copied out of the APK. */
private const val HOTWORD_VOCABULARY_DIR = "hotword-vocabularies"

data class LocalTranscription(
    val text: String,
    val language: String = "",
    /** What the engine was unsure of. Sherpa's prebuilt JNI reports nothing. */
    val confidence: RecognitionConfidence = RecognitionConfidence.UNREPORTED,
)

data class LocalModelState(
    val downloaded: Set<String> = emptySet(),
    val downloading: String? = null,
    val pendingUse: String? = null,
    val progress: Int = 0,
    val message: String? = null,
    /** Reported so the picker can hide models this phone cannot run. */
    val totalRamGB: Long = 0,
    /**
     * The model being loaded into memory right now, if any.
     *
     * Loading is slow enough to be worth saying out loud — hundreds of megabytes
     * of ONNX or GGML — and it happens again whenever the accuracy setting
     * changes a sherpa engine. Without this a dictation started in that window
     * just appears to hang.
     */
    val preparing: String? = null,
    /** Bytes transferred and expected, so progress can say more than a percent. */
    val downloadedBytes: Long = 0,
    val totalBytes: Long = 0,
    /** `SystemClock.elapsedRealtime()` when the transfer began, for the estimate. */
    val startedAtMillis: Long = 0,
    /**
     * Bytes a resumed attempt found already on disk. Counted in
     * [downloadedBytes] but not fetched since [startedAtMillis], so the
     * estimate leaves them out of the rate.
     */
    val resumedBytes: Long = 0,
    /** Free space on the models volume, refreshed when the picker asks. */
    val availableStorageBytes: Long = 0,
    /** Whether the active connection bills by the byte. */
    val meteredNetwork: Boolean = false,
    /**
     * The model whose last download failed, when Retry makes sense: [message]
     * then says why, and the picker shows it as an error with Retry rather
     * than as small grey text. Cleared by the next download.
     */
    val failedDownload: String? = null,
    /** Whether that failed download was a "download and use". */
    val failedDownloadForUse: Boolean = false,
    /**
     * The model whose last delete left files behind. It is out of [downloaded]
     * -- a half-deleted model must not be offered for use -- but the picker
     * offers the delete again rather than a download. It has its own notice
     * ([deleteFailureMessage]) rather than [message]: that line belongs to
     * whatever ran last, and a later download's failure there must keep its
     * Retry instead of pointing at this model.
     */
    val failedDelete: String? = null,
)

fun deleteFailureMessage(modelName: String): String = "Could not delete all of $modelName. Try again."


/** Leaving the picker or the activity must not cancel a running download. */
const val CANCEL_MODEL_DOWNLOAD_WHEN_HOST_LEAVES = false

/**
 * After the last dictation the native weights sit in RAM. They cost memory,
 * not CPU: nothing runs between decodes and the dictation's wake lock is gone,
 * so the phone still sleeps (and this timer stands still while it does). What
 * they do cost is every other app's room, and up to a gigabyte of it. Two
 * minutes of no use is long enough to start another dictation without a
 * reload; a phone with memory to spare keeps them longer by default
 * ([com.vocahq.vocaphone.settings.ModelIdleTimeout.defaultFor]).
 */
internal const val LOCAL_ENGINE_IDLE_UNLOAD_MS = 2 * 60 * 1000L

/**
 * How long weights loaded *ahead* of a dictation stay when none comes. Longer
 * than [LOCAL_ENGINE_IDLE_UNLOAD_MS] because the load is aimed at a screen the
 * user is still reading — setup's Ready page, a model just chosen — and still
 * bounded, because until a dictation starts the load is only a guess.
 */
internal const val LOCAL_ENGINE_WARM_UNLOAD_MS = 5 * 60 * 1000L

/** Left over after a speculative load: the keyboard, the recorder, the phone. */
internal const val LOCAL_ENGINE_WARM_HEADROOM_BYTES = 512L * 1024 * 1024

/** How long a partial download waits for a Retry before its files are reclaimed. */
internal const val ABANDONED_STAGING_MILLIS = 7 * 24 * 60 * 60 * 1000L

/** Why a model download was cancelled: what the Models page says afterwards. */
enum class DownloadCancelReason(val message: String) {
    USER("Model download canceled."),

    /**
     * Android 15 allows a dataSync foreground service six hours in a day and
     * then calls `onTimeout`. The download stops with a line that says why,
     * rather than "canceled" for a cancel the user never made, and keeps what
     * it fetched so Retry continues it.
     */
    TIME_LIMIT(
        "Model download stopped: Android limits background downloads to six hours. " +
            "Tap Retry to continue it, ideally on a faster connection.",
    ),
}

/**
 * The download in flight and, for each one, why it was cancelled.
 *
 * The reason belongs to the job, not to one shared slot: onTimeout can cancel
 * a download and the user start another before the first has reached its
 * unwind (it is still holding the download mutex), and a slot reset by that
 * start made the first report "canceled" instead of the time limit.
 */
internal class DownloadJobs {
    private class Active(val job: Job, val reason: AtomicReference<DownloadCancelReason>)

    private val active = AtomicReference<Active?>(null)

    /** [launch] gets this job's own reason, read by its unwind. */
    fun start(launch: (cancelReason: () -> DownloadCancelReason) -> Job): Job {
        val reason = AtomicReference(DownloadCancelReason.USER)
        val job = launch(reason::get)
        val entry = Active(job, reason)
        active.set(entry)
        job.invokeOnCompletion { active.compareAndSet(entry, null) }
        return job
    }

    fun current(): Job? = active.get()?.job

    /** Cancels the job in flight, if any, recording [reason] for its unwind first. */
    fun cancel(reason: DownloadCancelReason) {
        val entry = active.getAndSet(null) ?: return
        entry.reason.set(reason)
        entry.job.cancel()
    }
}

/**
 * Whether loading a model before anyone asked for it is worth the memory.
 *
 * A dictation loads regardless, because then the model is needed. A warm-up
 * is a guess, and a wrong guess on a phone that is already short gets the app
 * or the user's other apps killed — far worse than the seconds it would save.
 * [residentBytes] is a model already loaded that this one replaces: engines
 * are released before the next is built. Zero [availableBytes] means the
 * system would not say, which is not a reason to refuse.
 */
internal fun hasRoomToWarm(
    availableBytes: Long,
    thresholdBytes: Long,
    lowMemory: Boolean,
    modelBytes: Long,
    residentBytes: Long = 0,
): Boolean {
    if (lowMemory) return false
    if (availableBytes <= 0L) return true
    val usable = availableBytes - thresholdBytes.coerceAtLeast(0) + residentBytes.coerceAtLeast(0)
    return usable >= modelBytes.coerceAtLeast(0) + LOCAL_ENGINE_WARM_HEADROOM_BYTES
}

internal fun idleEngineUnloadDue(
    users: Int,
    lastIdleAtMs: Long,
    nowMs: Long,
    idleMs: Long = LOCAL_ENGINE_IDLE_UNLOAD_MS,
): Boolean = users <= 0 && nowMs - lastIdleAtMs >= idleMs

/** Owns model storage, atomic downloads, and the verified inference engine. */
class LocalModelManager(
    context: Context,
    private val client: OkHttpClient = OkHttpClient.Builder()
        .connectTimeout(30, TimeUnit.SECONDS)
        .readTimeout(10, TimeUnit.MINUTES)
        .build(),
    private val downloadScope: CoroutineScope = CoroutineScope(
        SupervisorJob() + Dispatchers.IO + CoroutineExceptionHandler { _, _ -> },
    ),
    /**
     * The languages the user speaks, as far as the phone knows, likeliest
     * first: what Automatic may choose among on a model that is told. See
     * [candidateLanguages].
     */
    private val spokenLanguages: suspend () -> List<String> = { DeviceProfile.phoneLanguages() },
) {
    private val appContext = context.applicationContext
    private val modelRoot = File(appContext.filesDir, LOCAL_MODELS_DIR).also { it.mkdirs() }
    private val downloadMutex = Mutex()
    private val engineScope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val engine = EngineOccupancy(
        scope = engineScope,
        residency = EngineResidency(SystemClock::uptimeMillis),
        isLoaded = { loadedModelID != null },
        release = ::releaseEngines,
        onIdleRelease = { onIdleRelease?.invoke() },
    )
    private val engineMutex get() = engine.mutex

    /**
     * Models present but still being hashed by [refresh]; null until its first
     * pass over the disk is done. See [awaitDownloaded].
     */
    private val unverified = MutableStateFlow<Set<String>?>(null)
    private val _state = MutableStateFlow(LocalModelState())
    val state: StateFlow<LocalModelState> = _state.asStateFlow()
    private val totalRamGB: Long by lazy {
        val info = ActivityManager.MemoryInfo()
        appContext.getSystemService(ActivityManager::class.java)?.getMemoryInfo(info)
        DeviceMemory.advertisedGB(info.totalMem)
    }

    /**
     * Whether this build and phone can run [model]: the same test the model
     * picker filters by (sherpa compiled in, enough memory).
     */
    fun canRun(model: LocalModelDescriptor): Boolean = LocalModelCatalog.isUsableOnDevice(model, totalRamGB)

    private var whisperContext: WhisperContext? = null
    private var sherpaRecognizer: SherpaRecognizer? = null
    @Volatile
    private var loadedModelID: String? = null
    private var loadedLanguage: String? = null

    /**
     * Canary bakes source and target into the recognizer exactly as it bakes
     * the language, so a change of translation target has to rebuild it too.
     * Empty means transcribe.
     */
    private var loadedTranslateTo: String = ""

    /**
     * Sherpa bakes the decoding method into the recognizer, so changing quality
     * means building a new one. Whisper takes its search parameters per call and
     * does not care.
     */
    private var loadedQuality: TranscriptionQuality? = null

    /**
     * Sherpa only: whether the loaded recognizer was built to take the user's
     * words as transducer hotwords. See [SherpaSearch].
     */
    private var loadedHotwordSearch = false

    /** The coroutine cannot interrupt a blocking OkHttp execute by itself. */
    private val activeDownloadCall = AtomicReference<Call?>(null)
    private val downloads = DownloadJobs()

    /**
     * Stat-only pass. Anything present but not yet marked as digest-checked is
     * hashed once afterwards, off this path: an IME process starts often enough
     * that hashing gigabytes on every start is a battery bug of its own.
     */
    /**
     * Re-reads only what can change while the app is backgrounded: the radio the
     * phone came back on, and the space left after whatever else was deleted.
     *
     * Split out of [refresh] because that one migrates layouts and hashes
     * gigabytes, which is not what every return to the foreground should cost.
     */
    suspend fun refreshConditions() = withContext(Dispatchers.IO) {
        _state.value = _state.value.copy(
            availableStorageBytes = availableStorageBytes(modelRoot),
            meteredNetwork = appContext.isOnMeteredNetwork(),
        )
    }

    suspend fun refresh() = withContext(Dispatchers.IO) {
        // Read off the main thread, for the settings screen that asks later.
        runCatching { decodeCapacity }
        try {
            verifyDownloads()
        } finally {
            // Whatever went wrong, nothing may wait on this any longer.
            unverified.value = emptySet()
        }
    }

    private fun verifyDownloads() {
        _state.value = _state.value.copy(
            totalRamGB = totalRamGB,
            availableStorageBytes = availableStorageBytes(modelRoot),
            meteredNetwork = appContext.isOnMeteredNetwork(),
        )
        migrateLegacyLayout()
        deleteRetiredModelFiles()
        deleteAbandonedStaging()
        val verified = mutableSetOf<String>()
        val pending = mutableListOf<LocalModelDescriptor>()
        LocalModelCatalog.all.forEach { model ->
            val directory = directoryFor(model)
            val present = runCatching {
                LocalModelIntegrity.verifySizes(model, directory, requireMarker = false)
            }.isSuccess
            if (!present) return@forEach
            if (LocalModelIntegrity.markerMatches(model, directory)) {
                verified += model.id
            } else {
                pending += model
            }
        }
        _state.value = _state.value.copy(downloaded = verified)
        unverified.value = pending.mapTo(mutableSetOf()) { it.id }
        pending.forEach { model ->
            val directory = directoryFor(model)
            val ok = runCatching { LocalModelIntegrity.verifyDigests(model, directory) }.isSuccess
            _state.value = if (ok) {
                _state.value.copy(downloaded = _state.value.downloaded + model.id)
            } else {
                directory.deleteRecursively()
                _state.value.copy(downloaded = _state.value.downloaded - model.id)
            }
            unverified.update { it.orEmpty() - model.id }
        }
    }

    /**
     * [isDownloaded], for a caller that can wait for the launch [refresh] to
     * have looked. The process starts because the keyboard is coming up, so the
     * first warm-up is usually ahead of it, and used to be dropped for a model
     * that was there all along.
     */
    private suspend fun awaitDownloaded(id: String): Boolean {
        combine(_state, unverified) { state, waiting ->
            id in state.downloaded || (waiting != null && id !in waiting)
        }.first { it }
        return isDownloaded(id)
    }

    /**
     * Whisper models used to live as bare `ggml-*.bin` files in the root. Moving
     * them into their own directory saves testers a multi-gigabyte re-download.
     */
    private fun migrateLegacyLayout() {
        LocalModelCatalog.all
            .filter { it.engine == LocalModelEngine.WHISPER }
            .forEach { model ->
                val legacy = File(modelRoot, model.primaryFile.path)
                if (!legacy.isFile) return@forEach
                val directory = directoryFor(model)
                val target = File(directory, model.primaryFile.path)
                if (target.isFile) {
                    legacy.delete()
                    return@forEach
                }
                directory.mkdirs()
                if (!legacy.renameTo(target)) legacy.delete()
            }
    }

    /**
     * Reclaim the disk a model still occupies after leaving the catalog.
     *
     * Nothing else will: every sweep in here iterates [LocalModelCatalog.all],
     * and the picker only ever lists catalog rows, so a removed model's files
     * become unreachable rather than deleted -- and these are not small. A
     * phone that had collected Whisper Medium and Large v2 is holding three
     * gigabytes it can no longer see, let alone free.
     *
     * Deletes only ids [RetiredModels] names, never "anything not in the
     * catalog": a directory this build does not recognise may belong to a newer
     * one the user downgraded from, and guessing there would delete a model
     * they are about to want back.
     */
    /**
     * An interrupted download keeps its partial files so Retry can continue
     * it (see [keepsPartialDownload]). One nobody retries would otherwise hold
     * hundreds of megabytes indefinitely, invisible to the picker, so a
     * staging folder untouched for [ABANDONED_STAGING_MILLIS] is reclaimed.
     */
    private fun deleteAbandonedStaging(now: Long = System.currentTimeMillis()) {
        val active = _state.value.downloading
        modelRoot.listFiles { file -> file.isDirectory && file.name.endsWith(".staging") }?.forEach { staging ->
            if (active != null && staging.name == ".$active.staging") return@forEach
            val newest = staging.walkBottomUp().maxOfOrNull(File::lastModified) ?: 0L
            if (now - newest > ABANDONED_STAGING_MILLIS) staging.deleteRecursively()
        }
    }

    private fun deleteRetiredModelFiles() {
        RetiredModels.replacements.keys.forEach { id ->
            if (LocalModelCatalog.find(id) != null) return@forEach
            File(modelRoot, id).takeIf(File::isDirectory)?.deleteRecursively()
            // Whisper models predating the per-model directory sat in the root
            // as bare GGML files, and `migrateLegacyLayout` only relocates the
            // ones still in the catalog.
            File(modelRoot, "ggml-$id.bin").takeIf(File::isFile)?.delete()
        }
    }

    fun totalRamGB(): Long = totalRamGB

    fun isDownloaded(id: String): Boolean = id in _state.value.downloaded

    fun isDownloading(id: String): Boolean = _state.value.downloading == id

    fun isDownloadingAny(): Boolean = _state.value.downloading != null

    fun hasPendingUse(): Boolean = _state.value.pendingUse != null

    /**
     * Whether every pinned file of [id] is on disk at its pinned size.
     *
     * A stat pass, not verification, and deliberately so: it answers "can this
     * dictation possibly succeed" at the moment one starts, which may be before
     * the launch [refresh] has filled [LocalModelState.downloaded] in. A model
     * that is present but later fails its digest check is still caught at
     * load time; what this rules out is recording a whole dictation for a
     * model that is not there at all.
     */
    fun modelFilesPresent(id: String): Boolean {
        if (id in _state.value.downloaded) return true
        val model = LocalModelCatalog.find(id) ?: return false
        return runCatching {
            LocalModelIntegrity.verifySizes(model, directoryFor(model), requireMarker = false)
        }.isSuccess
    }

    fun directoryFor(model: LocalModelDescriptor): File = File(modelRoot, model.id)

    /**
     * [model]'s [LocalModelDescriptor.hotwordVocabularyFile] as a file
     * sherpa-onnx can open by path, or null when it has none or the copy
     * failed. The recognizer is built from files rather than the asset
     * manager, so the bundled asset (12 KB) is copied out once per process,
     * whole or not at all, beside nothing a model download verifies.
     */
    private fun bundledHotwordVocabulary(model: LocalModelDescriptor): File? {
        val name = model.hotwordVocabularyFile ?: return null
        return synchronized(hotwordVocabularies) {
            hotwordVocabularies.getOrPut(name) {
                runCatching {
                    val directory = File(appContext.noBackupFilesDir, HOTWORD_VOCABULARY_DIR).apply { mkdirs() }
                    val target = File(directory, name)
                    val partial = File(directory, "$name.partial")
                    appContext.assets.open(name).use { input ->
                        partial.outputStream().use { input.copyTo(it) }
                    }
                    check(partial.renameTo(target)) { "could not move $name into place" }
                    target
                }.getOrElse { return null }
            }
        }
    }

    /** Copied at most once per process; see [bundledHotwordVocabulary]. */
    private val hotwordVocabularies = mutableMapOf<String, File>()

    /**
     * Starts decoding a dictation while it is recorded, or returns null to
     * leave it to the complete-WAV decode after Stop.
     *
     * Sherpa streams bounded windows as it always has. With
     * [transcribeWhileRecording] (Settings; null is a user who never chose, see
     * [transcribesWhileRecording]) a Silero speech detector listens too:
     * Whisper then decodes at each pause ([WhisperIncrementalSession]), sherpa
     * also splits at the pauses it hears, and both leave the trailing pause
     * out. Without a detector -- the setting off, or a build with no
     * sherpa-onnx to run one -- Whisper keeps its finish-time decode.
     */
    internal fun startIncrementalSession(
        modelID: String,
        language: String,
        scope: CoroutineScope,
        quality: TranscriptionQuality = TranscriptionQuality.DEFAULT,
        translateTo: String = "",
        vocabulary: String = "",
        replacementTargets: List<String> = emptyList(),
        contextTerms: suspend () -> List<String> = { emptyList() },
        transcribeWhileRecording: Boolean? = null,
    ): LocalIncrementalSession? {
        val model = LocalModelCatalog.find(modelID) ?: return null
        val resolved = if (model.englishOnly) "en" else language
        val target = model.resolveTranslationTarget(translateTo, resolved)
        val listens = transcribesWhileRecording(transcribeWhileRecording, modelID, quality, target)
        val detector: () -> SpeechActivityDetector? =
            if (listens) ({ SileroSpeechDetector.create(appContext.assets) }) else ({ null })
        if (model.engine == LocalModelEngine.WHISPER) {
            if (!listens) return null
            return WhisperIncrementalSession(
                scope = scope,
                prepare = { prepareEngine(model, resolved, quality, target) },
                detector = detector,
                decode = { samples, heard ->
                    decodePrepared(
                        samples,
                        model,
                        // whisper.cpp detects the language of a whole recording
                        // once, from its start, so later chunks keep the first
                        // one's: a short one on its own can be misheard as
                        // another language. A translation reports its target,
                        // not what was spoken, so it detects each time.
                        heard?.takeIf { resolved == "auto" && target.isEmpty() } ?: resolved,
                        quality,
                        vocabulary,
                        target,
                        replacementTargets,
                        contextTerms(),
                    )
                },
            )
        }
        if (!canStreamIncrementally(model.engine, target)) return null
        // Whether the recognizer is built for hotword search is the user's
        // lists' decision alone: the terms from around the cursor never switch
        // it into beam search, or a warm-up started before they are read and
        // this session would ask for different recognizers.
        val hotwordSearch = hotwordSearchFor(model, vocabulary, replacementTargets)
        // The hotwords themselves are resolved at the first decode rather than
        // here: the terms from around the cursor are still being read while the
        // microphone starts, and the first decode waits for a pause in speech
        // anyway. Decodes run one at a time, so the first one settles it.
        var hotwords: String? = null
        var languages: List<String> = emptyList()
        var resolvedForDecode = false
        return SherpaIncrementalSession(
            scope = scope,
            prepare = { prepareEngine(model, resolved, quality, target, hotwordSearch) },
            detector = detector,
            decode = { samples ->
                if (!resolvedForDecode) {
                    hotwords = sherpaHotwords(model, vocabulary, replacementTargets, contextTerms())
                    languages = candidateLanguages(model, resolved)
                    resolvedForDecode = true
                }
                decodePreparedSherpa(samples, model, resolved, quality, target, hotwords, hotwordSearch, languages)
            },
        )
    }

    /** [LocalModelDescriptor.candidateLanguages], asking who is speaking only when the model listens. */
    private suspend fun candidateLanguages(model: LocalModelDescriptor, requested: String): List<String> =
        if (model.sherpaFamily?.choosesAmongLanguages == true) {
            model.candidateLanguages(requested, spokenLanguages())
        } else {
            emptyList()
        }

    private val decodeCapacity by lazy {
        DecodeCapacity(totalRamGB, readCoreMaxKHz(), Build.VERSION.MEDIA_PERFORMANCE_CLASS)
    }

    /**
     * Whether a dictation with [modelID] decodes at pauses: the user's own
     * answer when there is one ([chosen]), and what this phone can carry
     * otherwise ([transcribesWhileRecordingByDefault]). Settings shows the same
     * answer. Never without sherpa-onnx, which runs the speech detector.
     */
    fun transcribesWhileRecording(
        chosen: Boolean?,
        modelID: String,
        quality: TranscriptionQuality,
        translateTo: String,
    ): Boolean {
        if (!LocalModelCatalog.sherpaAvailable) return false
        if (chosen != null) return chosen
        val model = LocalModelCatalog.find(modelID) ?: return false
        return transcribesWhileRecordingByDefault(model, quality, translateTo, decodeCapacity)
    }

    /**
     * Starts a download on [downloadScope] so leaving setup or settings does
     * not cancel it. Only [cancelDownload] stops an in-flight job.
     */
    fun startDownload(model: LocalModelDescriptor, useWhenReady: Boolean = false): Job {
        cancelDownload()
        return downloads.start { cancelReason ->
            downloadScope.launch { download(model, useWhenReady, cancelReason) }
        }
    }

    fun activeDownload(): Job? = downloads.current()

    fun markAdopted(id: String) {
        _state.update { if (it.pendingUse == id) it.copy(pendingUse = null) else it }
    }

    fun clearPendingUse(id: String) = markAdopted(id)


    fun cancelDownload(reason: DownloadCancelReason = DownloadCancelReason.USER) {
        downloads.cancel(reason)
        activeDownloadCall.get()?.cancel()
    }

    /**
     * Keeps a verified download recoverable when native engine initialization
     * fails. Selection is deliberately not changed: setup must not claim that a
     * model is ready until the runtime has loaded it successfully once.
     */
    fun reportPreparationFailure(model: LocalModelDescriptor) {
        _state.value = _state.value.copy(
            message = "Could not load ${model.displayName}. " +
                "The verified download is still available; try using it again.",
        )
    }

    suspend fun download(
        model: LocalModelDescriptor,
        useWhenReady: Boolean = false,
        cancelReason: () -> DownloadCancelReason = { DownloadCancelReason.USER },
    ) = downloadMutex.withLock {
        // Checked here rather than only in the picker: a download reaching 95%
        // and then failing on a full phone is minutes of the user's time and an
        // error that does not say what to delete. Bytes already staged by an
        // interrupted attempt are already on disk and need no new room.
        val free = availableStorageBytes(modelRoot)
        val staged = stagingFor(model).walkBottomUp().filter(File::isFile).sumOf(File::length)
        val needed = (requiredStorageBytes(model.sizeBytes) - staged).coerceAtLeast(0)
        if (free in 1..<needed) {
            val sentence = "${model.displayName} needs ${byteLabel(needed)} free and this " +
                "phone has ${byteLabel(free)}. Free up some space and try again."
            _state.value = _state.value.copy(
                message = sentence,
                failedDownload = model.id,
                failedDownloadForUse = useWhenReady,
            )
            // Thrown rather than returned: the caller reads a normal return as a
            // finished download, reports it as one, and then tries to load a
            // model that was never fetched.
            throw LocalModelStorageException(sentence)
        }
        require(LocalModelCatalog.isUsableOnDevice(model, totalRamGB)) {
            if (model.engine == LocalModelEngine.SHERPA_ONNX && !LocalModelCatalog.sherpaAvailable) {
                "${model.displayName} needs an Arm device."
            } else {
                "${model.displayName} needs at least ${model.minimumRamGB} GB of RAM."
            }
        }
        withContext(Dispatchers.IO) {
            val target = directoryFor(model)
            if (runCatching { LocalModelIntegrity.verifySizes(model, target) }.isSuccess) {
                _state.value = _state.value.copy(downloaded = _state.value.downloaded + model.id)
                return@withContext
            }

            // Not cleared first: a previous attempt that was interrupted left
            // a verified-as-it-goes prefix here, and downloadFile continues it.
            val staging = stagingFor(model)
            staging.mkdirs()
            _state.value = _state.value.copy(
                downloading = model.id,
                pendingUse = if (useWhenReady) model.id else _state.value.pendingUse,
                progress = 0,
                message = null,
                failedDownload = null,
                failedDownloadForUse = false,
                // The download replaces whatever a failed delete left.
                failedDelete = _state.value.failedDelete.takeIf { it != model.id },
                downloadedBytes = 0,
                totalBytes = model.sizeBytes,
                startedAtMillis = SystemClock.elapsedRealtime(),
                resumedBytes = 0,
            )
            try {
                var completed = 0L
                model.files.forEach { pinned ->
                    val installed = File(staging, pinned.path)
                    val archive = File(staging, "${pinned.path}.gz")
                    // Unpacked by an attempt that was interrupted later on. The
                    // digest pass below still reads every byte of it.
                    if (pinned.unpacked != null && installed.length() == pinned.unpacked.sizeBytes) {
                        archive.delete()
                        completed += pinned.sizeBytes
                        return@forEach
                    }
                    val destination = if (pinned.unpacked == null) installed else archive
                    destination.parentFile?.mkdirs()
                    val actual = downloadFile(
                        url = LocalModelCatalog.downloadUrl(model, pinned),
                        destination = destination,
                        expectedBytes = pinned.sizeBytes,
                        alreadyCompleted = completed,
                        totalBytes = model.sizeBytes,
                    )
                    if (destination.length() != pinned.sizeBytes) {
                        throw ModelDownloadSizeException(pinned.path, destination.length(), pinned.sizeBytes)
                    }
                    if (!actual.equals(pinned.sha256, ignoreCase = true)) {
                        throw LocalModelIntegrityException(model.id, pinned.sha256, actual)
                    }
                    if (pinned.unpacked != null) {
                        unpackGzip(destination, installed, pinned.unpacked.sizeBytes)
                        destination.delete()
                    }
                    completed += pinned.sizeBytes
                }

                LocalModelIntegrity.verifyDigests(model, staging)
                target.deleteRecursively()
                check(staging.renameTo(target)) { "Could not commit the verified model" }
                LocalModelIntegrity.verifySizes(model, target)
                _state.value = _state.value.copy(
                    downloaded = _state.value.downloaded + model.id,
                    progress = 100,
                    downloadedBytes = model.sizeBytes,
                    message = "${model.displayName} downloaded and verified.",
                )
            } catch (error: CancellationException) {
                stopped(model, staging, useWhenReady, cancelReason())
                throw error
            } catch (error: Throwable) {
                if (!currentCoroutineContext().isActive) {
                    stopped(model, staging, useWhenReady, cancelReason())
                    throw CancellationException("Model download canceled", error)
                }
                if (!keepsPartialDownload(error, cancelReason = null)) staging.deleteRecursively()
                _state.value = _state.value.copy(
                    message = downloadFailureMessage(model.displayName, error),
                    failedDownload = model.id,
                    failedDownloadForUse = useWhenReady,
                ).withoutPendingUse(model.id)
                throw error
            } finally {
                _state.value = _state.value.copy(
                    downloading = null,
                    downloadedBytes = 0,
                    totalBytes = 0,
                    startedAtMillis = 0,
                    resumedBytes = 0,
                )
            }
        }
    }

    private fun stagingFor(model: LocalModelDescriptor): File = File(modelRoot, ".${model.id}.staging")

    /**
     * A cancelled download. The user's own Cancel discards what was fetched;
     * Android's time limit keeps it, so Retry continues instead of starting
     * over.
     */
    private fun stopped(
        model: LocalModelDescriptor,
        staging: File,
        useWhenReady: Boolean,
        reason: DownloadCancelReason,
    ) {
        val resumable = keepsPartialDownload(error = null, cancelReason = reason)
        if (!resumable) staging.deleteRecursively()
        _state.value = _state.value.copy(
            message = reason.message,
            failedDownload = model.id.takeIf { resumable },
            failedDownloadForUse = useWhenReady && resumable,
        ).withoutPendingUse(model.id)
    }

    /** One file of a speech model, reported into this manager's progress state. */
    private suspend fun downloadFile(
        url: String,
        destination: File,
        expectedBytes: Long,
        alreadyCompleted: Long,
        totalBytes: Long,
    ): String = fetchPinnedFile(
        client = client,
        url = url,
        destination = destination,
        expectedBytes = expectedBytes,
        activeCall = activeDownloadCall,
        onResumed = { bytes -> _state.value = _state.value.copy(resumedBytes = _state.value.resumedBytes + bytes) },
        onProgress = { onDisk -> reportProgress(alreadyCompleted + onDisk, totalBytes) },
    )

    private fun reportProgress(done: Long, totalBytes: Long) {
        _state.value = _state.value.copy(
            progress = ((done * 100) / totalBytes).toInt().coerceIn(0, 99),
            downloadedBytes = done.coerceAtMost(totalBytes),
        )
    }

    /**
     * Deletes [model]'s files, and any half-finished download of it. A failure
     * is reported on the Models page rather than dropped: the picker went on
     * showing a model as installed that was half gone, with no word why.
     */
    suspend fun delete(model: LocalModelDescriptor) = withContext(Dispatchers.IO) {
        engineMutex.withLock {
            if (loadedModelID == model.id) releaseEngines()
        }
        val removed = directoryFor(model).deleteRecursively() and
            stagingFor(model).deleteRecursively()
        _state.value = _state.value.copy(
            downloaded = _state.value.downloaded - model.id,
            failedDownload = _state.value.failedDownload.takeIf { it != model.id },
            failedDelete = if (removed) {
                _state.value.failedDelete.takeIf { it != model.id }
            } else {
                model.id
            },
            message = if (removed) "${model.displayName} deleted." else _state.value.message,
        )
    }

    private suspend fun releaseEngines() = releaseAndForget(
        release = {
            whisperContext?.release()
            sherpaRecognizer?.release()
        },
        forget = {
            whisperContext = null
            sherpaRecognizer = null
            loadedModelID = null
            loadedLanguage = null
            loadedTranslateTo = ""
            loadedQuality = null
            loadedHotwordSearch = false
        },
    )

    /** A dictation owns the engine until [endUse]; see [EngineOccupancy]. */
    fun beginUse() = engine.beginUse()

    fun endUse(idleMs: Long = LOCAL_ENGINE_IDLE_UNLOAD_MS) = engine.endUse(idleMs)

    /**
     * Start loading weights without waiting. Recording can begin on the same
     * tap; [transcribe] joins this work via [engineMutex].
     */
    fun warm(
        modelID: String,
        language: String,
        quality: TranscriptionQuality,
        translateTo: String,
        // Required, not defaulted: Parakeet Unified builds a different
        // recognizer when the user has custom words (beam search with
        // hotwords), and a warm-up that asked for the other one would replace
        // the loaded model just before the dictation loads it back. Both
        // lists are hotwords, so both decide it.
        vocabulary: String,
        replacementTargets: List<String>,
    ) {
        engine.launchLoad { prepare(modelID, language, quality, translateTo, vocabulary, replacementTargets) }
    }

    /**
     * Loads a model ahead of a dictation nobody has started yet, if the phone
     * has room for it (see [hasRoomToWarm]), and lets it go again after
     * [unloadAfterMs] if no dictation claims it. A dictation that starts while
     * this is still loading joins it through [engineMutex].
     *
     * Off the caller's thread, and dropped if the caller is cancelled before
     * the load begins. [stillWanted] is asked again right before it does. What
     * limits how often the keyboard can cause a load is [EngineResidency].
     */
    internal suspend fun warmAhead(
        trigger: WarmTrigger,
        request: WarmRequest,
        unloadAfterMs: Long = LOCAL_ENGINE_WARM_UNLOAD_MS,
        stillWanted: suspend () -> Boolean,
    ) = withContext(Dispatchers.Default) {
        val model = LocalModelCatalog.find(request.modelID) ?: return@withContext
        if (!awaitDownloaded(model.id)) return@withContext
        val spoken = if (model.englishOnly) "en" else request.language
        try {
            val build = engineBuild(
                model,
                spoken,
                request.quality,
                model.resolveTranslationTarget(request.translateTo, spoken),
                hotwordSearchFor(model, request.vocabulary, request.replacementTargets),
            )
            engine.loadAhead(
                trigger = trigger,
                holdMs = unloadAfterMs,
                needsLoad = { needsLoad(build) },
                stillWanted = { isDownloaded(model.id) && stillWanted() },
                hasRoom = { hasRoomFor(model) },
                load = { load(build) },
            )
        } catch (error: CancellationException) {
            throw error
        } catch (_: Exception) {
            // The dictation that follows tries again, and says so if it fails.
        }
    }

    private fun hasRoomFor(model: LocalModelDescriptor): Boolean {
        val resident = loadedModelID?.let(LocalModelCatalog::find)?.sizeBytes ?: 0L
        val memory = ActivityManager.MemoryInfo()
        appContext.getSystemService(ActivityManager::class.java)?.getMemoryInfo(memory)
        return hasRoomToWarm(
            availableBytes = memory.availMem,
            thresholdBytes = memory.threshold,
            lowMemory = memory.lowMemory,
            modelBytes = model.sizeBytes,
            residentBytes = resident,
        )
    }

    /**
     * Schedules the weights to be released after [afterMs] unless a dictation
     * is using them. For loads made ahead of a dictation, which would otherwise
     * stay resident until the system asked for the memory back.
     */
    fun unloadWhenIdle(afterMs: Long = LOCAL_ENGINE_WARM_UNLOAD_MS) = engine.unloadWhenIdle(afterMs)

    /** Drop native weights now if nothing is dictating. Used on memory trim. */
    fun releaseIfIdle() = engine.releaseIfIdle()

    /** Also released when the engines are dropped for being idle: the grammar session. */
    @Volatile
    var onIdleRelease: (() -> Unit)? = null

    /**
     * Loads the engine before a dictation needs it.
     *
     * Model loading is measured in seconds, and until now it always happened on
     * the critical path of whatever dictation happened to be first. Changing the
     * accuracy setting rebuilds a sherpa engine, so without this a user who
     * changes it and immediately dictates waits through the whole load with no
     * explanation. Failures are the caller's to ignore: this is an optimization,
     * and the real attempt will report the same problem properly.
     *
     * Waits for the launch [refresh] to have looked for the model, so a call
     * made while the process is starting is late rather than lost.
     */
    suspend fun prepare(
        modelID: String,
        language: String,
        quality: TranscriptionQuality,
        translateTo: String,
        vocabulary: String = "",
        replacementTargets: List<String> = emptyList(),
    ) {
        val model = LocalModelCatalog.find(modelID) ?: return
        if (!awaitDownloaded(model.id)) return
        val spoken = if (model.englishOnly) "en" else language
        prepareEngine(
            model,
            spoken,
            quality,
            model.resolveTranslationTarget(translateTo, spoken),
            hotwordSearchFor(model, vocabulary, replacementTargets),
        )
    }

    suspend fun transcribe(
        samples: FloatArray,
        modelID: String,
        language: String,
        quality: TranscriptionQuality = TranscriptionQuality.DEFAULT,
        vocabulary: String = "",
        conditioningStartSample: Int = 0,
        translateTo: String = "",
        replacementTargets: List<String> = emptyList(),
        contextTerms: List<String> = emptyList(),
    ): LocalTranscription {
        val model = LocalModelCatalog.find(modelID) ?: error("Unknown local model: $modelID")
        val resolved = if (model.englishOnly) "en" else language
        val target = model.resolveTranslationTarget(translateTo, resolved)
        val hotwordSearch = hotwordSearchFor(model, vocabulary, replacementTargets)
        prepareEngine(model, resolved, quality, target, hotwordSearch)
        // One gain and one DC-offset correction cover the complete recording.
        // Sherpa used to have a separate during-recording path that could apply
        // different conditioning and silently omit a window; the complete WAV
        // is deliberately authoritative now.
        return decodePrepared(
            SpeechAudioConditioning.condition(samples, conditioningStartSample),
            model,
            resolved,
            quality,
            vocabulary,
            target,
            replacementTargets,
            contextTerms,
        )
    }

    /** One recognizer: the model, and every setting it is built with. */
    private class EngineBuild(
        val model: LocalModelDescriptor,
        val language: String,
        val quality: TranscriptionQuality,
        val translateTo: String,
        /** Set only when the recognizer takes the user's words as hotwords. */
        val hotwordVocabulary: File?,
    )

    private suspend fun prepareEngine(
        model: LocalModelDescriptor,
        resolvedLanguage: String,
        requestedQuality: TranscriptionQuality,
        resolvedTranslateTo: String,
        requestedHotwordSearch: Boolean = false,
    ) {
        val build = engineBuild(model, resolvedLanguage, requestedQuality, resolvedTranslateTo, requestedHotwordSearch)
        engine.cancelUnload()
        engineMutex.withLock {
            if (needsLoad(build)) load(build)
        }
    }

    private suspend fun engineBuild(
        model: LocalModelDescriptor,
        resolvedLanguage: String,
        requestedQuality: TranscriptionQuality,
        resolvedTranslateTo: String,
        requestedHotwordSearch: Boolean,
    ): EngineBuild {
        // Stat-only: cheap enough to run per dictation, unlike a digest pass.
        withContext(Dispatchers.IO) { LocalModelIntegrity.verifySizes(model, directoryFor(model)) }
        return EngineBuild(
            model = model,
            language = resolvedLanguage,
            // Normalised to what the recognizer is actually built at. Every bundled
            // sherpa family is on greedy search, which reads neither field quality
            // reaches, so without this the accuracy control rebuilds a large model
            // to produce an identical one -- a long "Preparing…" and a peak-memory
            // spike for no change in the transcript.
            quality = model.loadedQuality(requestedQuality),
            translateTo = resolvedTranslateTo,
            // A copy the native side can open by path. Missing is greedy search,
            // not a recognizer sherpa-onnx would refuse to build.
            hotwordVocabulary = if (requestedHotwordSearch) {
                withContext(Dispatchers.IO) { bundledHotwordVocabulary(model) }
            } else {
                null
            },
        )
    }

    private fun needsLoad(build: EngineBuild): Boolean = shouldReloadLocalEngine(
        engine = build.model.engine,
        loadedModelID = loadedModelID,
        requestedModelID = build.model.id,
        loadedLanguage = loadedLanguage,
        requestedLanguage = build.language,
        loadedQuality = loadedQuality,
        requestedQuality = build.quality,
        languageIsBakedIn = build.model.sherpaFamily?.acceptsLanguage ?: true,
        loadedTranslateTo = loadedTranslateTo,
        requestedTranslateTo = build.translateTo,
        loadedHotwordSearch = loadedHotwordSearch,
        requestedHotwordSearch = build.hotwordVocabulary != null,
    )

    /** Replaces whatever is loaded. Call holding [engineMutex]. */
    private suspend fun load(build: EngineBuild) {
        val model = build.model
        val directory = directoryFor(model)
        releaseEngines()
        _state.value = _state.value.copy(preparing = model.displayName)
        try {
            // Let Compose render the loading message before native model
            // initialization occupies the worker thread for seconds.
            yield()
            // Not cancellable for the same reason the release is not:
            // the native load runs to its end either way, and one that
            // finished without being recorded was loaded again by the
            // next dictation.
            withContext(NonCancellable + Dispatchers.IO) {
                if (model.engine == LocalModelEngine.SHERPA_ONNX) {
                    sherpaRecognizer = SherpaRecognizer.create(
                        model = model,
                        directory = directory,
                        language = build.language,
                        threads = WhisperCpuConfig.preferredSherpaThreadCount,
                        quality = build.quality,
                        translateTo = build.translateTo,
                        hotwordVocabulary = build.hotwordVocabulary,
                    )
                } else {
                    whisperContext = WhisperContext.create(
                        File(directory, model.primaryFile.path).absolutePath,
                    ) ?: error("Could not load ${model.displayName}")
                }
                loadedLanguage = build.language
                loadedTranslateTo = build.translateTo
                loadedQuality = build.quality
                loadedHotwordSearch = build.hotwordVocabulary != null
                loadedModelID = model.id
            }
        } finally {
            _state.value = _state.value.copy(preparing = null)
        }
    }

    private suspend fun decodePrepared(
        samples: FloatArray,
        model: LocalModelDescriptor,
        resolvedLanguage: String,
        quality: TranscriptionQuality,
        vocabulary: String,
        resolvedTranslateTo: String,
        replacementTargets: List<String>,
        contextTerms: List<String>,
    ): LocalTranscription = engineMutex.withLock {
        check(
            loadedModelID == model.id &&
                (
                    model.engine == LocalModelEngine.WHISPER ||
                        model.sherpaFamily?.acceptsLanguage != true ||
                        (
                            loadedLanguage == resolvedLanguage &&
                                loadedTranslateTo == resolvedTranslateTo
                            )
                    ),
        ) {
            "Local transcription engine changed before inference started"
        }
        sherpaRecognizer?.let { recognizer ->
            val hotwords = sherpaHotwords(model, vocabulary, replacementTargets, contextTerms)
            val languages = candidateLanguages(model, resolvedLanguage)
            return@withLock withContext(Dispatchers.Default) {
                // Cancelled (the shared-file screen closed, the dictation was
                // cancelled), the decode stops at the next window and the
                // partial result is thrown away rather than returned.
                val result = recognizer.transcribe(samples, hotwords, languages) { !isActive }
                ensureActive()
                // No confidence: the prebuilt sherpa-onnx JNI's
                // OfflineRecognizerResult carries no log probabilities, so
                // this engine reports nothing (RecognitionConfidence.UNREPORTED).
                LocalTranscription(
                    result.text,
                    ModelLanguageSupport.outputLanguage(
                        requested = resolvedLanguage,
                        reported = result.language,
                        translateTo = resolvedTranslateTo,
                    ),
                )
            }
        }
        whisperContext?.transcribe(
            samples,
            resolvedLanguage,
            resolvedTranslateTo,
            quality,
            whisperPrompt(vocabulary, replacementTargets, contextTerms),
            model.cropsAudioContext && quality.whisperCropsAudioContext,
            WhisperCpuConfig.preferredThreadCount(model.id),
        ) ?: error("Local transcription engine is not loaded")
    }

    private suspend fun decodePreparedSherpa(
        samples: FloatArray,
        model: LocalModelDescriptor,
        resolvedLanguage: String,
        requestedQuality: TranscriptionQuality,
        resolvedTranslateTo: String,
        hotwords: String?,
        requestedHotwordSearch: Boolean,
        languages: List<String>,
    ): SherpaTranscript = engineMutex.withLock {
        check(
            sherpaEngineStillLoaded(
                model = model,
                requestedLanguage = resolvedLanguage,
                requestedQuality = requestedQuality,
                requestedTranslateTo = resolvedTranslateTo,
                loadedModelID = loadedModelID,
                loadedLanguage = loadedLanguage,
                loadedQuality = loadedQuality,
                loadedTranslateTo = loadedTranslateTo,
                // A window prepared for hotwords may decode on greedy search:
                // that is what a failed copy of the vocabulary loads. One
                // prepared without them must not meet a recognizer rebuilt
                // for another dictation's words.
                requestedHotwordSearch = requestedHotwordSearch && loadedHotwordSearch,
                loadedHotwordSearch = loadedHotwordSearch,
            ),
        ) {
            "On-device model changed during transcription"
        }
        val recognizer = sherpaRecognizer ?: error("Sherpa transcription engine is not loaded")
        withContext(Dispatchers.Default) { recognizer.transcribeChunk(samples, hotwords, languages) }
    }

    suspend fun transcribe(
        wavFile: File,
        modelID: String,
        language: String,
        quality: TranscriptionQuality = TranscriptionQuality.DEFAULT,
        vocabulary: String = "",
        conditioningStartSample: Int = 0,
        translateTo: String = "",
        replacementTargets: List<String> = emptyList(),
        contextTerms: List<String> = emptyList(),
    ): LocalTranscription = transcribe(
        withContext(Dispatchers.IO) { readWavSamples(wavFile) },
        modelID,
        language,
        quality,
        vocabulary,
        conditioningStartSample,
        translateTo,
        replacementTargets,
        contextTerms,
    )

    private fun readWavSamples(file: File): FloatArray = readPcm16WavSamples(file)
}

/**
 * The prompt whisper.cpp decodes [vocabulary] (the stored Settings text), the
 * user's [replacementTargets] and the dictation's [contextTerms] from around the
 * cursor with. See [RecognitionHints].
 */
internal fun whisperPrompt(
    vocabulary: String,
    replacementTargets: List<String> = emptyList(),
    contextTerms: List<String> = emptyList(),
): String =
    RecognitionHints.whisperPrompt(
        RecognitionHints.terms(
            CustomVocabulary.terms(vocabulary),
            replacementTargets = replacementTargets,
            contextTerms = contextTerms,
        ),
    )

/**
 * What a sherpa-onnx [model] is told to listen for: the user's [vocabulary] and
 * [replacementTargets], then the dictation's [contextTerms], as Qwen3-ASR's or
 * Parakeet Unified's hotwords, and nothing for a model that takes none. The
 * context terms never switch Unified into hotword search on their own (see
 * [RecognitionHints.sherpaHotwords]). Read per dictation, like Whisper's
 * prompt, so a list saved between two dictations applies to the second.
 */
internal fun sherpaHotwords(
    model: LocalModelDescriptor,
    vocabulary: String,
    replacementTargets: List<String> = emptyList(),
    contextTerms: List<String> = emptyList(),
): String? =
    RecognitionHints.sherpaHotwords(model, CustomVocabulary.terms(vocabulary), replacementTargets, contextTerms)

/**
 * Whether [model]'s recognizer is built to take [hotwords] in its search: only
 * for a model with a [LocalModelDescriptor.hotwordVocabularyFile], and only
 * while there are hotwords, so a user without custom words keeps greedy
 * search. See [SherpaSearch].
 */
/**
 * Whether [model]'s recognizer is built for hotword (beam) search, as warm-up,
 * [LocalModelManager.prepare], the incremental session and [LocalModelManager.transcribe]
 * all ask for it: the user's own lists alone. It takes no terms from around
 * the cursor on purpose; they are read after a warm-up has already asked, and
 * a different answer at decode time would load the model a second time (see
 * [RecognitionHints.sherpaHotwords]).
 */
internal fun hotwordSearchFor(
    model: LocalModelDescriptor,
    vocabulary: String,
    replacementTargets: List<String>,
): Boolean = takesHotwordSearch(model, sherpaHotwords(model, vocabulary, replacementTargets))

internal fun takesHotwordSearch(model: LocalModelDescriptor, hotwords: String?): Boolean =
    model.hotwordVocabularyFile != null && !hotwords.isNullOrEmpty()

/** The capture WAV's 16-bit PCM as floats, skipping its 44-byte header. */
internal fun readPcm16WavSamples(file: File): FloatArray {
    require(file.isFile) { "Recording is missing" }
    FileInputStream(file).use { input ->
        val header = ByteArray(44)
        require(input.read(header) == header.size) { "Recording header is incomplete" }
        require(header.copyOfRange(0, 4).contentEquals("RIFF".toByteArray())) {
            "Recording is not a RIFF WAV file"
        }
        val dataBytes = (file.length() - header.size).coerceAtLeast(0).toInt()
        // Converted a block at a time: reading all the PCM first held a
        // second copy of the recording (19.2 MB at ten minutes) alongside
        // the floats.
        val samples = FloatArray(dataBytes / CaptureFormat.BYTES_PER_SAMPLE)
        val block = ByteArray(64 * 1024)
        val view = ByteBuffer.wrap(block).order(ByteOrder.LITTLE_ENDIAN)
        var count = 0
        var carried = 0
        while (count < samples.size) {
            val read = input.read(block, carried, block.size - carried)
            if (read < 0) break
            val available = carried + read
            val whole = minOf(available / CaptureFormat.BYTES_PER_SAMPLE, samples.size - count)
            view.clear()
            repeat(whole) { samples[count++] = view.short / 32_768f }
            carried = available - whole * CaptureFormat.BYTES_PER_SAMPLE
            if (carried > 0) block.copyInto(block, 0, available - carried, available)
        }
        return if (count == samples.size) samples else samples.copyOf(count)
    }
}

/**
 * Whisper receives language, quality, and vocabulary with each decode; none of
 * them change the loaded native context. Sherpa bakes language and quality into
 * its recognizer and must rebuild when either changes.
 *
 * [languageIsBakedIn] is false for the families whose config has no language
 * field at all: rebuilding a 670 MB Parakeet because the user relabelled the
 * transcript language would cost seconds and change nothing about the decode.
 *
 * The translation target is baked in wherever the language is — it is the other
 * half of the same Canary config — so it is gated by the same flag. A family
 * that cannot translate has already had the target resolved away to empty by
 * [LocalModelDescriptor.resolveTranslationTarget], so it can never reload for a
 * setting it would ignore.
 */
internal fun shouldReloadLocalEngine(
    engine: LocalModelEngine,
    loadedModelID: String?,
    requestedModelID: String,
    loadedLanguage: String?,
    requestedLanguage: String,
    loadedQuality: TranscriptionQuality?,
    requestedQuality: TranscriptionQuality,
    languageIsBakedIn: Boolean = true,
    loadedTranslateTo: String = "",
    requestedTranslateTo: String = "",
    loadedHotwordSearch: Boolean = false,
    requestedHotwordSearch: Boolean = false,
): Boolean {
    if (loadedModelID != requestedModelID) return true
    if (engine != LocalModelEngine.SHERPA_ONNX) return false
    if (loadedQuality != requestedQuality) return true
    // Beam search with hotwords and greedy search are different recognizers.
    if (loadedHotwordSearch != requestedHotwordSearch) return true
    if (!languageIsBakedIn) return false
    return loadedLanguage != requestedLanguage || loadedTranslateTo != requestedTranslateTo
}

/**
 * The quality this model's engine is built at for [requested].
 *
 * What [LocalModelManager] records as loaded, so anything that later compares
 * against that record has to normalise through here too. Comparing the raw
 * setting instead failed every streaming window of a greedy sherpa model on
 * Fast or Accurate -- it is loaded at Balanced -- and sent each of those
 * dictations to the whole-file decode after Finish.
 */
internal fun LocalModelDescriptor.loadedQuality(requested: TranscriptionQuality): TranscriptionQuality =
    sherpaFamily?.effectiveQuality(requested) ?: requested

/**
 * Whether the sherpa engine in memory is still the one a streaming window was
 * prepared for. A different answer means it was reloaded underneath the
 * dictation and its windows can no longer be trusted.
 *
 * Compared on the same terms [shouldReloadLocalEngine] loads on: quality as
 * the family is built at it, and language and target only where the family
 * bakes them in. A family with no language field keeps whatever label it was
 * first loaded under, so a strict comparison there rejected a perfectly good
 * engine because the user's language had been relabelled since.
 */
internal fun sherpaEngineStillLoaded(
    model: LocalModelDescriptor,
    requestedLanguage: String,
    requestedQuality: TranscriptionQuality,
    requestedTranslateTo: String,
    loadedModelID: String?,
    loadedLanguage: String?,
    loadedQuality: TranscriptionQuality?,
    loadedTranslateTo: String,
    requestedHotwordSearch: Boolean = false,
    loadedHotwordSearch: Boolean = false,
): Boolean = loadedModelID == model.id &&
    loadedQuality == model.loadedQuality(requestedQuality) &&
    loadedHotwordSearch == requestedHotwordSearch &&
    (
        model.sherpaFamily?.acceptsLanguage != true ||
            (loadedLanguage == requestedLanguage && loadedTranslateTo == requestedTranslateTo)
        )

/**
 * The translation target this model can actually honour, or empty.
 *
 * Resolved here rather than trusted from the caller so that a stale setting —
 * a target picked under Canary and still stored after a switch to Parakeet —
 * can never reach an engine that would misread it, nor force a reload of one
 * that would ignore it.
 */
internal fun LocalModelDescriptor.resolveTranslationTarget(
    requested: String,
    spokenLanguage: String? = null,
): String {
    val target = requested.takeIf { it.isNotEmpty() && it in translationTargets }.orEmpty()
    if (target.isEmpty()) return ""
    // Canary has no detection. Automatic is resolved to English before the
    // recognizer is built, so a target with no spoken language named is a
    // translation out of English, not out of whatever was actually said.
    if (spokenLanguage != null &&
        translationNeedsExplicitSource &&
        (spokenLanguage.isEmpty() || spokenLanguage == "auto")
    ) {
        return ""
    }
    return target
}

/**
 * Whether a sherpa dictation may be decoded in windows while it is still being
 * spoken.
 *
 * Whisper never streams windows here; it decodes at the speaker's pauses
 * instead ([WhisperIncrementalSession]), cut where nothing overlaps. Translation rules
 * the rest out. Streaming decodes ten-second windows and stitches them by
 * matching repeated words across a half-second overlap, and both halves of that
 * assume the model returns the same words for the same audio. A translator does
 * not: the overlap comes back reworded, so nothing is deduplicated and the seam
 * is duplicated instead — and a sentence split across two windows is translated
 * twice, as two fragments that were never sentences. A translated dictation
 * gives up the latency and takes the whole-file path, where anything under
 * twelve seconds is a single decode of the whole thing.
 */
internal fun canStreamIncrementally(engine: LocalModelEngine, translateTo: String): Boolean =
    engine == LocalModelEngine.SHERPA_ONNX && translateTo.isEmpty()

/** [LocalModelState.pendingUse] cleared, but only if it names [id]: a newer download's intent is not this one's to drop. */
private fun LocalModelState.withoutPendingUse(id: String): LocalModelState =
    if (pendingUse == id) copy(pendingUse = null) else this
