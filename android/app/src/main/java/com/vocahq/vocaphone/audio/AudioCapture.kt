package com.vocahq.vocaphone.audio

import android.Manifest
import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.AudioRecord
import android.media.AudioRecordingConfiguration
import android.media.MediaRecorder
import android.os.Process
import android.os.SystemClock
import androidx.annotation.RequiresPermission
import com.vocahq.vocaphone.core.MicrophonePreference
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledExecutorService
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference
import kotlinx.coroutines.delay

/**
 * Why a capture ended without the user asking it to. Android surfaces all of
 * these as an ordinary failure, but each one means another app took the input
 * rather than that recording is broken — so whatever was captured first is
 * still the user's words.
 */
enum class MicrophoneInterruption {
    /** A call, an assistant, or another exclusive user took audio focus. */
    FOCUS_LOST,

    /** Android is feeding this capture zeros because another app holds the input. */
    SILENCED,

    /** The capture session was torn down underneath the read loop. */
    CAPTURE_LOST,
}

/**
 * A microphone another app is holding, as opposed to one that does not work.
 * The distinction is what lets an interrupted dictation keep its audio instead
 * of discarding a sentence the user already finished saying.
 */
class MicrophoneInterruptedException(
    val interruption: MicrophoneInterruption,
    message: String,
) : IllegalStateException(message)

/**
 * The audio focus a dictation asks for.
 *
 * Recording from the phone's own microphone (what Automatic prefers, even
 * with a Bluetooth headset connected) leaves the headset playing: it asks
 * for focus that lets other audio duck rather than pause, so the music keeps
 * going quieter under the dictation. A Bluetooth headset microphone puts the
 * headset into call mode, where playback cannot continue anyway, and keeps
 * the exclusive focus it always had. Either way a call or an assistant that
 * takes focus still ends the capture.
 */
internal object CaptureFocus {
    fun gain(communicationRoute: Boolean): Int =
        if (communicationRoute) {
            AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_EXCLUSIVE
        } else {
            AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK
        }
}

internal enum class OpenOutcome { OPENED, UNWANTED, UNAVAILABLE }

/**
 * Tries [open] up to [attempts] times, asking [wanted] before each one. Asked
 * once more after the last, so a dictation let go of is not told about a
 * microphone it no longer needs.
 */
internal inline fun openWithRetries(
    attempts: Int,
    wanted: () -> Boolean,
    pause: () -> Unit,
    open: () -> Boolean,
): OpenOutcome {
    repeat(attempts) { attempt ->
        if (attempt > 0) pause()
        if (!wanted()) return OpenOutcome.UNWANTED
        if (open()) return OpenOutcome.OPENED
    }
    return if (wanted()) OpenOutcome.UNAVAILABLE else OpenOutcome.UNWANTED
}

/**
 * Waits to learn that a capture that has just opened is not silenced. True as
 * soon as Android says so; false when it is still silenced [limitMillis] later,
 * which is another app holding the input rather than a route on its way
 * somewhere else. Held to a clock because each question is a Binder call, and
 * counting them doubled the wait on a slow phone.
 *
 * [silenced] is null while Android has not said. It takes a moment to (about
 * 20 ms, up to 100 ms measured), and taking that for a yes put Listening on
 * screen over a silenced microphone. One that never says is taken at its best.
 */
internal inline fun heardWithin(
    limitMillis: Long,
    now: () -> Long,
    silenced: () -> Boolean?,
    pause: () -> Unit,
): Boolean {
    val deadline = now() + limitMillis
    while (true) {
        val answer = silenced()
        if (answer == false) return true
        if (now() >= deadline) return answer == null
        pause()
    }
}

/**
 * Whether another app's recording can be what this capture is losing to. Not
 * one that Android is feeding zeros as well, and not one on another input.
 */
internal fun holdsOurInput(silenced: Boolean, device: Int?, ours: Int?): Boolean =
    !silenced && (device == null || ours == null || device == ours)

internal const val IN_USE_MESSAGE =
    "Another app is using the microphone. Stop that recording and try again."

/**
 * "Could not start" means different things to the user depending on who else
 * is holding the input, so the cause is read once here rather than guessed at
 * by every surface that shows the message. A microphone that is broken or
 * refused is not one somebody else holds, so it is not said to be, and nothing
 * had begun for it to interrupt.
 */
internal fun microphoneNotOpened(inCall: Boolean, anotherApp: Boolean): IllegalStateException = when {
    inCall -> MicrophoneInterruptedException(
        MicrophoneInterruption.SILENCED,
        "The microphone is busy with a call. Try again once the call ends.",
    )
    anotherApp -> MicrophoneInterruptedException(MicrophoneInterruption.SILENCED, IN_USE_MESSAGE)
    else -> IllegalStateException("The microphone couldn't be started. Try again in a moment.")
}

/**
 * Notices a capture that has delivered nothing but digital zeros since it
 * began, for the devices that silence an app without saying so.
 *
 * [observe] is true once for every [everySamples] of it, and never again after
 * the first real sample. It is a reason to look, not a verdict: a headset with
 * a noise gate sends zeros too, until its wearer speaks.
 */
internal class SilentStart(private val everySamples: Int) {
    private var zeros = 0
    private var heard = false

    fun observe(samples: ShortArray, count: Int): Boolean {
        if (heard) return false
        if (SilentCapture.heardSomething(PcmConversion.peak(samples, count))) {
            heard = true
            return false
        }
        zeros += count
        if (zeros < everySamples) return false
        zeros = 0
        return true
    }
}

/**
 * Microphone capture on its own high-priority thread. The read loop only copies
 * samples and hands them to [onFrame]; every slow operation — file writes,
 * network sends — happens on the caller's side of that callback.
 *
 * [preference] is a request, not a guarantee: Android may still route elsewhere,
 * and a preference whose hardware is not attached falls back to automatic rather
 * than refusing to record.
 */
class AudioCapture(
    private val context: Context,
    private val preference: MicrophonePreference = MicrophonePreference.DEFAULT,
    private val onFrame: (samples: ShortArray, count: Int) -> Unit,
    private val onError: (Throwable) -> Unit,
) {
    /** 100 ms of audio: small enough for responsive streaming partials. */
    private val frameSamples = CaptureFormat.SAMPLE_RATE / 10

    private val running = AtomicBoolean(false)

    @Volatile
    private var record: AudioRecord? = null

    @Volatile
    private var thread: Thread? = null

    /** Whether the microphone ever opened: until it has, nothing can interrupt it. */
    @Volatile
    var opened = false
        private set

    /** Set only when this capture took over the communication route, so only it clears it. */
    @Volatile
    private var heldCommunicationDevice = false

    @Volatile
    private var audioFocusRequest: AudioFocusRequest? = null

    /**
     * The first reason capture ended. Focus loss, silencing and a dead recorder
     * arrive together when another app takes the microphone, and only the one
     * that arrived first explains anything.
     */
    private val reported = AtomicReference<Throwable?>(null)

    @Volatile
    private var watchdog: ScheduledExecutorService? = null

    @Volatile
    private var silenceCallback: AudioManager.AudioRecordingCallback? = null

    private val audioManager: AudioManager? get() = context.getSystemService(AudioManager::class.java)

    /**
     * False means nothing is recording: with [onError] called when the
     * microphone could not be had, or opened but was silenced because another
     * app holds it, and without it when [stillWanted] stopped
     * being true, or [stop] was called, before it opened.
     */
    @RequiresPermission(Manifest.permission.RECORD_AUDIO)
    suspend fun start(stillWanted: () -> Boolean = { true }): Boolean {
        if (!running.compareAndSet(false, true)) return true
        reported.set(null)
        opened = false

        var started = false
        try {
            val minimum = AudioRecord.getMinBufferSize(
                CaptureFormat.SAMPLE_RATE,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT,
            )
            if (minimum <= 0) {
                running.set(false)
                onError(IllegalStateException("This device cannot record 16 kHz mono audio."))
                return false
            }
            // Comfortably above the platform minimum so a scheduling hiccup does not
            // overrun the buffer and drop the middle of a sentence.
            val bufferBytes = maxOf(minimum * 4, frameSamples * CaptureFormat.BYTES_PER_SAMPLE * 8)

            // Focus is how a call announces itself mid-dictation, not permission to
            // record. Refusing to start without it would fail dictations that would
            // have worked, so a refusal is noted and capture is attempted anyway.
            requestAudioFocus()

            // Another app letting go of the microphone — a call ending, a screen
            // recorder handing it back — is not instantaneous, and Android reports
            // that gap as an ordinary failure. Retrying across it turns a lost
            // dictation into a slightly delayed one.
            val outcome = openWithRetries(
                attempts = START_ATTEMPTS,
                // `stop` during the wait means the dictation is already over; a
                // later attempt would open a recorder nothing would ever close.
                wanted = { running.get() && stillWanted() },
                pause = { delay(START_RETRY_MILLIS) },
                open = { openRecorder(bufferBytes) },
            )
            if (outcome == OpenOutcome.OPENED) {
                // Opening is not hearing: Android lets a second app open the
                // microphone and feeds it zeros. Found out here, before anyone
                // is told to speak, rather than from an empty recording.
                val heard = heardWithin(
                    limitMillis = SILENCE_CONFIRMATION_MILLIS,
                    now = SystemClock::elapsedRealtime,
                    silenced = { if (running.get() && stillWanted()) silencedState() else false },
                    pause = { delay(SILENCE_CHECK_MILLIS) },
                )
                if (!heard) {
                    interrupt(MicrophoneInterruption.SILENCED, silencedMessage())
                    return false
                }
                // Let go of meanwhile is not withdrawn: this is recording, and a
                // short press may already hold what was said.
                if (!running.get()) return false
                started = true
                return true
            }
            if (outcome == OpenOutcome.UNWANTED) return false

            running.set(false)
            releaseCommunicationDevice()
            abandonAudioFocus()
            onError(unavailableMicrophone())
            return false
        } finally {
            // Cancellation during a retry, or a platform exception, must return
            // focus and the Bluetooth route just like an ordinary failed start.
            if (!started) stop()
        }
    }

    /**
     * Asked again once the start cue is over, as the input can be taken while
     * it sounds and [confirmSilenced] would only say so after Listening showed.
     * No answer counts as heard here: [start] has already waited for one.
     */
    suspend fun stillHeard(): Boolean {
        val heard = heardWithin(
            limitMillis = SILENCE_CONFIRMATION_MILLIS,
            now = SystemClock::elapsedRealtime,
            silenced = { running.get() && isSilenced() },
            pause = { delay(SILENCE_CHECK_MILLIS) },
        )
        if (!heard) interrupt(MicrophoneInterruption.SILENCED, silencedMessage())
        return heard
    }

    @Synchronized
    fun stop() {
        running.set(false)
        val recorder = record
        stopSilenceWatch(recorder)
        // Give the read loop a moment to notice and drain what the hardware has
        // already buffered, because `AudioRecord.stop` throws that away.
        //
        // Stopping first and joining afterwards is what cut the last syllable
        // off a dictation: `read` is blocking, so stopping does wake it, but it
        // wakes it into a stopped recorder with the tail still inside. A read
        // returns within a frame while audio is flowing, so this join almost
        // always completes well inside its bound; the hard stop below is what
        // happens when the microphone has already stalled and there is nothing
        // to wait for anyway.
        val drained = thread
            ?.takeIf { it !== Thread.currentThread() }
            ?.let { runCatching { it.join(DRAIN_JOIN_MILLIS); !it.isAlive }.getOrDefault(false) }
            ?: true
        recorder?.let {
            runCatching {
                if (it.state == AudioRecord.STATE_INITIALIZED &&
                    it.recordingState == AudioRecord.RECORDSTATE_RECORDING
                ) {
                    it.stop()
                }
            }
        }
        if (!drained) {
            thread?.takeIf { it !== Thread.currentThread() }?.let { runCatching { it.join(500) } }
        }
        thread = null
        recorder?.let {
            runCatching { it.release() }
        }
        record = null
        releaseCommunicationDevice()
        abandonAudioFocus()
    }

    /**
     * One attempt at owning the input. Returns false — having cleaned up after
     * itself — when the microphone was not available this time round.
     */
    @Synchronized
    @RequiresPermission(Manifest.permission.RECORD_AUDIO)
    private fun openRecorder(bufferBytes: Int): Boolean {
        if (!running.get()) return false
        val recorder = try {
            AudioRecord(
                MediaRecorder.AudioSource.VOICE_RECOGNITION,
                CaptureFormat.SAMPLE_RATE,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT,
                bufferBytes,
            )
        } catch (_: Throwable) {
            return false
        }
        if (recorder.state != AudioRecord.STATE_INITIALIZED) {
            runCatching { recorder.release() }
            return false
        }

        return try {
            applyPreference(recorder)
            recorder.startRecording()
            if (recorder.recordingState != AudioRecord.RECORDSTATE_RECORDING) {
                throw IllegalStateException("The microphone did not start.")
            }
            record = recorder
            opened = true
            watchForSilencing(recorder)
            thread = Thread({ readLoop(recorder) }, "vocaphone-capture").apply {
                priority = Thread.MAX_PRIORITY
                start()
            }
            true
        } catch (_: Throwable) {
            record = null
            stopSilenceWatch(recorder)
            runCatching { recorder.stop() }
            runCatching { recorder.release() }
            releaseCommunicationDevice()
            false
        }
    }

    private fun unavailableMicrophone(): IllegalStateException {
        val mode = runCatching { audioManager?.mode }.getOrNull()
        return microphoneNotOpened(
            inCall = mode == AudioManager.MODE_IN_CALL || mode == AudioManager.MODE_IN_COMMUNICATION,
            anotherApp = anotherAppRecording(),
        )
    }

    /**
     * Capturing speech asks for transient focus, which is how a call or a
     * voice assistant announces itself mid-dictation. Whether the request is
     * granted is deliberately not acted on: focus is advisory, and the
     * microphone is frequently usable without it. Which focus is
     * [CaptureFocus.gain]'s: music ducks under the phone's own microphone
     * and pauses only for a Bluetooth headset in call mode.
     */
    private fun requestAudioFocus() {
        val manager = audioManager ?: return
        val communicationRoute = runCatching { InputDevices.communicationMatch(manager, preference) != null }
            .getOrDefault(InputDevices.requestsCommunicationRoute(preference))
        val request = AudioFocusRequest.Builder(CaptureFocus.gain(communicationRoute))
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                    .build(),
            )
            .setOnAudioFocusChangeListener { change ->
                when (change) {
                    // The user's attention has moved to a call or an assistant,
                    // so capture ends here and says why it did.
                    AudioManager.AUDIOFOCUS_LOSS,
                    AudioManager.AUDIOFOCUS_LOSS_TRANSIENT,
                    -> interrupt(
                        MicrophoneInterruption.FOCUS_LOST,
                        "Something else needed the microphone. Try dictating again.",
                    )
                    // Ducking asks a player to turn itself down. A recording has
                    // no volume to turn down, so a notification chime or a
                    // navigation prompt must not end a dictation.
                    else -> Unit
                }
            }
            .build()
        audioFocusRequest = request
        manager.requestAudioFocus(request)
    }

    private fun abandonAudioFocus() {
        val request = audioFocusRequest ?: return
        audioFocusRequest = null
        runCatching { audioManager?.abandonAudioFocusRequest(request) }
    }

    /**
     * Android 10 and later let two apps hold the microphone at once and simply
     * feed the loser digital silence, reporting no error anywhere. Without this
     * the dictation looks healthy for its whole length and then produces an
     * empty transcript, so the silencing is turned into the interruption it is.
     */
    private fun watchForSilencing(recorder: AudioRecord) {
        val executor = Executors.newSingleThreadScheduledExecutor { runnable ->
            Thread(runnable, "vocaphone-capture-watch")
        }
        val callback = object : AudioManager.AudioRecordingCallback() {
            override fun onRecordingConfigChanged(configs: List<AudioRecordingConfiguration>) {
                if (!running.get() || configs.none { it.isClientSilenced }) return
                // A route change can silence a capture for a few frames on its
                // way somewhere else. Only silence that is still there a moment
                // later is another app holding the input.
                runCatching {
                    executor.schedule(
                        ::confirmSilenced,
                        SILENCE_CONFIRMATION_MILLIS,
                        TimeUnit.MILLISECONDS,
                    )
                }
            }
        }
        watchdog = executor
        silenceCallback = callback
        runCatching { recorder.registerAudioRecordingCallback(executor, callback) }
    }

    /** Null while Android has not said, as it has not just after a start. */
    private fun silencedState(): Boolean? =
        runCatching { record?.activeRecordingConfiguration?.isClientSilenced }.getOrNull()

    private fun isSilenced(): Boolean = silencedState() == true

    private fun confirmSilenced() {
        if (!running.get() || !isSilenced()) return
        interrupt(
            MicrophoneInterruption.SILENCED,
            silencedMessage(another = "Another app took the microphone. Try again once it has finished."),
        )
    }

    /**
     * Nothing but zeros so far. That alone does not end a dictation; Android
     * saying this capture is silenced, or another app recording, explains it.
     */
    private fun confirmSilentStart() {
        if (!running.get() || !(isSilenced() || anotherAppRecording())) return
        interrupt(MicrophoneInterruption.SILENCED, silencedMessage())
    }

    /** Android lists every recording to every app, with whose it is left out. */
    private fun anotherAppRecording(): Boolean = runCatching {
        val session = record?.audioSessionId
        val ours = record?.routedDevice?.id
        audioManager?.activeRecordingConfigurations?.any {
            it.clientAudioSessionId != session &&
                holdsOurInput(silenced = it.isClientSilenced, device = it.audioDevice?.id, ours = ours)
        }
    }.getOrNull() == true

    /**
     * Android also silences every app when microphone access is switched off
     * for the whole phone, and blaming another app would send the user looking
     * for one that is not there.
     */
    private fun silencedMessage(another: String = IN_USE_MESSAGE): String =
        if (anotherAppRecording()) another else MUTED_MESSAGE

    private fun stopSilenceWatch(recorder: AudioRecord?) {
        silenceCallback?.let { callback ->
            silenceCallback = null
            runCatching { recorder?.unregisterAudioRecordingCallback(callback) }
        }
        watchdog?.let { executor ->
            watchdog = null
            runCatching { executor.shutdownNow() }
        }
    }

    /**
     * Ends capture for a reason that is not the user's doing. Only the first
     * reason is reported: everything after it is a consequence of it.
     */
    private fun interrupt(reason: MicrophoneInterruption, message: String) {
        val error = MicrophoneInterruptedException(reason, message)
        if (!reported.compareAndSet(null, error)) return
        running.set(false)
        onError(error)
    }

    /**
     * Asks for the selected input. Android may honour none of this — the route is
     * confirmed afterwards by [currentRouteLabel], never assumed from here — and a
     * preference with nothing attached deliberately leaves the recorder on
     * automatic instead of failing a dictation the user already started.
     */
    private fun applyPreference(recorder: AudioRecord) {
        val manager = audioManager ?: return
        // Reaching a Bluetooth microphone means putting the headset into call
        // mode; setPreferredDevice alone does not do that.
        val communication = InputDevices.communicationMatch(manager, preference)
        if (communication == null) {
            // A Bluetooth headset selected earlier keeps the communication route
            // until something gives it back — and a process killed mid-dictation
            // gives nothing back — so every other preference reclaims it first.
            runCatching { manager.clearCommunicationDevice() }
        } else {
            heldCommunicationDevice = runCatching {
                manager.setCommunicationDevice(communication)
            }.getOrDefault(false)
        }
        InputDevices.match(manager, preference)?.let { device ->
            runCatching { recorder.setPreferredDevice(device) }
        }
    }

    private fun releaseCommunicationDevice() {
        if (!heldCommunicationDevice) return
        heldCommunicationDevice = false
        runCatching { audioManager?.clearCommunicationDevice() }
    }

    /**
     * Android chooses the input route and may change it mid-recording, so this is
     * reported rather than requested. Returns null before the route is known.
     */
    fun currentRouteLabel(): String? = record?.routedDevice?.let(InputDevices::describe)

    private fun readLoop(recorder: AudioRecord) {
        Process.setThreadPriority(Process.THREAD_PRIORITY_URGENT_AUDIO)
        val samples = ShortArray(frameSamples)
        val silentStart = SilentStart(everySamples = CaptureFormat.SAMPLE_RATE)
        while (running.get()) {
            val count = recorder.read(samples, 0, samples.size)
            if (count > 0) {
                onFrame(samples, count)
                // Asking Android is a Binder call, so not on this thread.
                if (silentStart.observe(samples, count)) {
                    runCatching { watchdog?.execute(::confirmSilentStart) }
                }
                continue
            }
            when (count) {
                0 -> continue
                // A dead object is the microphone being reclaimed, which is an
                // interruption rather than a fault in this recording.
                AudioRecord.ERROR_DEAD_OBJECT -> {
                    interrupt(
                        MicrophoneInterruption.CAPTURE_LOST,
                        "Another app took the microphone. Try again once it has finished.",
                    )
                    return
                }

                AudioRecord.ERROR_INVALID_OPERATION, AudioRecord.ERROR_BAD_VALUE,
                AudioRecord.ERROR,
                -> {
                    if (running.get()) {
                        interrupt(
                            MicrophoneInterruption.CAPTURE_LOST,
                            "Microphone capture stopped unexpectedly. Try dictating again.",
                        )
                    }
                    return
                }
            }
        }
        drainFinalFrames(recorder)
    }

    /**
     * Completes one final frame, then hands over anything else already buffered.
     *
     * Merely switching [running] off has a race: if the loop is between reads it
     * can observe the flag, make one non-blocking read before the HAL publishes
     * the last samples, get zero, and let `stop()` discard the final syllable.
     * One blocking frame closes that gap. `stop()` bounds it from the outside
     * and hard-stops a microphone that has stalled, so this cannot hang Finish.
     */
    private fun drainFinalFrames(recorder: AudioRecord) {
        val samples = ShortArray(frameSamples)
        val finalCount = runCatching {
            recorder.read(samples, 0, samples.size, AudioRecord.READ_BLOCKING)
        }.getOrDefault(0)
        if (finalCount > 0) onFrame(samples, finalCount)

        repeat((MAX_DRAIN_FRAMES - 1).coerceAtLeast(0)) {
            val count = runCatching {
                recorder.read(samples, 0, samples.size, AudioRecord.READ_NON_BLOCKING)
            }.getOrDefault(0)
            if (count <= 0) return
            onFrame(samples, count)
        }
    }

    private companion object {
        /** Attempts at a microphone another app is in the middle of releasing. */
        const val START_ATTEMPTS = 3

        /** Long enough for a call teardown or a recorder handoff to complete. */
        const val START_RETRY_MILLIS = 150L

        /** Silence still present after this is another app, not a route change. */
        const val SILENCE_CONFIRMATION_MILLIS = 400L

        /** How often within that a start asks whether it is still silenced. */
        const val SILENCE_CHECK_MILLIS = 20L

        const val MUTED_MESSAGE =
            "VocaPhone can't hear the microphone. Another app may be using it, " +
                "or microphone access may be off in Quick Settings."

        /**
         * How long `stop` waits for the read loop to hand back the tail. A
         * blocking read returns within a frame while audio is flowing, so this
         * is roughly two of them: enough for the common case, short enough that
         * a stalled microphone does not hold up Finish.
         */
        const val DRAIN_JOIN_MILLIS = 250L

        /** One completed frame and one buffered frame of tail. */
        const val MAX_DRAIN_FRAMES = 2
    }
}
