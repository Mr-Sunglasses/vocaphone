package com.vocahq.vocaphone.dictation

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.pm.PackageManager
import android.os.SystemClock
import androidx.core.content.ContextCompat
import com.vocahq.vocaphone.BuildConfig
import com.vocahq.vocaphone.accessibility.isAccessibilityServiceEnabled
import com.vocahq.vocaphone.audio.AudioCapture
import com.vocahq.vocaphone.audio.CueTiming
import com.vocahq.vocaphone.audio.CaptureFormat
import com.vocahq.vocaphone.audio.DictationRecording
import com.vocahq.vocaphone.audio.DictationTonePlayer
import com.vocahq.vocaphone.audio.MicrophoneInterruptedException
import com.vocahq.vocaphone.audio.MicrophoneInterruption
import com.vocahq.vocaphone.audio.PcmConversion
import com.vocahq.vocaphone.audio.SilentCapture
import com.vocahq.vocaphone.audio.UsableRecording
import com.vocahq.vocaphone.audio.WavWriter
import com.vocahq.vocaphone.core.ContextTerms
import com.vocahq.vocaphone.core.CustomVocabulary
import com.vocahq.vocaphone.core.DictatedTranscript
import com.vocahq.vocaphone.core.HallucinationGuard
import com.vocahq.vocaphone.core.WordReplacements
import com.vocahq.vocaphone.core.DictationFailure
import com.vocahq.vocaphone.core.DictationPhase
import com.vocahq.vocaphone.core.DictationState
import com.vocahq.vocaphone.core.DictationTone
import com.vocahq.vocaphone.core.MissingPermission
import com.vocahq.vocaphone.core.ModelLanguageSupport
import com.vocahq.vocaphone.core.PauseDetector
import com.vocahq.vocaphone.core.RecordingLimit
import com.vocahq.vocaphone.core.SnippetExpander
import com.vocahq.vocaphone.data.HistoryRepository
import com.vocahq.vocaphone.data.UsageStatsRepository
import com.vocahq.vocaphone.data.DiagnosticLog
import com.vocahq.vocaphone.gateway.GatewayClient
import com.vocahq.vocaphone.gateway.GatewayException
import com.vocahq.vocaphone.gateway.GatewayRecordingTransport
import com.vocahq.vocaphone.gateway.GatewayStreamingPolicy
import com.vocahq.vocaphone.gateway.GatewayUploadAudio
import com.vocahq.vocaphone.gateway.StreamingUnavailableException
import com.vocahq.vocaphone.gateway.openRecordingTransport
import com.vocahq.vocaphone.grammar.GrammarCorrector
import com.vocahq.vocaphone.local.LocalModelManager
import com.vocahq.vocaphone.local.LocalModelState
import com.vocahq.vocaphone.local.LocalTranscription
import com.vocahq.vocaphone.local.LocalIncrementalSession
import com.vocahq.vocaphone.local.SpeechActivity
import com.vocahq.vocaphone.settings.VocaPhoneSettings
import com.vocahq.vocaphone.settings.SettingsRepository
import com.vocahq.vocaphone.telemetry.Telemetry
import com.vocahq.vocaphone.telemetry.TelemetryDurationBucket
import com.vocahq.vocaphone.telemetry.TelemetryReason
import com.vocahq.vocaphone.telemetry.TelemetryStage
import com.vocahq.vocaphone.telemetry.telemetryModel
import com.vocahq.vocaphone.telemetry.telemetrySource
import com.vocahq.vocaphone.writing.PosTagger
import java.io.File
import java.util.UUID
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong
import java.util.concurrent.atomic.AtomicReference
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.async
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.collect
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.runInterruptible
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

/** Where a dictation was started from, which decides where its transcript goes. */
enum class DictationSource {
    /** The companion app's scratchpad: the transcript stays in the app. */
    COMPANION_APP,

    /**
     * The floating bubble (X builds): insert into whatever field is focused
     * at Finish, through the accessibility service.
     */
    FLOATING,

    /** The system keyboard: commit into its current InputConnection. */
    IME,
}

/**
 * Owns one dictation at a time: capture, gateway delivery, insertion, retry and
 * the state every surface renders from.
 */
class DictationController(
    private val context: Context,
    private val settings: SettingsRepository,
    private val history: HistoryRepository,
    private val diagnostics: DiagnosticLog,
    private val audioDirectory: File,
    private val localModels: LocalModelManager,
    /** "Fix grammar (English)"; null in tests, and a no-op where the build has no ONNX Runtime. */
    private val grammar: GrammarCorrector? = null,
    private val telemetry: Telemetry,
    private val cues: DictationTonePlayer,
    /** The keyboard's shipped word list, read on first use; see [isEnglishWord]. */
    private val englishWords: () -> Set<String>,
    private val usageStats: UsageStatsRepository,
    private val scope: CoroutineScope,
    /**
     * Suspends until one-time settings migration has finished.
     *
     * The retired-model migration runs in a coroutine launched from the
     * application container, while this controller is constructed
     * synchronously beside it and the keyboard can ask for a dictation as soon
     * as the process is up. Without this the first dictation after an upgrade
     * can read the pre-migration settings -- a retired model id with on-device
     * transcription still enabled -- pass the permission gate, record, and then
     * fail at `deliverLocal` on an id that is no longer in the catalog.
     *
     * Awaiting costs nothing once the migration has completed, which is every
     * launch but the first after an upgrade.
     */
    private val awaitSettingsMigration: suspend () -> Unit = {},
) {
    private val _state = MutableStateFlow(DictationState())
    private val wakeLock = DictationWakeLock(context)
    val state: StateFlow<DictationState> = _state.asStateFlow()

    /** Set by the IME while the keyboard service is connected. */
    @Volatile
    var imeInserter: TranscriptInserter? = null

    /** Set by the accessibility service while it is connected (X builds). */
    @Volatile
    var floatingInserter: TranscriptInserter? = null

    private var lastInsertion: AppliedInsertion? = null

    /** Which inserter wrote [lastInsertion]: only that one can take it back. */
    private var lastInsertionSource: DictationSource? = null

    val canUndo: Boolean get() = lastInsertion != null

    private var pipeline: Job? = null
    private var startupRepairSignal: CompletableDeferred<Unit>? = null
    private var capture: AudioCapture? = null

    /**
     * The WAV scratch file and its writer while a dictation is recording.
     * `runDictation` closes and deletes them on every path it reaches itself;
     * these references exist so a cancel that kills the pipeline before it
     * reaches that cleanup does not leave the recording behind.
     */
    private var liveWriter: DictationRecording? = null
    private var liveWavFile: File? = null

    /**
     * The in-flight session's recording and id, kept past the scratch window
     * so a recovery path can tell an orphaned file (no history record: delete)
     * from retry material (a record holds it: keep).
     */
    private var sessionWavFile: File? = null
    private var activeSessionId: UUID? = null

    /**
     * Serializes pipeline ownership: a new session assigns `pipeline` and
     * advances `generation` under it, and a recovery path checks ownership
     * and resets under it, so a dead job's cleanup cannot interpose into the
     * session that replaced it.
     */
    private val sessionLock = Any()

    @Volatile
    private var activeSource: DictationSource? = null

    @Volatile
    private var finishSignal = CompletableDeferred<Unit>()

    private val startRequests = StartRequests()

    /** A new start's id, to [start] with and to [finish] that start alone. */
    internal fun requestStart(): Long = startRequests.request()

    /** Asked for, and neither let go of nor done recording. */
    internal fun isStartOpen(id: Long): Boolean = startRequests.isOpen(id)

    @Volatile
    private var cancelRequested = false

    /**
     * True from the moment [start] claims the pipeline until the microphone
     * is open and Listening is on screen (or the attempt ends without it).
     * Only then is a second start a repeat of the first ([startStillPending]).
     * Tracked on its own rather than read from the job: a pipeline lives on
     * through transcription and History, and a start then is a new dictation.
     */
    @Volatile
    private var microphoneStarting = false

    /** The last dictation whose microphone was taken, and by what. See [explainedBy]. */
    @Volatile
    private var microphoneTaken: Pair<UUID, Throwable>? = null

    /**
     * What the keyboard offered to read around the cursor for the dictation it
     * is about to start, and when. Taken by the next keyboard [start]; see
     * [offerCursorText].
     */
    @Volatile
    private var offeredCursorText: Pair<CursorTextReader, Long>? = null

    /**
     * The keyboard is about to start a dictation in a field that may be read
     * ([com.vocahq.vocaphone.core.ImeInputPolicy.allowsContextRead]), or null
     * when it may not. Only the next start from the keyboard, within a few
     * seconds, uses it; with "Use nearby text" off it is never called.
     */
    fun offerCursorText(reader: CursorTextReader?) {
        offeredCursorText = reader?.let { it to SystemClock.elapsedRealtime() }
    }

    private fun takeCursorText(source: DictationSource): CursorTextReader? {
        val offered = offeredCursorText
        offeredCursorText = null
        if (source != DictationSource.IME || offered == null) return null
        return offered.first.takeIf { SystemClock.elapsedRealtime() - offered.second <= CURSOR_TEXT_OFFER_MS }
    }

    /**
     * The names and identifiers around the cursor ([ContextTerms]) for this
     * dictation, read and extracted off the main thread. The text itself is
     * dropped here; the terms live only as long as the dictation that asked.
     * Empty when the keyboard offered nothing, the setting is off, or the field
     * did not answer in time.
     */
    private suspend fun cursorContextTerms(
        reader: CursorTextReader?,
        configuration: VocaPhoneSettings,
    ): List<String> {
        if (reader == null || !configuration.useNearbyText) return emptyList()
        val text = withTimeoutOrNull(CURSOR_TEXT_READ_MS) {
            runInterruptible(Dispatchers.IO) {
                runCatching { reader.read(ContextTerms.MAX_CHARACTERS_EACH_SIDE) }.getOrNull()
            }
        } ?: return emptyList()
        return withContext(Dispatchers.Default) {
            ContextTerms.extract(text.before, text.after, ::isEnglishWord)
        }
    }

    /**
     * Which dictation owns [state]. `fail` finishes its history write under
     * `NonCancellable`, so a cancel — or the dictation the user starts straight
     * after one — can land while a failure is still being reported. The late
     * write then put a FAILED phase on top of a session that was recording
     * perfectly well. Every start, retry and reset takes the next generation,
     * and a write from an older one is dropped.
     */
    private val generation = AtomicInteger()

    /**
     * Starts and retries waiting behind an unwinding pipeline. The count is
     * held from queueing until their claim attempt runs, so a watcher can
     * tell "no session" from "the next one just hasn't taken the slot yet" —
     * the gap where a foreground service would otherwise stop.
     */
    private val queuedStarts = AtomicInteger()

    /**
     * Bumped on every session transition the dictation service can care
     * about: a claim, a queue add or drain, and a pipeline ending. The
     * service's observer parks on it between sessions.
     */
    internal val sessionVersion = MutableStateFlow(0L)

    private fun noteSessionChanged() {
        sessionVersion.update { it + 1 }
    }

    /**
     * True while any dictation owns or is about to own the pipeline slot:
     * running, queued behind the current one, or holding a busy phase.
     */
    internal fun sessionInFlight(): Boolean =
        pipeline?.isActive == true ||
            queuedStarts.get() > 0 ||
            _state.value.phase.isBusy

    /**
     * True while the pipeline's only remaining work is the tail of an attempt
     * that resolved without recording — e.g. following a model download — and
     * no queued session waits behind it. Read atomically under the session
     * lock so a queued claim cannot split "old repair completed" from "queue
     * drained": the queue count is held through the claim, and the claim
     * swaps the repair signal inside this same lock.
     */
    internal fun repairSettledWithoutQueue(): Boolean = synchronized(sessionLock) {
        startupRepairSignal?.isCompleted == true &&
            queuedStarts.get() == 0 &&
            pipeline?.isActive == true
    }

    /**
     * Runs [queued] once [after] finishes. The queue count is held through
     * the claim attempt — not just the wait — so [sessionInFlight] never
     * reads "idle" while a successor is between the old job's end and the
     * new session's first phase.
     */
    private fun queueSessionStart(after: Job?, queued: () -> Unit) {
        queuedStarts.incrementAndGet()
        noteSessionChanged()
        scope.launch(Dispatchers.IO) {
            try {
                after?.join()
                queued()
            } finally {
                queuedStarts.decrementAndGet()
                noteSessionChanged()
            }
        }
    }

    /**
     * How long the last completed capture ran, for the telemetry duration
     * bucket. Written once the WAV is closed and read at delivery, because the
     * writer is scoped to `runDictation` and the outcome is reported from
     * `deliver`/`fail` further down.
     */
    /**
     * Cleared on retry, because a retry re-transcribes a stored WAV without
     * recording anything: the previous live capture's length would otherwise be
     * reported as this dictation's, and after a process restart a retried
     * 90-second dictation would report `under_10s`. Null means "no duration to
     * report", and the outcome is sent without a bucket rather than with a
     * wrong one.
     */
    @Volatile
    private var lastRecordingMillis: Long? = null

    /** Last speech-source settings seen; see the collector in `init`. */
    private var repairInputs: RepairInputs? = null

    /** The history record the running pipeline is retrying, if it is a retry. */
    @Volatile
    private var retryingSessionId: String? = null

    /** Retries waiting behind a running pipeline, so a second tap is not a second retry. */
    private val queuedRetries: MutableSet<String> = java.util.concurrent.ConcurrentHashMap.newKeySet()

    init {
        scope.launch {
            state
                .map { it.phase }
                .distinctUntilChanged()
                .collect { phase ->
                    diagnostics.recordState(phase.name, activeSource?.name)
                }
        }
        // A repair state is an answer about the settings it was worked out
        // from, and nothing else ever cleared it: the keyboard mic opens the
        // app while one is showing, it does not try again. So someone who hit
        // "Voice model needed" on this phone, then switched to their gateway,
        // was still told to download a model, and every tap of the mic sent
        // them to Models. Drop the repair -- and any download it is following
        // -- once the speech source it was about has changed; the next tap
        // checks again against what is set now.
        scope.launch {
            settings.settings
                .map(::RepairInputs)
                .distinctUntilChanged()
                .collect { inputs ->
                    val stale = repairOutlived(_state.value.phase, repairInputs, inputs)
                    repairInputs = inputs
                    if (stale) {
                        pipeline?.cancel()
                        reset()
                    }
                }
        }
    }

    /**
     * Starts a dictation unless one is already running. Missing permissions or
     * gateway settings surface as a repair state rather than a failure.
     */
    internal fun start(source: DictationSource, id: Long) {
        val finish = startRequests.signal(id)
        if (finish == null) {
            // Let go of or cancelled before its turn.
            withdrawStart(source, id)
            return
        }
        val inFlight = pipeline
        if (inFlight?.isActive == true && startStillPending(
                microphoneStarting = microphoneStarting,
                finishRequested = finishSignal.isCompleted,
                repairSettled = startupRepairSignal?.isCompleted == true,
            )
        ) {
            // A second tap while the first is still opening the microphone
            // (nothing on screen has changed yet) used to queue a second
            // dictation behind this one. It is the same request: drop it.
            diagnostics.recordAction("start_ignored", source.name)
            startRequests.finish(id)
            return
        }
        if (inFlight?.isActive == true) {
            // A tap while a session is still unwinding used to be dropped
            // silently; queue it so the dictation the user asked for runs
            // once the pipeline frees the slot.
            queueSessionStart(inFlight) { start(source, id) }
            return
        }
        diagnostics.recordAction("start", source.name)
        var generation = -1
        var lostSlot = false
        synchronized(sessionLock) {
            // The slot check repeats inside the claim: starts queued behind
            // the same finishing pipeline can all see it idle before any of
            // them launches. Whoever arrives second queues behind the winner
            // rather than overwriting a session that is no longer theirs.
            if (pipeline?.isActive == true) {
                lostSlot = true
            } else {
                activeSource = source
                sessionWavFile = null
                activeSessionId = null
                val cursorText = takeCursorText(source)
                finishSignal = finish
                cancelRequested = false
                microphoneStarting = true
                val repairSignal = CompletableDeferred<Unit>()
                startupRepairSignal = repairSignal
                generation = nextGeneration()
                pipeline = scope.launch {
                noteSessionChanged()
            awaitSettingsMigration()
            // The app being dictated into may have a style of its own.
            val configuration = settings.current().forApp(targetPackage(source))
            val blocked = startupBlocker(configuration, source)
            if (blocked != null) {
                diagnostics.recordError("setup", source.name)
                microphoneStarting = false
                _state.value = blocked
                startRequests.finish(id)
                // No recording will start in this attempt. Model progress
                // keeps the pipeline alive, but needs no microphone service.
                repairSignal.complete(Unit)
                val repair = blocked.missingPermissions.singleOrNull()
                if (repair == MissingPermission.MODEL_DOWNLOADING || repair == MissingPermission.MODEL_PREPARING) {
                    val models = localModels.state.value
                    (models.pendingUse ?: models.downloading)?.let { followDownload(target = it) }
                }
                return@launch
            }
            val token = if (configuration.localTranscriptionEnabled) null else settings.token()
            runDictation(source, id, configuration, token, UUID.randomUUID(), generation, cursorText)
            }.also { job -> job.invokeOnCompletion { startRequests.finish(id) } }
            }
        }
        if (lostSlot) {
            queueSessionStart(pipeline) { start(source, id) }
            return
        }
        pipeline?.let { wakeLock.holdWhile(it, until = startupRepairSignal) }
        lastPipelineSettled(pipeline, generation)
    }

    /**
     * What stops a dictation from starting right now, as the repair state to
     * show, or null when nothing does. One place for [start] and
     * [recheckRepair], so the keyboard's re-check cannot pass a dictation
     * that `start` would then refuse.
     */
    private suspend fun startupBlocker(
        configuration: VocaPhoneSettings,
        source: DictationSource,
    ): DictationState? {
        val missing = missingPermissions(configuration, source)
        if (missing.isNotEmpty()) {
            return DictationState(phase = DictationPhase.PERMISSION_REPAIR, missingPermissions = missing)
        }
        if (!configuration.localTranscriptionEnabled && settings.token().isNullOrEmpty()) {
            return DictationState(
                phase = DictationPhase.PERMISSION_REPAIR,
                missingPermissions = setOf(MissingPermission.GATEWAY_NOT_CONFIGURED),
            )
        }
        if (!configuration.localTranscriptionEnabled) return null
        val models = localModels.state.value
        val repair = modelRepair(
            configuredId = configuration.localModelId,
            configuredPresent = !localModelUnavailable(configuration),
            models = models,
        ) ?: return null
        return DictationState(
            phase = DictationPhase.PERMISSION_REPAIR,
            missingPermissions = setOf(repair),
            modelDownloadProgress = models.progress.takeIf { repair == MissingPermission.MODEL_DOWNLOADING },
        )
    }

    /**
     * Asks again whether a showing repair still stands, without starting.
     *
     * Only a speech-source settings change used to clear a repair (see the
     * collector in `init`), and granting the microphone or notifications is
     * not one: the keyboard went on saying a permission was needed, and every
     * tap of its mic opened the app, after the permission had been granted.
     * True means nothing blocks a dictation now and the repair has been
     * cleared, so the caller can start one. False leaves the repair showing,
     * refreshed to what is missing now, so the page it sends the user to is
     * the right one.
     */
    suspend fun recheckRepair(source: DictationSource): Boolean {
        awaitSettingsMigration()
        val blocked = startupBlocker(settings.current(), source)
        synchronized(sessionLock) {
            // A model download being followed keeps the pipeline alive, and
            // that pipeline owns the repair it is showing.
            if (_state.value.phase != DictationPhase.PERMISSION_REPAIR || pipeline?.isActive == true) {
                return blocked == null
            }
            if (blocked == null) {
                diagnostics.recordAction("repair_resolved", source.name)
                reset()
            } else {
                _state.update {
                    it.copy(
                        missingPermissions = blocked.missingPermissions,
                        modelDownloadProgress = blocked.modelDownloadProgress,
                    )
                }
            }
        }
        return blocked == null
    }

    /**
     * The unwind inside a pipeline is obliged to leave the phase non-busy,
     * but nothing makes it: a crash or a hard cancel escapes with whatever
     * phase was on screen, and every later cancel then joins an already-dead
     * job and does nothing — a wedge that logs `action=cancel` forever. The
     * pipeline's own exit is the last place that can let a busy phase past,
     * so the settlement is checked here rather than trusted to every return.
     */
    private fun lastPipelineSettled(job: Job?, generation: Int) {
        if (job == null) return
        val completionCause = AtomicReference<Throwable?>()
        job.invokeOnCompletion { completionCause.set(it) }
        scope.launch(Dispatchers.IO) {
            job.join()
            // A failed job's cause is the crash the unwind never converted
            // into a state; a plain cancel leaves it null.
            settleBusyPipeline(job, generation, completionCause.get())
            noteSessionChanged()
        }
    }

    /**
     * Ends a session whose pipeline left a busy phase behind, however it
     * exited. Three recoveries happen as one operation under [sessionLock],
     * checked against the job and generation that asked: the microphone is
     * stopped (a crashed unwind can leave `AudioCapture`'s read thread
     * holding it), a recording with no history record is deleted while retry
     * material is kept, and the state is reset. Ownership and the reset are
     * deliberately one guarded block — a new dictation must never be settled
     * by the session it replaced.
     */
    private suspend fun settleBusyPipeline(job: Job?, generation: Int, cause: Throwable? = null) {
        // A bounded wait first: a NonCancellable history write outlives
        // cancellation, and the orphan check below has to read a history that
        // has finished resolving.
        if (job != null) {
            withTimeoutOrNull(SETTLE_JOIN_MILLIS) { job.join() }
        }
        val orphan = run {
            val sessionId = activeSessionId
            val wavFile = sessionWavFile
            // A live job can still be inside a NonCancellable history write:
            // its record does not exist yet and the WAV is that write's own
            // file, not an orphan. Only a settled pipeline leaves a recording
            // history will never claim.
            if (sessionId != null && wavFile != null &&
                (job == null || job.isCompleted) &&
                this@DictationController.generation.get() == generation &&
                history.find(sessionId.toString())?.audioPath == null
            ) {
                wavFile
            } else {
                null
            }
        }
        // Capture stop runs outside the lock: it can hold its monitor for
        // seconds while the read thread drains, and a new session taking the
        // lock to start must not wait behind it. While the generation still
        // matches, the capture on the field is this session's to stop.
        if (this@DictationController.generation.get() == generation) {
            runCatching { capture?.stop() }
        }
        val wavInFlight = sessionWavFile
        val wavSession = activeSessionId
        if (job != null && !job.isCompleted && wavInFlight != null && wavSession != null) {
            // The pipeline is still finishing a NonCancellable history write:
            // its record does not exist yet and the WAV is that write's own
            // file — never deleted mid-write. Sweep once the job truly ends;
            // clearing the session refs below is then safe because this
            // trailing pass owns the decision.
            scope.launch(Dispatchers.IO) {
                job.join()
                if (history.find(wavSession.toString())?.audioPath == null) {
                    wavInFlight.delete()
                }
            }
        }
        synchronized(sessionLock) {
            if (pipeline !== job ||
                this@DictationController.generation.get() != generation ||
                !_state.value.phase.isBusy
            ) {
                return
            }
            diagnostics.recordError(
                "pipeline_settled_busy",
                cause?.javaClass?.simpleName ?: activeSource?.name,
            )
            discardLiveRecording(generation)
            orphan?.delete()
            sessionWavFile = null
            activeSessionId = null
            reset()
        }
    }

    /** Exact pipeline lifetime; phase updates can be conflated before the service sees them. */
    internal val activeJob: Job? get() = pipeline

    /** Attempt-specific: unlike state, this cannot contain a prior start's repair. */
    internal val startupRepair: Deferred<Unit>? get() = startupRepairSignal

    /**
     * The ids of starts that ended before the microphone opened. Nothing on
     * screen changes for them, and the voice shortcut still has to hand back
     * to the previous keyboard.
     */
    internal val withdrawnStarts = MutableSharedFlow<Long>(extraBufferCapacity = 16)

    internal fun withdrawStart(source: DictationSource, id: Long) {
        diagnostics.recordAction("start_withdrawn", source.name)
        startRequests.finish(id)
        withdrawnStarts.tryEmit(id)
    }

    /**
     * Ends the start [id] and no other. One that has not opened the microphone
     * yet, queued ones included, is withdrawn instead of recorded.
     */
    internal fun finish(id: Long) = startRequests.finish(id)

    /** Ends whichever dictation is recording. */
    fun finish() {
        finishSignal.complete(Unit)
        diagnostics.recordTiming("finish_requested", activeSource?.name)
    }

    /** Discards the current dictation, and withdraws every start still open, whoever made it. */
    fun cancel() {
        diagnostics.recordAction("cancel", activeSource?.name)
        cancelRequested = true
        finishSignal.complete(Unit)
        startRequests.finishAll()
        val job = pipeline
        val captureToStop = capture
        val generation = this.generation.get()
        val phase = _state.value.phase
        // Set only for a dictation being recorded or transcribed: a retry's
        // recording is History's, and a cancel leaves it there.
        val cancelledId = activeSessionId.takeIf { job?.isActive == true }
        val cancelledWav = sessionWavFile
        if (phase == DictationPhase.LISTENING && job != null) {
            // The watchdog is armed before anything that can block, because
            // the teardown below runs AudioCapture.stop(), which is
            // synchronized and joins the read thread: a wedge there is exactly
            // the cancel that must not be able to strand the unwind. IO rather
            // than the controller's Default pool, so blocked pipeline work
            // cannot starve it of a thread either.
            scope.launch(Dispatchers.IO) {
                // LISTENING unwinds itself: the completed signal lets the
                // pipeline close and discard its WAV on its own thread, then
                // it resets. That unwind crosses several suspend points, so a
                // transport or writer that never answers would leave
                // "Listening" on screen with no way out. The bound is on the
                // wait, not the recovery: whatever the join leaves — a still
                // running job or an already-dead one — a busy phase this
                // session owns is ended here.
                withTimeoutOrNull(CANCEL_UNWIND_MILLIS) { job.join() }
                if (pipeline === job && _state.value.phase.isBusy) {
                    job.cancel()
                    settleBusyPipeline(job, generation)
                }
            }
        }
        // The rest of the teardown also moves off the caller's thread: cancel
        // is called from service handlers and the bubble, and none of them may
        // sit inside a blocking AudioRecord stop. A newer dictation can legally
        // have taken pipeline/capture by the time this runs, so both are read
        // into locals up front rather than re-read inside the coroutine.
        scope.launch(Dispatchers.IO) {
            // Stop a blocked upload/setup child immediately. Keep the
            // recording parent alive long enough to close and discard its
            // local WAV below.
            job?.children?.forEach { it.cancel() }
            if (phase != DictationPhase.LISTENING) job?.cancel()
            // Thrown away now rather than once the pipeline has unwound, which
            // a native decode can hold up for seconds: a process killed in
            // between would find the recording at its next start and offer a
            // dictation the user cancelled. The unwind's own deletes stay.
            if (cancelledId != null) {
                runCatching {
                    cancelledWav?.let { history.discardUnclaimedAudio(cancelledId.toString(), it) }
                }
            }
            captureToStop?.stop()
            if (phase != DictationPhase.LISTENING && job != null) {
                if (phase.isBusy) {
                    settleBusyPipeline(job, generation)
                } else {
                    // A dismissed failure or idle can still be cancelled;
                    // only the generation guard decides it is ours to clear.
                    synchronized(sessionLock) {
                        if (this@DictationController.generation.get() == generation) {
                            reset()
                        }
                    }
                }
            }
        }
    }

    /**
     * Last-resort cleanup for a pipeline that never reached its own writer
     * close and WAV delete. Two guards decide ownership before anything is
     * touched: the cancelling generation, so a stale cancel cannot close or
     * delete a fresh dictation's recording, and the live references
     * themselves — they exist only while a *recorded* session's WAV is still
     * scratch (set when the file is created, cleared the moment the writer
     * closes and custody passes to the pipeline's own delete-or-keep logic).
     * A retry's WAV is history audio, never scratch, so this is a no-op for it.
     */
    private fun discardLiveRecording(generation: Int) {
        if (this.generation.get() != generation) return
        runCatching { liveWriter?.close() }
        liveWavFile?.delete()
        liveWriter = null
        liveWavFile = null
    }

    /**
     * Re-sends audio that was preserved for a recoverable failure.
     *
     * [source] is the surface the retry was initiated from, which decides where
     * the transcript is delivered: the bubble retries a floating dictation into
     * the focused field, while a History retry keeps it in the companion app.
     */
    fun retry(sessionId: String, source: DictationSource = DictationSource.COMPANION_APP) {
        // Each tap on a Retry that gave no feedback used to queue another
        // pass over the same recording, one after the other.
        if (retryInFlight(sessionId, retryingSessionId, pipeline?.isActive == true, queuedRetries)) {
            diagnostics.recordAction("retry_ignored", source.name)
            return
        }
        val inFlight = pipeline
        if (inFlight?.isActive == true) {
            // A busy pipeline used to drop this request silently, which is
            // exactly what happens when a retry follows a cancel that is
            // still unwinding. Queue it behind that job instead.
            queueRetry(inFlight, sessionId, source)
            return
        }
        retryQueued(sessionId, source)
    }

    private fun queueRetry(after: Job?, sessionId: String, source: DictationSource) {
        queuedRetries.add(sessionId)
        queueSessionStart(after) {
            queuedRetries.remove(sessionId)
            retryQueued(sessionId, source)
        }
    }

    private fun retryQueued(sessionId: String, source: DictationSource) {
        var generation = -1
        var lostSlot = false
        synchronized(sessionLock) {
            // Same claim as start(): the busy check is repeated under the
            // lock, and a retry that loses queues behind the session that
            // won instead of being dropped.
            if (pipeline?.isActive == true) {
                lostSlot = true
            } else {
                startupRepairSignal = null
                microphoneStarting = false
                activeSource = source
                sessionWavFile = null
                activeSessionId = null
                cancelRequested = false
                retryingSessionId = sessionId
                // Nothing is recorded on this path, so the previous capture's
                // length is not this dictation's.
                lastRecordingMillis = null
                generation = nextGeneration()
                pipeline = scope.launch {
                noteSessionChanged()
            val record = history.find(sessionId) ?: return@launch
            val audio = history.audioForRetry(record)
            if (audio == null) {
                val id = UUID.fromString(sessionId)
                _state.value = _state.value.copy(
                    sessionId = id,
                    phase = DictationPhase.FAILED,
                    failure = DictationFailure(
                        "audio_expired",
                        "The recording for this dictation is no longer stored.",
                        recoverable = false,
                    ),
                )
                lingerThenIdle(id, DictationPhase.FAILED, FAILED_LINGER_MILLIS)
                return@launch
            }

            // The same two guards as `start`. A recording kept across an upgrade
            // can be retried before the retired-model migration has run, and a
            // retry against a model that is not on the phone fails again every
            // time -- recoverably, so it could be retried forever.
            awaitSettingsMigration()
            // The style the dictation was recorded in, for the gateway request
            // and every step after it alike: History retries as the companion
            // app, which would otherwise mean the global style.
            val configuration = settings.current().forRetry(record.style, targetPackage(source))
            // A recording the gateway refused for its language is retried
            // because the user has since picked another one; replaying the
            // language it was recorded with would fail the same way forever.
            val language = retryLanguage(
                recorded = record.language,
                errorCode = record.errorCode,
                configured = configuration.effectiveLanguage.wireValue,
            )
            if (localModelUnavailable(configuration)) {
                _state.value = DictationState(
                    phase = DictationPhase.PERMISSION_REPAIR,
                    missingPermissions = setOf(MissingPermission.LOCAL_MODEL_UNAVAILABLE),
                )
                return@launch
            }
            _state.value = DictationState(
                sessionId = UUID.fromString(sessionId),
                // Nothing is sent anywhere on the phone's own model, and
                // Uploading reads "Sending to your gateway".
                phase = if (configuration.localTranscriptionEnabled) {
                    DictationPhase.TRANSCRIBING
                } else {
                    DictationPhase.UPLOADING
                },
                language = configuration.effectiveLanguage,
                style = configuration.style,
            )
            if (configuration.localTranscriptionEnabled) {
                if (configuration.fixGrammar) grammar?.warm()
                val modelID = configuration.localModelId.takeIf { it.isNotEmpty() }
                modelID?.let {
                    localModels.beginUse()
                    localModels.warm(
                        it,
                        language,
                        configuration.transcriptionQuality,
                        configuration.translationTarget,
                        configuration.whisperVocabulary,
                        WordReplacements.hintTargets(configuration.replacements),
                    )
                }
                try {
                    deliverLocal(
                        sessionId = UUID.fromString(sessionId),
                        wavFile = audio,
                        language = language,
                        configuration = configuration,
                        source = source,
                        generation = generation,
                        // History's recording: a cancelled retry leaves it
                        // there for the next one.
                        ownsAudio = false,
                    )
                } finally {
                    if (modelID != null) {
                        localModels.endUse(configuration.modelIdleTimeout.delayMs)
                    }
                }
            } else {
                val token = settings.token() ?: return@launch
                deliverBatch(
                    client = gatewayClient(configuration.gatewayUrl, token),
                    sessionId = UUID.fromString(sessionId),
                    wavFile = audio,
                    language = language,
                    style = record.style,
                    configuration = configuration,
                    source = source,
                    generation = generation,
                )
            }
            }
            }
        }
        if (lostSlot) {
            queueRetry(pipeline, sessionId, source)
            return
        }
        val retryJob = pipeline
        retryJob?.let { wakeLock.holdWhile(it) }
        retryJob?.invokeOnCompletion {
            synchronized(sessionLock) {
                if (pipeline === retryJob) retryingSessionId = null
            }
        }
        lastPipelineSettled(pipeline, generation)
    }

    /**
     * Dismisses a finished result (Inserted, Saved, a failure) back to idle.
     *
     * While a pipeline is still running, only the screen is cleared: its
     * generation is left alone. A reset there retired the generation a
     * starting dictation was about to own (its phase not busy yet, so the
     * screen still showed the last result). That dictation then recorded and
     * transcribed with nothing allowed to end it: its failure, its too-short
     * discard and the settle-busy recovery all check the generation, so the
     * screen stayed on "Transcribing" until the user cancelled (#169). A
     * second tap on the mic while the first was still opening it was enough.
     * A result the app consumes while its pipeline is still saving it to
     * History is cleared the same way, so it is not offered again.
     */
    fun clearTransient() {
        when (
            transientClear(
                phaseBusy = _state.value.phase.isBusy,
                pipelineActive = pipeline?.isActive == true,
                repairSettled = startupRepairSignal?.isCompleted == true,
            )
        ) {
            TransientClear.KEEP -> Unit
            TransientClear.SCREEN_ONLY -> _state.update { if (it.phase.isBusy) it else DictationState() }
            TransientClear.RESET -> reset()
        }
    }

    /**
     * The keyboard committed the saved transcript after the user tapped
     * Insert. History learns where it went before the bar clears; otherwise
     * the record kept saying it was never typed into an app.
     */
    fun savedTranscriptInserted(targetPackage: String?) {
        val state = _state.value
        if (state.phase != DictationPhase.READY_TO_INSERT) return
        state.sessionId?.let { sessionId ->
            scope.launch(Dispatchers.IO) {
                history.recordInserted(sessionId.toString(), targetPackage)
            }
        }
        clearTransient()
    }

    /**
     * The microphone foreground service could not be started, so [start] was
     * never reached and nothing was recorded. Without this the tap simply did
     * nothing: the keyboard kept saying it was ready and the user was left to
     * guess. Shown as an ordinary failure that clears itself like any other,
     * and nothing goes to history because there is no audio to retry.
     */
    fun microphoneServiceRefused(source: DictationSource) {
        diagnostics.recordError(MicrophoneForegroundPromote.ERROR_CATEGORY, source.name)
        val sessionId = UUID.randomUUID()
        synchronized(sessionLock) {
            // A session that did get going owns the state; do not paint a
            // failure over it.
            val failed = MicrophoneForegroundPromote.refusedState(
                current = _state.value,
                sessionId = sessionId,
                pipelineActive = pipeline?.isActive == true,
            ) ?: return
            nextGeneration()
            _state.value = failed
        }
        lingerThenIdle(sessionId, DictationPhase.FAILED, FAILED_LINGER_MILLIS)
    }

    /**
     * The app a dictation from [source] is going into, for its per-app writing
     * style ([VocaPhoneSettings.forApp]). None for the companion app's own
     * scratchpad, which always uses the global style.
     */
    private fun targetPackage(source: DictationSource): String? = when (source) {
        DictationSource.IME -> imeInserter?.currentTargetPackage()
        DictationSource.FLOATING -> floatingInserter?.currentTargetPackage()
        DictationSource.COMPANION_APP -> null
    }

    /** Removes the last insertion when the exact text is still where it was put. */
    suspend fun undoLast(): Boolean {
        val insertion = lastInsertion ?: return false
        val inserter = if (lastInsertionSource == DictationSource.IME) imeInserter else floatingInserter
        val removed = inserter?.undo(insertion) ?: false
        if (removed) lastInsertion = null
        return removed
    }

    fun missingPermissions(
        configuration: VocaPhoneSettings,
        source: DictationSource = activeSource ?: DictationSource.COMPANION_APP,
    ): Set<MissingPermission> = buildSet {
        if (!hasPermission(Manifest.permission.RECORD_AUDIO)) add(MissingPermission.MICROPHONE)
        if (!hasPermission(Manifest.permission.POST_NOTIFICATIONS)) add(MissingPermission.NOTIFICATIONS)
        if (BuildConfig.FLOATING_INPUT && source == DictationSource.FLOATING) {
            if (!android.provider.Settings.canDrawOverlays(context)) add(MissingPermission.OVERLAY)
            if (!context.isAccessibilityServiceEnabled()) add(MissingPermission.ACCESSIBILITY)
        }
        if (!configuration.isConfigured && !configuration.localTranscriptionEnabled) {
            add(MissingPermission.GATEWAY_NOT_CONFIGURED)
        }
    }

    private fun localModelUnavailable(configuration: VocaPhoneSettings): Boolean =
        configuration.localModelMissing ||
            (configuration.localTranscriptionEnabled &&
                !localModels.modelFilesPresent(configuration.localModelId))

    private fun hasPermission(permission: String) =
        ContextCompat.checkSelfPermission(context, permission) == PackageManager.PERMISSION_GRANTED

    // ------------------------------------------------------------- pipeline

    // `start` refuses to reach here until RECORD_AUDIO has been granted.
    @SuppressLint("MissingPermission")
    private suspend fun runDictation(
        source: DictationSource,
        startId: Long,
        configuration: VocaPhoneSettings,
        token: String?,
        sessionId: UUID,
        generation: Int,
        cursorText: CursorTextReader? = null,
    ) {
        audioDirectory.mkdirs()
        // Read while the user talks, not after they press Finish.
        scope.launch { englishWords() }
        val wavFile = File(audioDirectory, "$sessionId.wav")
        liveWavFile = wavFile
        // The pair stays set past the scratch window: a settled-busy recovery
        // uses it to tell a cancelled orphan (delete) from audio history is
        // holding for retry (keep).
        sessionWavFile = wavFile
        activeSessionId = sessionId
        val client = token?.let { gatewayClient(configuration.gatewayUrl, it) }
        val sessionFinishSignal = finishSignal
        val frames = Channel<CapturedFrame>(capacity = FILE_FRAME_BUFFER_CAPACITY)
        val selectedLocalModelID = configuration.localModelId.takeIf { it.isNotEmpty() }
        if (configuration.localTranscriptionEnabled) {
            // A few hundred milliseconds of tokenizer and session, loaded
            // while the user is still talking rather than after.
            if (configuration.fixGrammar) grammar?.warm()
            selectedLocalModelID?.let { modelID ->
                localModels.beginUse()
                // Load weights while the mic is already capturing. Whisper used
                // to wait until Finish, so the first dictation after a cold
                // start spent seconds on "Transcribing" before the decoder ran.
                localModels.warm(
                    modelID,
                    configuration.effectiveLanguage.wireValue,
                    configuration.transcriptionQuality,
                    configuration.translationTarget,
                    configuration.whisperVocabulary,
                    WordReplacements.hintTargets(configuration.replacements),
                )
            }
        }
        var streamPump: Job? = null
        val streamReference = AtomicReference<GatewayRecordingTransport?>()
        var openedCapture: AudioCapture? = null
        // Until listening starts nothing else drops what was set up for it.
        var abandonStart: (() -> Unit)? = null
        try {
        // Read beside the microphone starting, never ahead of it; whatever
        // needs the terms waits for them there. A child of this dictation and
        // held by nothing else, so they end with it.
        val contextTermsRead = CoroutineScope(currentCoroutineContext()).async {
            try {
                cursorContextTerms(cursorText, configuration)
            } catch (error: CancellationException) {
                throw error
            } catch (_: Throwable) {
                // Hints are optional; a dictation never fails for want of them.
                emptyList()
            }
        }
        val incrementalSession = if (configuration.localTranscriptionEnabled) {
            selectedLocalModelID?.let { modelID ->
                localModels.startIncrementalSession(
                    modelID = modelID,
                    language = configuration.effectiveLanguage.wireValue,
                    scope = scope,
                    quality = configuration.transcriptionQuality,
                    translateTo = configuration.translationTarget,
                    vocabulary = configuration.whisperVocabulary,
                    replacementTargets = WordReplacements.hintTargets(configuration.replacements),
                    contextTerms = { contextTermsRead.await() },
                    transcribeWhileRecording = configuration.transcribeWhileRecording,
                )
            }
        } else {
            null
        }
        val incrementalReference = AtomicReference<LocalIncrementalSession?>(incrementalSession)
        val incrementalFallback = AtomicBoolean(false)
        if (incrementalSession != null) {
            diagnostics.recordTiming("local_incremental_started", source.name)
        }
        val gatewayAudio = GatewayStreamingPolicy.shouldSendGatewayAudio(
            localTranscriptionEnabled = configuration.localTranscriptionEnabled,
            gatewayConfigured = client != null,
        )
        val shouldAttemptStreaming = gatewayAudio && GatewayStreamingPolicy.shouldAttemptStreaming(
            supported = configuration.lastStreamingSupported,
            checkedAtMillis = configuration.lastEngineCheckedAtMillis,
        )
        val streamFrames = if (gatewayAudio) {
            Channel<ShortArray>(capacity = STREAM_FRAME_BUFFER_CAPACITY)
        } else {
            null
        }
        val recording = DictationRecording(
            onIncomplete = { incrementalReference.get()?.becomeOnlyCopy() },
        ) { WavWriter(wavFile) }
        liveWriter = recording
        abandonStart = {
            incrementalReference.getAndSet(null)?.cancel()
            frames.close()
            streamFrames?.close()
            runCatching { recording.close() }
            wavFile.delete()
        }
        val captureError = AtomicReference<Throwable?>()
        val streamAcceptingFrames = AtomicBoolean(streamFrames != null)
        val droppedStreamFrames = AtomicInteger()
        val batchFallbackRecorded = AtomicBoolean()
        val cueQuietAt = AtomicLong(0L)
        val cueOverlapSamples = AtomicInteger()
        val cuePlayed = AtomicBoolean(false)
        val heardBeforeListening = AtomicInteger()
        fun recordBatchFallback() {
            if (batchFallbackRecorded.compareAndSet(false, true)) {
                diagnostics.recordTiming("batch_fallback", source.name)
            }
        }

        /** Whether a model or a gateway still has every frame, should the file not. */
        fun anotherCopyKept(): Boolean =
            incrementalReference.get()?.becomeOnlyCopy() == true || streamAcceptingFrames.get()

        val recorder = AudioCapture(
            context = context,
            preference = configuration.microphone,
            onFrame = { samples, count ->
                // Captured speech is authoritative. The old cue gate threw away
                // every frame under the start tone, including the first word
                // when a user quite reasonably began speaking on that tone.
                // A recognizer can ignore a short non-speech cue; it cannot
                // reconstruct microphone samples the app deleted.
                val frame = samples.copyOf(count)
                val underCue = SystemClock.elapsedRealtime() <= cueQuietAt.get()
                if (underCue) {
                    cueOverlapSamples.addAndGet(count)
                }
                if (microphoneStarting && couldBeSpeech(frame)) {
                    heardBeforeListening.addAndGet(count)
                }
                // A closed channel is only a frame arriving after the capture
                // was stopped.
                val sent = frames.trySend(CapturedFrame(frame, afterLoss = recording.framesLost))
                if (sent.isFailure && !sent.isClosed) recording.lose(frame)
                // The WAV keeps the cue for the authoritative path; each
                // latency candidate decides what its model hears of it.
                incrementalReference.get()?.let { session ->
                    if (!session.offer(frame, underCue) && incrementalReference.compareAndSet(session, null)) {
                        incrementalFallback.set(true)
                        session.cancel()
                    }
                }
                if (streamAcceptingFrames.get() &&
                    streamFrames?.trySend(frame)?.isFailure == true
                ) {
                    droppedStreamFrames.incrementAndGet()
                    streamAcceptingFrames.set(false)
                    streamFrames.cancel()
                }
                // Not while stopping, when the streams have been told to end.
                if (!sessionFinishSignal.isCompleted && recording.nothingKeepsIt(::anotherCopyKept)) {
                    sessionFinishSignal.complete(Unit)
                }
            },
            onError = { error ->
                captureError.compareAndSet(null, error)
                sessionFinishSignal.complete(Unit)
            },
        )
        capture = recorder
        openedCapture = recorder
        // The cue still overlaps AudioRecord warm-up so it adds little startup
        // latency, but captured frames are retained. Waiting only controls the
        // listening state and haptic; it no longer controls audio ownership.
        val cueStartedAt = SystemClock.elapsedRealtime()
        cueQuietAt.set(cues.startCue(configuration.dictationTone))
        cuePlayed.set(cueQuietAt.get() > cueStartedAt)
        // The cue may have been waited for: a dictation cancelled, or let go
        // of, meanwhile must not open the microphone. The flag is up before
        // the job is.
        fun withdrawn() = startWithdrawn(cancelRequested, finishRequested = sessionFinishSignal.isCompleted)
        val microphoneOpen = !withdrawn() && recorder.start(stillWanted = { !withdrawn() })
        // Not opened and no error to show: let go of, before or between tries.
        if (!microphoneOpen && captureError.get() == null) {
            withdrawStart(source, startId)
            throw CancellationException("Withdrawn before the microphone opened.")
        }
        currentCoroutineContext().ensureActive()
        // Whatever the warm-up did not already cover.
        if (microphoneOpen) {
            delay(CueTiming.waitMillis(cueQuietAt.get(), SystemClock.elapsedRealtime()))
            recorder.stillHeard()
        }
        // The microphone can also be taken while the cue sounds. Told now, the
        // user has not started a sentence that nothing is recording. One begun
        // over the cue is transcribed, as when the microphone is lost later.
        val takenAtStart = captureError.get()?.takeIf(::lostToAnotherApp)
        val keepsStart = microphoneOpen && worthTranscribing(heardBeforeListening.get())
        if (!microphoneOpen || (takenAtStart != null && !keepsStart)) {
            recorder.stop()
            // This session is over; a tap on the mic from here is a new one.
            microphoneStarting = false
            sessionFinishSignal.complete(Unit)
            announceStopped(configuration.dictationTone)
            incrementalReference.getAndSet(null)?.cancel()
            frames.close()
            streamFrames?.close()
            recording.close()
            wavFile.delete()
            // Nothing was captured, so there is nothing for Retry to re-send.
            // The user's next step is to start again, not to resend silence.
            fail(
                sessionId,
                GatewayException(
                    captureFailureCode(
                        captureError.get(),
                        otherwise = if (recorder.opened) "audio_interrupted" else "microphone_unavailable",
                    ),
                    captureError.get()?.message ?: "The microphone is not available right now.",
                    recoverable = false,
                ),
                wavFile = null,
                configuration = configuration,
                generation = generation,
            )
            return
        }

        // The haptic goes here rather than with the cue because it is the
        // "speak now" signal, and now is when speaking starts being recorded.
        if (takenAtStart == null) cues.haptic()
        val cueAnalysisStartSample = CueTiming.conditioningStartSample(
            cueOverlapSamples = cueOverlapSamples.get(),
            frameSamples = CaptureFormat.SAMPLE_RATE / 10,
            cuePlayed = cuePlayed.get(),
        )

        val captureStartedAt = SystemClock.elapsedRealtime()
        abandonStart = null
        microphoneStarting = false
        _state.value = DictationState(
            sessionId = sessionId,
            // Already over when the microphone is gone: neither Listening nor
            // Finishing, which both offer to finish a recording.
            phase = if (takenAtStart == null) DictationPhase.LISTENING else DictationPhase.TRANSCRIBING,
            language = configuration.effectiveLanguage,
            style = configuration.style,
            startedAtElapsedMillis = captureStartedAt,
        )

        // Frames are drained off the capture thread: file writes and socket sends
        // must never stall the AudioRecord read loop.
        val heardSomething = AtomicBoolean(false)
        val pauseDetector = if (configuration.stopAfterPause) PauseDetector() else null
        val drain = scope.launch(Dispatchers.IO) {
            for ((frame, afterLoss) in frames) {
                recording.append(frame, afterLoss)
                // Only until the first real sample arrives: past that the
                // recording is known to contain audio and the scan is waste.
                if (!heardSomething.get() &&
                    SilentCapture.heardSomething(PcmConversion.peak(frame, frame.size))
                ) {
                    heardSomething.set(true)
                }
                val level = PcmConversion.level(frame, frame.size)
                // Stop after a pause: the same finish a tap on Stop sends.
                // `finish` completes a signal, so a second call is harmless.
                if (pauseDetector?.observe(level, frame.size.toDouble() / CaptureFormat.SAMPLE_RATE) == true &&
                    _state.value.phase == DictationPhase.LISTENING
                ) {
                    diagnostics.recordAction("stop_after_pause", source.name)
                    finish()
                }
                _state.update { current ->
                    if (current.phase != DictationPhase.LISTENING) {
                        current
                    } else {
                        current.copy(
                            level = level,
                            recordedMillis = recording.capturedMillis,
                            partialTranscript = streamReference.get()?.latestPartial()
                                ?: current.partialTranscript,
                            inputRouteLabel = recorder.currentRouteLabel() ?: current.inputRouteLabel,
                        )
                    }
                }
            }
        }

        streamPump = streamFrames?.let { channel ->
            // A child of this dictation, not the service's long-lived scope:
            // cancelling finalization must close the active HTTP/socket call.
            CoroutineScope(currentCoroutineContext()).launch(Dispatchers.IO) {
                var candidate: GatewayRecordingTransport? = null
                var ready = false
                try {
                    diagnostics.recordTiming("stream_handshake_started", source.name)
                    val opened = client!!.openRecordingTransport(
                        sessionId = sessionId,
                        language = configuration.effectiveLanguage.wireValue,
                        style = configuration.style.wireValue,
                        sampleRate = CaptureFormat.SAMPLE_RATE,
                        attemptStreaming = shouldAttemptStreaming,
                        onUploadFinished = { markGatewayTranscribing(sessionId, source, generation) },
                    )
                    candidate = opened
                    if (!currentCoroutineContext().isActive ||
                        this@DictationController.generation.get() != generation
                    ) return@launch
                    ready = true
                    streamReference.set(opened)
                    diagnostics.recordTiming(if (opened.incremental) "stream_ready" else "upload_started", source.name)
                    _state.update {
                        if (it.sessionId == sessionId) it.copy(streaming = opened.incremental) else it
                    }

                    for (frame in channel) {
                        if (!opened.sendFrames(frame)) {
                            ready = false
                            droppedStreamFrames.incrementAndGet()
                            streamAcceptingFrames.set(false)
                            break
                        }
                    }
                } catch (error: CancellationException) {
                    ready = false
                    throw error
                } catch (_: Exception) {
                    ready = false
                    streamAcceptingFrames.set(false)
                    channel.cancel()
                    recordBatchFallback()
                } finally {
                    if (!ready || !currentCoroutineContext().isActive) {
                        candidate?.cancel()
                        streamReference.compareAndSet(candidate, null)
                    }
                }
            }
        }
        if (gatewayAudio && streamFrames == null) recordBatchFallback()

        awaitFinish(
            sessionFinishSignal,
            RecordingLimit.effectiveMillis(
                choice = configuration.maximumRecordingLength,
                onDevice = configuration.localTranscriptionEnabled,
                gatewayReportedSeconds = configuration.gatewayMaximumDurationSeconds,
            ),
        )
        // Capture is over however it ended, the length limit included, which
        // returns without anyone having asked to finish.
        sessionFinishSignal.complete(Unit)
        recorder.stop()
        announceStopped(configuration.dictationTone)
        diagnostics.recordTiming("capture_stopped", source.name)
        capture = null
        frames.close()
        streamAcceptingFrames.set(false)
        streamFrames?.close()
        drain.join()
        recording.close()
        // Past this point the file is never scratch again: every remaining
        // path either deletes it itself or hands it to history for retry, so
        // the discard-on-cancel references stop tracking it here.
        liveWriter = null
        liveWavFile = null
        lastRecordingMillis = recording.capturedMillis

        var stream = streamReference.get()
        if (stream == null) {
            streamPump?.cancel()
            streamPump?.join()
            recordBatchFallback()
        } else {
            streamPump?.join()
            stream = streamReference.get()
        }

        if (cancelRequested) {
            incrementalReference.getAndSet(null)?.cancel()
            stream?.cancel()
            wavFile.delete()
            reset()
            return
        }

        captureError.get()?.let { error ->
            diagnostics.recordError(audioErrorCategory(error), source.name)
            if (lostToAnotherApp(error)) microphoneTaken = sessionId to error
            // Another app taking the microphone does not invalidate the audio
            // recorded before it did. A sentence the user already finished
            // saying is transcribed rather than thrown away; only a capture
            // that produced nothing usable is reported as a failure.
            val salvageable = error is MicrophoneInterruptedException &&
                heardSomething.get() &&
                recording.capturedMillis >= UsableRecording.MINIMUM_MILLIS
            if (!salvageable) {
                incrementalReference.getAndSet(null)?.cancel()
                stream?.cancel()
                wavFile.delete()
                fail(
                    sessionId,
                    GatewayException(
                        captureFailureCode(error, otherwise = "audio_interrupted"),
                        error.message ?: "Microphone access was interrupted. Try again.",
                        recoverable = false,
                    ),
                    wavFile = null,
                    configuration = configuration,
                    generation = generation,
                )
                return
            }
        }

        if (takenAtStart == null) _state.update { it.copy(phase = DictationPhase.FINALIZING, level = 0f) }

        /** Never throws: a file that cannot be read just now is kept, not deleted. */
        fun savedPart(): File? =
            wavFile.takeIf { runCatching { UsableRecording.isWorthKeeping(it) }.getOrDefault(true) }

        /**
         * Where the file is all there is and holds only the start of what was
         * said, the user is told, and Retry is theirs to press, rather than
         * handed half a dictation as if it were the whole.
         */
        suspend fun failIncomplete() {
            val kept = savedPart()
            if (kept == null) wavFile.delete()
            fail(
                sessionId,
                incompleteRecording(partSaved = kept != null),
                wavFile = kept,
                configuration = configuration,
                generation = generation,
            )
        }
        if (recording.incomplete) diagnostics.recordError("audio_file_incomplete", source.name)

        // Before the length and silence tests: storage ended this capture, in
        // its first moments perhaps, and not a tap or another app.
        val streamedWhole = stream != null && droppedStreamFrames.get() == 0
        if (recording.nothingKeepsIt { streamedWhole || incrementalReference.get()?.becomeOnlyCopy() == true }) {
            incrementalReference.getAndSet(null)?.cancel()
            stream?.cancel()
            failIncomplete()
            return
        }

        if (recording.capturedMillis < UsableRecording.MINIMUM_MILLIS) {
            incrementalReference.getAndSet(null)?.cancel()
            stream?.cancel()
            wavFile.delete()
            // A tap that captured nothing is not a failure the user has to
            // dismiss. The next mic tap should start a fresh dictation.
            if (this.generation.get() == generation) reset()
            return
        }

        // A recording of exact digital zeros is what Android gives an app whose
        // microphone another app holds. Transcribing it would spend the wait to
        // report an empty transcript, which says nothing the user can act on.
        if (!heardSomething.get()) {
            incrementalReference.getAndSet(null)?.cancel()
            stream?.cancel()
            wavFile.delete()
            fail(
                sessionId,
                GatewayException(
                    "microphone_silenced",
                    "Another app was using the microphone, so VocaPhone recorded silence. " +
                        "Stop that recording and try again.",
                    recoverable = false,
                ),
                wavFile = null,
                configuration = configuration,
                generation = generation,
            )
            return
        }

        if (configuration.localTranscriptionEnabled) {
            val session = incrementalReference.getAndSet(null)
            var preparedTranscript: LocalTranscription? = null
            // What the speech detector heard, for the hallucination guard. A
            // fact about the recording, so it holds for the WAV decode too.
            var speech = HallucinationGuard.Speech.UNCHECKED
            var timingRecorded = false
            if (session != null) {
                _state.update { it.copy(phase = DictationPhase.TRANSCRIBING, streaming = false) }
                diagnostics.recordTiming("local_transcription_started", source.name)
                timingRecorded = true
                // Finishing can still be loading the model the session was
                // started against -- a large one, or one an accuracy change
                // made rebuild -- and that wait deserves the same explanation
                // the whole-file decode gives it.
                val progress = showLocalProgress()
                try {
                    val incremental = session.finish()
                    speech = incremental.speech
                    if (incremental.isSafe || (recording.incomplete && incremental.standsInForRecording)) {
                        preparedTranscript = incremental.transcription
                        diagnostics.recordTiming("local_incremental_ready", source.name)
                        if (incremental.reusedEarlyDecode) {
                            diagnostics.recordTiming("local_early_decode_reused", source.name)
                        }
                        if (incremental.trimmedMillis > 0) {
                            diagnostics.recordTiming("local_trailing_pause_trimmed", source.name)
                        }
                    } else {
                        if (incremental.droppedAudibleChunk) {
                            diagnostics.recordTiming("local_incremental_dropped_chunk", source.name)
                        }
                        if (incremental.conditioningChanged) {
                            diagnostics.recordTiming("local_incremental_unstable_gain", source.name)
                        }
                        incrementalFallback.set(true)
                    }
                } catch (error: CancellationException) {
                    throw error
                } catch (_: Throwable) {
                    incrementalFallback.set(true)
                } finally {
                    progress.cancel()
                }
            }
            if (incrementalSession != null && incrementalFallback.get()) {
                diagnostics.recordTiming("local_incremental_fallback", source.name)
            }
            if (recording.incomplete && preparedTranscript == null) {
                failIncomplete()
                return
            }
            deliverLocal(
                sessionId = sessionId,
                wavFile = wavFile,
                language = configuration.effectiveLanguage.wireValue,
                configuration = configuration,
                source = source,
                generation = generation,
                conditioningStartSample = cueAnalysisStartSample,
                preparedTranscript = preparedTranscript,
                transcriptionTimingRecorded = timingRecorded,
                contextTerms = contextTermsRead.await(),
                speech = speech,
            )
            return
        }

        if (stream != null && streamedWhole) {
            _state.update { it.copy(phase = DictationPhase.TRANSCRIBING) }
            val transcript = try {
                if (!stream.incremental) {
                    _state.update { it.copy(phase = DictationPhase.UPLOADING) }
                    stream.finishUpload()
                }
                if (stream.incremental) diagnostics.recordTiming("transcription_started", source.name)
                stream.finish()
            } catch (error: CancellationException) {
                throw error
            } catch (_: StreamingUnavailableException) {
                recordBatchFallback()
                null
            } catch (error: GatewayException) {
                if (stream.incremental && !error.recoverable) {
                    // A batch fallback would be refused the same way. A token
                    // or language the user can fix keeps its recording for
                    // Retry; anything else has no use for it.
                    val kept = when {
                        !error.retainsAudio -> null
                        recording.incomplete -> savedPart()
                        else -> wavFile
                    }
                    if (kept == null) wavFile.delete()
                    fail(
                        sessionId,
                        if (recording.incomplete && error.retainsAudio) {
                            error.notingIncompleteRecording(partSaved = kept != null)
                        } else {
                            error
                        },
                        wavFile = kept,
                        configuration = configuration,
                        generation = generation,
                    )
                    return
                }
                recordBatchFallback()
                null
            } catch (_: Exception) {
                recordBatchFallback()
                null
            }
            // The gateway has already applied the requested writing style to
            // streamed output. Local inference is styled in deliverLocal below;
            // applying it here would style gateway text twice. It has not
            // repaired anything, though — that stage only exists on the phone.
            val cleaned = DictatedTranscript.finished(
                transcript,
                style = configuration.style,
                // Only repair reads this on a gateway route — the style is
                // already applied — but a German transcript keeps its "um"
                // only if this stage is told the language.
                language = configuration.effectiveLanguage.wireValue,
                styledUpstream = true,
                repairSpeech = configuration.repairSpeech,
                pauseStopRepair = configuration.pauseStopRepair,
                posTagger = ::dictationTagger,
                spokenPunctuation = configuration.spokenPunctuation,
                spokenLists = configuration.spokenLists,
                numbersAsDigits = configuration.numbersAsDigits,
                smallNumbersAsWords = configuration.smallNumbersAsWords,
                spokenEmoji = configuration.spokenEmoji,
                chineseScript = configuration.chineseScript,
                serbianLatin = configuration.serbianLatin,
                snippets = configuration.snippets,
                vocabulary = CustomVocabulary.terms(configuration.whisperVocabulary),
                replacements = configuration.replacements,
                isDictionaryWord = ::isEnglishWord,
                // Spelling on this phone only: the terms are never sent.
                contextTerms = contextTermsRead.await(),
            )
            if (transcript != null && cleaned.isEmpty()) {
                wavFile.delete()
                fail(sessionId, GatewayException.emptyTranscript(), null, configuration, generation)
                return
            }
            if (cleaned.isNotEmpty()) {
                wavFile.delete()
                deliver(cleaned, sessionId, configuration, source, generation)
                return
            }
            // The stream failed after audio was captured; the complete WAV on disk
            // is exactly what the batch endpoints need.
            stream.cancel()
        } else {
            stream?.cancel()
            recordBatchFallback()
        }

        if (recording.incomplete) {
            failIncomplete()
            return
        }
        deliverBatch(
            checkNotNull(client),
            sessionId,
            wavFile,
            configuration.effectiveLanguage.wireValue,
            configuration.style.wireValue,
            configuration,
            source,
            generation,
            contextTermsRead.await(),
        )
        } finally {
            microphoneStarting = false
            // Every exit stops the microphone, not only the ones that reach
            // Finish: a pipeline cancelled while listening (a settings change,
            // a cancel whose generation was already retired) used to leave
            // the capture running, and with a Bluetooth microphone the
            // headset stayed in call mode, which is what broke playback until
            // a reboot (#306). `stop` is idempotent, and releases the
            // communication route and audio focus.
            openedCapture?.let { opened ->
                runCatching { opened.stop() }
                if (capture === opened) capture = null
            }
            abandonStart?.let { runCatching(it) }
            // Cancelled before the writer was closed above: the file is still
            // scratch, and left on disk it would come back as an interrupted
            // dictation at the next start.
            if (!currentCoroutineContext().isActive) {
                synchronized(sessionLock) {
                    if (liveWavFile === wavFile) {
                        runCatching { liveWriter?.close() }
                        liveWriter = null
                        liveWavFile = null
                        wavFile.delete()
                    }
                }
            }
            streamPump?.cancel()
            streamReference.getAndSet(null)?.cancel()
            if (configuration.localTranscriptionEnabled && selectedLocalModelID != null) {
                localModels.endUse(settings.current().modelIdleTimeout.delayMs)
            }
        }
    }

    private fun gatewayClient(url: String, token: String) = GatewayClient(
        url, token,
        uploadPreparer = { GatewayUploadAudio.prepare(it, File(context.cacheDir, "gateway-uploads")) },
    )

    /**
     * Recording follows the user across apps until they press Finish, stopping
     * at [limitMillis] rather than recording forever, and warning a minute
     * before that when the limit is long enough for a warning to help.
     */
    private suspend fun awaitFinish(signal: CompletableDeferred<Unit>, limitMillis: Long) {
        val startedAt = _state.value.startedAtElapsedMillis
        val warningAt = RecordingLimit.warningAtMillis(limitMillis)
        if (warningAt != null) {
            if (awaitSignalUntil(signal, startedAt + warningAt)) return
            _state.update { it.copy(approachingLimit = true) }
        }
        awaitSignalUntil(signal, startedAt + limitMillis)
    }

    private suspend fun awaitSignalUntil(
        signal: CompletableDeferred<Unit>,
        deadlineElapsedMillis: Long,
    ): Boolean {
        if (signal.isCompleted) return true
        val remaining = deadlineElapsedMillis - SystemClock.elapsedRealtime()
        if (remaining <= 0) return signal.isCompleted
        return withTimeoutOrNull(remaining) {
            signal.await()
            true
        } ?: false
    }

    private fun markGatewayTranscribing(sessionId: UUID, source: DictationSource, generation: Int) {
        while (this.generation.get() == generation) {
            val current = _state.value
            if (current.sessionId != sessionId || current.phase != DictationPhase.UPLOADING) return
            if (_state.compareAndSet(current, current.copy(phase = DictationPhase.TRANSCRIBING))) {
                diagnostics.recordTiming("upload_completed", source.name)
                diagnostics.recordTiming("transcription_started", source.name)
                return
            }
        }
    }

    private suspend fun deliverBatch(
        client: GatewayClient,
        sessionId: UUID,
        wavFile: File,
        language: String,
        style: String,
        configuration: VocaPhoneSettings,
        source: DictationSource,
        generation: Int,
        contextTerms: List<String> = emptyList(),
    ) {
        val finished = attemptGatewayTranscription(
            attempt = {
                _state.update { it.copy(phase = DictationPhase.UPLOADING) }
                client.createSession(sessionId, language, style)
                diagnostics.recordTiming("upload_started", source.name)
                val uploaded = client.uploadAudio(sessionId, wavFile, finishOnUpload = true,
                    onUploadFinished = { markGatewayTranscribing(sessionId, source, generation) })
                val session = client.finishUploaded(sessionId, uploaded)
                // Marker-only output means the model heard nothing worth writing.
                val transcript = DictatedTranscript.finished(
                    session.transcript,
                    style = configuration.style,
                    language = configuration.effectiveLanguage.wireValue,
                    styledUpstream = true,
                    repairSpeech = configuration.repairSpeech,
                    pauseStopRepair = configuration.pauseStopRepair,
                    posTagger = ::dictationTagger,
                    spokenPunctuation = configuration.spokenPunctuation,
                    spokenLists = configuration.spokenLists,
                    numbersAsDigits = configuration.numbersAsDigits,
                    smallNumbersAsWords = configuration.smallNumbersAsWords,
                    spokenEmoji = configuration.spokenEmoji,
                    chineseScript = configuration.chineseScript,
                    serbianLatin = configuration.serbianLatin,
                    snippets = configuration.snippets,
                    vocabulary = CustomVocabulary.terms(configuration.whisperVocabulary),
                    replacements = configuration.replacements,
                    isDictionaryWord = ::isEnglishWord,
                    // Spelling on this phone only: the terms are never sent.
                    contextTerms = contextTerms,
                )
                if (transcript.isEmpty()) {
                    throw GatewayException(
                        session.errorCode ?: "empty_transcript",
                        "Nothing was transcribed. Try dictating again.",
                        recoverable = false,
                    )
                }
                transcript
            },
            onFailure = { error -> fail(sessionId, error, wavFile, configuration, generation) },
        ) ?: return
        wavFile.delete()
        deliver(finished, sessionId, configuration, source, generation)
    }

    private suspend fun deliverLocal(
        sessionId: UUID,
        wavFile: File,
        language: String,
        configuration: VocaPhoneSettings,
        source: DictationSource,
        generation: Int,
        conditioningStartSample: Int = 0,
        preparedTranscript: LocalTranscription? = null,
        transcriptionTimingRecorded: Boolean = false,
        ownsAudio: Boolean = true,
        contextTerms: List<String> = emptyList(),
        speech: HallucinationGuard.Speech = HallucinationGuard.Speech.UNCHECKED,
    ) {
        val preparingJob = showLocalProgress()
        try {
            attemptLocalTranscription(
                wavFile = wavFile,
                ownsAudio = ownsAudio,
                attempt = {
                    transcribeLocally(
                        sessionId = sessionId,
                        wavFile = wavFile,
                        language = language,
                        configuration = configuration,
                        source = source,
                        conditioningStartSample = conditioningStartSample,
                        preparedTranscript = preparedTranscript,
                        transcriptionTimingRecorded = transcriptionTimingRecorded,
                        contextTerms = contextTerms,
                        speech = speech,
                        generation = generation,
                    )
                },
                onFailure = { error ->
                    fail(
                        sessionId,
                        GatewayException(
                            code = if (error is com.vocahq.vocaphone.local.LocalModelIntegrityException) {
                                "local_model_integrity"
                            } else {
                                "local_transcription_failed"
                            },
                            userMessage = error.message
                                ?: "On-device transcription failed. Download the model again and retry.",
                            recoverable = true,
                            cause = error,
                        ),
                        wavFile,
                        configuration,
                        generation,
                    )
                },
            )
        } finally {
            preparingJob.cancel()
            _state.update { it.copy(statusDetail = null) }
        }
    }

    /**
     * Loading a model is seconds of silence with nothing on screen to explain
     * it, and changing the accuracy setting makes it happen again. Mirroring it
     * into the status line is the difference between a wait and a hang. The
     * caller cancels the returned job when the wait is over.
     */
    private fun showLocalProgress(): Job = scope.launch {
        localModels.state.collect { models ->
            _state.update { state ->
                state.copy(
                    statusDetail = models.preparing?.let { "Loading $it… Please wait." }
                        ?: "Transcribing on this phone… Please wait.",
                )
            }
        }
    }

    private suspend fun transcribeLocally(
        sessionId: UUID,
        wavFile: File,
        language: String,
        configuration: VocaPhoneSettings,
        source: DictationSource,
        conditioningStartSample: Int,
        preparedTranscript: LocalTranscription?,
        transcriptionTimingRecorded: Boolean,
        contextTerms: List<String>,
        speech: HallucinationGuard.Speech,
        generation: Int,
    ) {
        _state.update { it.copy(phase = DictationPhase.TRANSCRIBING, streaming = false) }
        if (!transcriptionTimingRecorded) {
            diagnostics.recordTiming("local_transcription_started", source.name)
        }
        val modelID = configuration.localModelId.takeIf { it.isNotEmpty() }
            ?: error("Choose and download an on-device model first.")
        // A complete-WAV decode remains the recovery path. The incremental
        // candidate is only passed here after it proved that every audible
        // window was decoded with a stable running gain.
        val local = preparedTranscript ?: localModels.transcribe(
            wavFile,
            modelID,
            language,
            configuration.transcriptionQuality,
            configuration.whisperVocabulary,
            conditioningStartSample,
            configuration.translationTarget,
            WordReplacements.hintTargets(configuration.replacements),
            contextTerms,
        )
        // One tagger for both passes below; it goes when this dictation does.
        val tagger = lazy(::dictationTagger)
        val transcript = styleLocalTranscript(
            local,
            configuration,
            contextTerms = contextTerms,
            speech = speech,
            posTagger = tagger::value,
        )
        if (transcript.isEmpty()) {
            throw GatewayException.emptyTranscript()
        }
        // The same funnel without Fix grammar: string passes only, and what
        // History offers back when the model changed something. Only History
        // reads it, so it is worked out once the text is where it is going,
        // and a failure in it costs that one line, not the dictation.
        val withoutGrammar: (() -> String?)? = if (grammar != null && configuration.fixGrammar) {
            {
                runCatching {
                    styleLocalTranscript(
                        local,
                        configuration,
                        useGrammar = false,
                        contextTerms = contextTerms,
                        speech = speech,
                        posTagger = tagger::value,
                    )
                }.getOrNull()
            }
        } else {
            null
        }
        wavFile.delete()
        deliver(transcript, sessionId, configuration, source, generation, withoutGrammar)
    }

    /**
     * The styles punctuate by script, so the language they are given has to be
     * the one the finished text is written in. With Automatic selected the
     * request only says "auto", and a model that detected Hindi would otherwise
     * have its Devanagari finished with a Latin full stop. When translating,
     * that language is the target rather than the one that was spoken.
     */
    private fun styleLocalTranscript(
        local: LocalTranscription,
        configuration: VocaPhoneSettings,
        useGrammar: Boolean = true,
        contextTerms: List<String> = emptyList(),
        speech: HallucinationGuard.Speech = HallucinationGuard.Speech.UNCHECKED,
        posTagger: () -> PosTagger?,
    ): String = DictatedTranscript.finished(
        local.text,
        speech = speech,
        style = configuration.style,
        language = ModelLanguageSupport.outputLanguage(
            requested = configuration.effectiveLanguage.wireValue,
            reported = local.language,
            translateTo = configuration.translationTarget,
        ),
        repairSpeech = configuration.repairSpeech,
        pauseStopRepair = configuration.pauseStopRepair,
        posTagger = posTagger,
        spokenPunctuation = configuration.spokenPunctuation,
        spokenLists = configuration.spokenLists,
        numbersAsDigits = configuration.numbersAsDigits,
        smallNumbersAsWords = configuration.smallNumbersAsWords,
        spokenEmoji = configuration.spokenEmoji,
        chineseScript = configuration.chineseScript,
        serbianLatin = configuration.serbianLatin,
        snippets = configuration.snippets,
        vocabulary = CustomVocabulary.terms(configuration.whisperVocabulary),
        replacements = configuration.replacements,
        lowConfidenceWords = local.confidence.lowConfidenceWords,
        isDictionaryWord = ::isEnglishWord,
        // Gateway routes never get here; they pass styledUpstream instead.
        grammar = grammar?.takeIf { configuration.fixGrammar && useGrammar },
        contextTerms = contextTerms,
    )

    /** Vocabulary correction's one question: is this an ordinary word? */
    private fun isEnglishWord(word: String): Boolean = word in englishWords()

    /**
     * The keyboard's part-of-speech tagger, for Clean up speech's pause-stop
     * repair. Read only when a rule needs it, once per transcript, and not
     * kept: 0.7 MB is not worth holding between dictations. Null if the asset
     * is missing or broken; the repair then skips the one rule that needs it.
     */
    private fun dictationTagger(): PosTagger? =
        runCatching { PosTagger.parse(context.assets.open("en-pos.bin").use { it.readBytes() }) }.getOrNull()

    private suspend fun deliver(
        transcript: String,
        sessionId: UUID,
        configuration: VocaPhoneSettings,
        source: DictationSource,
        generation: Int,
        withoutGrammar: (() -> String?)? = null,
    ) {
        diagnostics.recordTiming("transcript_ready", source.name)
        // Reported here rather than after insertion: the transcript exists and
        // is correct at this point, and whether the keyboard managed to commit
        // it is a separate question with its own failure path.
        telemetry.firstDictationEver()
        lastRecordingMillis?.let { millis ->
            telemetry.dictationSucceeded(
                source = configuration.telemetrySource,
                duration = TelemetryDurationBucket.of(millis / 1_000.0),
                model = configuration.telemetryModel,
                quality = configuration.transcriptionQuality,
            )
        }
        val recordedMillis = lastRecordingMillis
        scope.launch { usageStats.record(transcript, recordedMillis) }
        val target = when (source) {
            DictationSource.IME -> imeInserter
            DictationSource.FLOATING -> floatingInserter.takeIf { configuration.automaticInsertion }
            DictationSource.COMPANION_APP -> null
        }
        val shouldInsert = target != null
        // Decided once, from this dictation's own settings, and kept with the
        // transcript for a later Insert.
        val fit = configuration.insertionFit(transcript, ::isEnglishWord)

        if (!shouldInsert) {
            showDelivery(generation) {
                it.copy(
                    phase = DictationPhase.READY_TO_INSERT,
                    transcript = transcript,
                    transcriptSource = source,
                    level = 0f,
                    insertionFit = fit,
                )
            }
            withContext(NonCancellable) {
                history.recordSuccess(
                    sessionId = sessionId.toString(),
                    language = configuration.effectiveLanguage.wireValue,
                    style = configuration.style.wireValue,
                    transcript = transcript,
                    targetPackage = target?.currentTargetPackage(),
                    insertedIntoField = false,
                    transcriptWithoutGrammar = withoutGrammar?.invoke(),
                )
            }
            diagnostics.recordAction("ready_to_insert", source.name)
            lingerSavedTranscript(sessionId, source)
            return
        }

        showDelivery(generation) { it.copy(phase = DictationPhase.INSERTING, transcript = transcript) }
        diagnostics.recordTiming("insertion_started", source.name)
        // The inserter is reacquired here rather than at Start, so a dictation
        // that followed the user into another app lands in the field they are
        // actually looking at.
        val report = insertThenRecord(
            insert = { checkWanted -> target.insert(transcript, fit, checkWanted) },
            // Logged before the History copy is worked out, which is not part
            // of how long insertion took.
            finished = { report ->
                lastInsertion = report.applied
                lastInsertionSource = source
                diagnostics.recordAction(
                    when (report.outcome) {
                        InsertionOutcome.INSERTED -> "inserted"
                        // The editor said yes and the field said no (#476).
                        InsertionOutcome.UNCONFIRMED -> "insertion_unconfirmed"
                        else -> "insertion_failed"
                    },
                    source.name,
                )
                if (report.outcome == InsertionOutcome.INSERTED) {
                    diagnostics.recordTiming("insertion_completed", source.name)
                }
            },
            record = { report ->
                history.recordSuccess(
                    sessionId = sessionId.toString(),
                    language = configuration.effectiveLanguage.wireValue,
                    style = configuration.style.wireValue,
                    transcript = transcript,
                    targetPackage = report.applied?.packageName ?: target.currentTargetPackage(),
                    insertedIntoField = report.outcome == InsertionOutcome.INSERTED,
                    transcriptWithoutGrammar = withoutGrammar?.invoke(),
                )
            },
        )
        showDelivery(generation) {
            it.copy(
                phase = if (report.outcome == InsertionOutcome.INSERTED) {
                    DictationPhase.INSERTED
                } else {
                    DictationPhase.READY_TO_INSERT
                },
                transcript = transcript,
                transcriptSource = source,
                level = 0f,
                insertionFit = fit,
            )
        }
        if (report.outcome == InsertionOutcome.INSERTED) {
            // "Inserted" is a confirmation, not a state the user acts on: after a
            // moment the keyboard returns to its idle mic on its own.
            lingerThenIdle(sessionId, DictationPhase.INSERTED, INSERTED_LINGER_MILLIS)
        } else {
            lingerSavedTranscript(sessionId, source)
        }
    }

    /**
     * Puts a step of delivery on screen, unless a cancel or a newer dictation
     * has the screen now: the History write is not cancellable, so delivery
     * can come back after the state was reset.
     */
    private suspend fun showDelivery(generation: Int, change: (DictationState) -> DictationState) {
        currentCoroutineContext().ensureActive()
        synchronized(sessionLock) {
            if (this.generation.get() != generation) throw CancellationException("No longer this dictation's screen.")
            _state.update(change)
        }
    }

    /**
     * The keyboard's "Saved to History" offers Insert for a while, then gives
     * the strip back. It used to stay until the next mic tap, holding the
     * suggestions and the clipboard chip hostage with no way to act on it.
     * The transcript is in History either way. Only the keyboard's: the app's
     * scratchpad and the bubble consume the state themselves.
     */
    private fun lingerSavedTranscript(sessionId: UUID, source: DictationSource) {
        if (source == DictationSource.IME) {
            lingerThenIdle(sessionId, DictationPhase.READY_TO_INSERT, SAVED_LINGER_MILLIS)
        }
    }

    private suspend fun fail(
        sessionId: UUID,
        reason: GatewayException,
        wavFile: File?,
        configuration: VocaPhoneSettings,
        generation: Int,
    ) = withContext(NonCancellable) {
        val taken = microphoneTaken?.takeIf { it.first == sessionId }
        // Once: a later Retry of this recording is not using the microphone.
        if (taken != null) microphoneTaken = null
        val error = explainedBy(taken?.second, reason)
        diagnostics.recordError(errorCategory(error), activeSource?.name)
        telemetry.dictationFailed(
            stage = telemetryStage(error),
            reason = telemetryReason(error),
            source = configuration.telemetrySource,
            model = configuration.telemetryModel,
            quality = configuration.transcriptionQuality,
        )
        // Full storage can refuse this row too. The recording then stays where
        // it is, and the next start offers it as an interrupted dictation.
        val audioKept = runCatching {
            history.recordFailure(
                sessionId = sessionId.toString(),
                language = configuration.effectiveLanguage.wireValue,
                style = configuration.style.wireValue,
                errorCode = error.code,
                errorMessage = error.userMessage,
                // History's "recoverable" is "offers Retry", which is what decides
                // whether it keeps the audio.
                recoverable = error.retainsAudio,
                audioFile = wavFile,
                retentionHours = configuration.audioRetention.hours,
                targetPackage = floatingInserter?.currentTargetPackage(),
            )
        }.onFailure { diagnostics.recordError("history", activeSource?.name) }.getOrDefault(false)
        // The history write above is the durable half and always runs: the audio
        // is preserved and Retry has to find it. Reporting the failure on screen
        // is the half that can arrive too late — this block is `NonCancellable`,
        // so a cancel, or the dictation started right after it, can have taken
        // the state over while the write was in flight.
        // A cancel still unwinding is as good as done: it resets the screen.
        if (this@DictationController.generation.get() != generation || cancelRequested) return@withContext
        val retryable = audioKept
        _state.value = _state.value.copy(
            phase = DictationPhase.FAILED,
            level = 0f,
            failure = DictationFailure(error.code, error.userMessage, retryable),
        )
        // Same idea as the "Inserted" confirmation: the keyboard needs the
        // strip back for suggestions and the clipboard chip. A failure with
        // its recording kept stays longer, because the keyboard offers Retry
        // on it; History has Retry after that too.
        lingerThenIdle(
            sessionId,
            DictationPhase.FAILED,
            if (retryable) RETRYABLE_FAILED_LINGER_MILLIS else FAILED_LINGER_MILLIS,
        )
    }

    private fun lingerThenIdle(sessionId: UUID, from: DictationPhase, millis: Long) {
        scope.launch {
            delay(millis)
            _state.update { current -> afterLinger(current, sessionId, from) }
        }
    }

    private fun announceStopped(tone: DictationTone) {
        cues.haptic()
        cues.stopCue(tone)
    }

    /** Retires whatever owned the state, so nothing older can write to it. */
    private fun nextGeneration(): Int = generation.incrementAndGet()

    private fun reset() {
        nextGeneration()
        _state.value = DictationState()
    }

    private suspend fun followDownload(target: String) {
        val outcome = localModels.state
            .map { latest ->
                downloadOutcome(latest, target).also {
                    when (it) {
                        DownloadOutcome.WAITING -> _state.update { state ->
                            state.copy(
                                missingPermissions = setOf(MissingPermission.MODEL_DOWNLOADING),
                                modelDownloadProgress = latest.progress,
                            )
                        }
                        DownloadOutcome.PREPARING -> _state.update { state ->
                            state.copy(
                                missingPermissions = setOf(MissingPermission.MODEL_PREPARING),
                                modelDownloadProgress = null,
                            )
                        }
                        else -> Unit
                    }
                }
            }
            .first { it != DownloadOutcome.WAITING && it != DownloadOutcome.PREPARING }
        when (outcome) {
            DownloadOutcome.LANDED -> reset()
            DownloadOutcome.DIED -> _state.update {
                it.copy(
                    missingPermissions = setOf(MissingPermission.LOCAL_MODEL_UNAVAILABLE),
                    modelDownloadProgress = null,
                )
            }
            DownloadOutcome.WAITING, DownloadOutcome.PREPARING -> Unit
        }
    }

    /**
     * How far the dictation got, from the error that ended it.
     *
     * Deliberately derived from `error.code` — a closed set the gateway client
     * defines — and never from `error.userMessage`, which is free text and can
     * name a host, a path, or whatever a server chose to return.
     */
    private fun telemetryStage(error: GatewayException): TelemetryStage = when {
        error.code.startsWith("audio") || error.code.startsWith("microphone") -> {
            TelemetryStage.CAPTURE
        }
        error.code.startsWith("insert") -> TelemetryStage.INSERTION
        error.code.startsWith("upload") || error.code == "unreachable" -> TelemetryStage.UPLOAD
        else -> TelemetryStage.TRANSCRIPTION
    }

    private fun telemetryReason(error: GatewayException): TelemetryReason = when (error.code) {
        "microphone_silenced" -> TelemetryReason.AUDIO_SILENCED
        "microphone_focus_lost" -> TelemetryReason.AUDIO_FOCUS_LOST
        "microphone_capture_lost" -> TelemetryReason.AUDIO_CAPTURE_LOST
        "permission_repair" -> TelemetryReason.PERMISSION
        "unreachable" -> TelemetryReason.GATEWAY_UNREACHABLE
        "unauthorized", "forbidden" -> TelemetryReason.GATEWAY_REJECTED
        "engine_not_ready" -> TelemetryReason.ENGINE_NOT_READY
        "model_missing" -> TelemetryReason.MODEL_MISSING
        "empty_transcript" -> TelemetryReason.TRANSCRIPT_EMPTY
        else -> when {
            error.code.startsWith("audio") || error.code.startsWith("microphone") -> {
                TelemetryReason.AUDIO
            }
            error.code.startsWith("insert") -> TelemetryReason.INSERTION_REJECTED
            // Unknown rather than the raw code. A code this mapper has not seen
            // is exactly the case where passing it through would put an
            // unreviewed string on the wire.
            else -> TelemetryReason.UNKNOWN
        }
    }

    private fun errorCategory(error: GatewayException): String = when {
        error.code == "microphone_silenced" -> "audio_silenced"
        error.code.startsWith("audio") -> "audio"
        error.code.startsWith("microphone") -> "audio"
        error.code.startsWith("insert") -> "insertion"
        error.code == "permission_repair" -> "setup"
        else -> "gateway"
    }

    /**
     * Which microphone failure this was. The on-device log is the only record
     * that survives the call or the screen recording that caused it, so the
     * cause is kept rather than flattened into a single "audio" category.
     */
    private fun audioErrorCategory(error: Throwable): String =
        if (error !is MicrophoneInterruptedException) {
            "audio"
        } else {
            when (error.interruption) {
                MicrophoneInterruption.FOCUS_LOST -> "audio_focus_lost"
                MicrophoneInterruption.SILENCED -> "audio_silenced"
                MicrophoneInterruption.CAPTURE_LOST -> "audio_capture_lost"
            }
        }

    private companion object {
        /** How long the "Inserted" confirmation stays before the keyboard goes idle. */
        const val INSERTED_LINGER_MILLIS = 2_000L

        /** Long enough to read the failure line, short enough to give the strip back. */
        const val FAILED_LINGER_MILLIS = 5_000L

        /** Long enough to reach for Retry, which the keyboard offers on these. */
        const val RETRYABLE_FAILED_LINGER_MILLIS = 15_000L

        /** How long the keyboard's "Saved to History" offers Insert before going idle. */
        const val SAVED_LINGER_MILLIS = 12_000L

        /**
         * How long cancel waits for a LISTENING pipeline to close its WAV and
         * reset before forcing it. Covers capture teardown plus a generous
         * margin for the joins in the unwind path.
         */
        const val CANCEL_UNWIND_MILLIS = 2_500L

        /** How long an offer of the text around the cursor waits for its start. */
        const val CURSOR_TEXT_OFFER_MS = 5_000L

        /**
         * How long reading the text around the cursor may hold up the start of
         * decoding. The editor answers in milliseconds when it is well; one
         * that does not is not worth a slower dictation.
         */
        const val CURSOR_TEXT_READ_MS = 300L

        /**
         * How long a settle waits for a cancelled pipeline's own tail to
         * finish (a `NonCancellable` history write outlives cancellation)
         * before deciding whether its WAV is orphaned.
         */
        const val SETTLE_JOIN_MILLIS = 1_000L

        /** File writing should stay far ahead of this six-second safety buffer. */
        const val FILE_FRAME_BUFFER_CAPACITY = 64

        /** Covers the eight-second socket timeout without unbounded PCM growth. */
        const val STREAM_FRAME_BUFFER_CAPACITY = 96
    }
}

/**
 * Whether the local route can run now, and if not, what the person is
 * waiting for. This is the one place that checks the stored model before the
 * microphone opens: without it a selection the catalog no longer has — or the
 * replacement the retired-model migration moved it to, which is in the
 * catalog but not on this phone yet — records a full dictation and fails at
 * delivery. A download or adoption of the model under way is a wait, not a
 * missing model, so it is checked before "unavailable".
 *
 * [configuredPresent] is a stat pass rather than [LocalModelState.downloaded],
 * which may not be filled in yet right after launch.
 */
internal fun modelRepair(
    configuredId: String,
    configuredPresent: Boolean,
    models: LocalModelState,
): MissingPermission? {
    val target = models.pendingUse ?: configuredId.takeIf { it.isNotEmpty() }
    return when {
        configuredPresent -> null
        target != null && models.downloading == target -> MissingPermission.MODEL_DOWNLOADING
        // On disk but the id is not persisted: adoption is loading it. A
        // wait, never a pass — dictating now would read an empty id.
        target != null && target in models.downloaded && models.pendingUse == target ->
            MissingPermission.MODEL_PREPARING
        else -> MissingPermission.LOCAL_MODEL_UNAVAILABLE
    }
}

/**
 * What a linger timer leaves behind when it fires: idle only if the state is
 * still the very one it was started for. A later session, or a newer failure
 * of the same phase, keeps the screen.
 */
internal fun afterLinger(current: DictationState, sessionId: UUID, from: DictationPhase): DictationState =
    if (current.sessionId == sessionId && current.phase == from) DictationState() else current

internal enum class DownloadOutcome { WAITING, PREPARING, LANDED, DIED }

/**
 * The running pipeline is still opening the microphone, before anything on
 * screen says so, and has not been asked to finish, cancel or wait on a
 * repair. A start arriving now is a repeat of the one that launched it, not a
 * request for another dictation after this one. Once capture has ended
 * (Finish, cancel, the length limit, a failed start), a start is queued.
 */
internal fun startStillPending(
    microphoneStarting: Boolean,
    finishRequested: Boolean,
    repairSettled: Boolean,
): Boolean = microphoneStarting && !finishRequested && !repairSettled

/**
 * Whether a start is over before its microphone opened. Finishing a dictation
 * that has not recorded anything (push-to-talk let go of at once) leaves
 * nothing to transcribe, so it ends as quietly as a cancel.
 */
internal fun startWithdrawn(cancelRequested: Boolean, finishRequested: Boolean): Boolean =
    cancelRequested || finishRequested

/** Android gave the microphone to another app, so what follows would be zeros. */
internal fun lostToAnotherApp(error: Throwable?): Boolean =
    error is MicrophoneInterruptedException && error.interruption == MicrophoneInterruption.SILENCED

/** The same code, and so the same title, whenever the conflict is found. */
internal fun captureFailureCode(error: Throwable?, otherwise: String): String =
    if (lostToAnotherApp(error)) "microphone_silenced" else otherwise

/** Whether [frame] is louder than a room with nobody speaking. The start cue is too. */
internal fun couldBeSpeech(frame: ShortArray): Boolean =
    PcmConversion.level(frame, frame.size) >= SpeechActivity.NEAR_SILENCE_LEVEL

/** Whether [samples] of sound that [couldBeSpeech] could hold a word. */
internal fun worthTranscribing(samples: Int): Boolean =
    UsableRecording.millisOf(samples.toLong()) >= UsableRecording.MINIMUM_MILLIS

/**
 * What to say when a dictation whose microphone was [taken] came to nothing.
 * Without words it was usually taken before any were said, and "Nothing was
 * heard" would leave out why. On-device transcription wraps that in a failure
 * of its own. Whether the recording is kept is not changed.
 */
internal fun explainedBy(taken: Throwable?, error: GatewayException): GatewayException {
    val wordless = error.code == "empty_transcript" ||
        (error.cause as? GatewayException)?.code == "empty_transcript"
    if (taken == null || !wordless) return error
    return GatewayException(
        "microphone_silenced",
        taken.message ?: error.userMessage,
        recoverable = error.recoverable,
        cause = error,
    )
}

internal enum class TransientClear {
    /** A busy dictation is never dismissed. */
    KEEP,

    /** Back to idle on screen; the running pipeline keeps its generation. */
    SCREEN_ONLY,

    /** Back to idle, retiring whatever owned the state. */
    RESET,
}

/**
 * How a finished result is dismissed to idle; see
 * [DictationController.clearTransient]. A pipeline that resolved into a
 * repair (following a model download) is only progress, and may be reset.
 */
internal fun transientClear(
    phaseBusy: Boolean,
    pipelineActive: Boolean,
    repairSettled: Boolean,
): TransientClear = when {
    phaseBusy -> TransientClear.KEEP
    pipelineActive && !repairSettled -> TransientClear.SCREEN_ONLY
    else -> TransientClear.RESET
}

/** Whether a Retry of [sessionId] is already running or waiting to. */
internal fun retryInFlight(
    sessionId: String,
    retrying: String?,
    pipelineActive: Boolean,
    queued: Set<String>,
): Boolean = sessionId in queued || (pipelineActive && retrying == sessionId)

/**
 * The language a Retry asks for: the one the dictation was recorded with,
 * except after the gateway refused that language -- then the user has been
 * told to pick another, and the one they picked is the point of retrying.
 */
internal fun retryLanguage(recorded: String, errorCode: String?, configured: String): String =
    if (errorCode == "language_unsupported") configured else recorded

internal fun downloadOutcome(latest: LocalModelState, target: String): DownloadOutcome =
    when {
        target in latest.downloaded && latest.pendingUse != target -> DownloadOutcome.LANDED
        target in latest.downloaded -> DownloadOutcome.PREPARING
        latest.downloading == target -> DownloadOutcome.WAITING
        else -> DownloadOutcome.DIED
    }

/**
 * The settings a repair state is about: where speech goes, which model, and
 * whether a gateway is set up. A change to any of them makes a repair stale.
 */
internal data class RepairInputs(
    val localTranscription: Boolean,
    val localModelId: String,
    val gatewayConfigured: Boolean,
) {
    constructor(settings: VocaPhoneSettings) : this(
        localTranscription = settings.localTranscriptionEnabled,
        localModelId = settings.localModelId,
        gatewayConfigured = settings.isConfigured,
    )
}

/** Whether a showing repair was worked out from settings that have since changed. */
internal fun repairOutlived(phase: DictationPhase, before: RepairInputs?, now: RepairInputs): Boolean =
    phase == DictationPhase.PERMISSION_REPAIR && before != null && before != now

/** The file was cut short and nothing whole could stand in for it. */
internal fun incompleteRecording(partSaved: Boolean) = GatewayException(
    "audio_incomplete",
    if (partSaved) {
        "Only part of this recording could be saved. This phone may be out of storage. " +
            "Retry to transcribe the part that was saved."
    } else {
        "This recording could not be saved. This phone may be out of storage."
    },
    recoverable = partSaved,
)

/** This failure, telling the user that its Retry has only the start of what they said. */
internal fun GatewayException.notingIncompleteRecording(partSaved: Boolean) = GatewayException(
    code,
    "$userMessage " + if (partSaved) {
        "Only part of this recording could be saved."
    } else {
        "This recording could not be saved, so dictate it again."
    },
    recoverable = recoverable && partSaved,
    cause = this,
    fixableInSettings = fixableInSettings && partSaved,
)

/** One captured frame on its way to the file; [afterLoss] once the file has missed one. */
private data class CapturedFrame(val samples: ShortArray, val afterLoss: Boolean)

/**
 * Runs one gateway transcription and returns its transcript, or null once
 * [onFailure] has dealt with why there is none.
 *
 * Anything that is not a [GatewayException] is a fault nobody foresaw, and says
 * nothing against the recording, so it is kept for Retry. Letting it escape
 * ended the pipeline with no message and the recording deleted. A cancel still
 * goes up, including one that surfaces as the error of the call it closed.
 */
internal suspend fun attemptGatewayTranscription(
    attempt: suspend () -> String,
    onFailure: suspend (GatewayException) -> Unit,
): String? {
    val failure = try {
        return attempt()
    } catch (error: Throwable) {
        if (error is CancellationException || !currentCoroutineContext().isActive) {
            throw error as? CancellationException
                ?: CancellationException("The gateway transcription was cancelled", error)
        }
        error as? GatewayException ?: GatewayException(
            "gateway_transcription_failed",
            "Your gateway could not transcribe this dictation. The recording is kept, so you can retry.",
            recoverable = true,
            cause = error,
        )
    }
    onFailure(failure)
    return null
}

/**
 * Runs one on-device transcription and sorts how it ended.
 *
 * A cancel is not a failure. Catching it with everything else used to file the
 * dictation the user had just thrown away as a failed one: a history row
 * offering Retry, the recording kept for the retention window, and a failure
 * reported. Cancelled, a recording this attempt owns is deleted, exactly as a
 * cancel while listening deletes it, and the cancellation carries on up.
 * [ownsAudio] is false for a retry, whose recording belongs to history.
 *
 * An error that arrives once the caller is no longer active is the cancel
 * surfacing through the engine, not a fault of its own, and is treated as one.
 */
internal suspend fun attemptLocalTranscription(
    wavFile: File,
    ownsAudio: Boolean,
    attempt: suspend () -> Unit,
    onFailure: suspend (Throwable) -> Unit,
) {
    try {
        attempt()
    } catch (error: Throwable) {
        if (error !is CancellationException && currentCoroutineContext().isActive) {
            onFailure(error)
            return
        }
        if (ownsAudio) wavFile.delete()
        throw error as? CancellationException
            ?: CancellationException("On-device transcription was cancelled", error)
    }
}
