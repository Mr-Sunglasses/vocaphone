package com.vocahq.vocaphone.local

import com.vocahq.vocaphone.audio.SpeechAudioConditioning
import com.vocahq.vocaphone.core.HallucinationGuard
import com.vocahq.vocaphone.core.MaximumRecordingLength
import java.util.concurrent.atomic.AtomicBoolean
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.channels.Channel

/** The streaming result and the evidence required before it can be trusted. */
internal data class SherpaIncrementalResult(
    val transcript: SherpaTranscript,
    val droppedAudibleChunk: Boolean,
    val conditioningChanged: Boolean,
    val processingError: Throwable? = null,
    /** Milliseconds of trailing non-speech the speech detector let the last window leave out. */
    val trimmedMillis: Int = 0,
) {
    /** A complete, stable result can bypass the post-capture WAV decode. */
    val isSafe: Boolean
        get() = processingError == null &&
            !droppedAudibleChunk &&
            !conditioningChanged &&
            transcript.text.isNotBlank()

    fun toLocal(): LocalIncrementalResult = LocalIncrementalResult(
        transcription = LocalTranscription(transcript.text, transcript.language),
        droppedAudibleChunk = droppedAudibleChunk,
        conditioningChanged = conditioningChanged,
        processingError = processingError,
        // The guard is for Whisper's filler over silence; sherpa models are
        // left alone, as on iOS.
        speech = HallucinationGuard.Speech.UNCHECKED,
        trimmedMillis = trimmedMillis,
    )
}

/**
 * Decodes bounded Sherpa windows while AudioRecord continues capturing.
 *
 * A window is let go at twelve seconds, which bounds a long dictation's wait,
 * and at any pause after the first three, which is what most dictations --
 * shorter than twelve seconds -- have instead: what was said before the pause
 * is decoded while the speaker is still recording, and Finish waits only for
 * what came after it.
 *
 * With a speech detector ([detector], Transcribe while recording), a pause it
 * hears is a split point too -- Silero still hears a pause in a room too loud
 * for the level test -- and the pause after the last word is left out of the
 * last window when nothing in it could be speech ([SpeechActivity.trimmedEnd]).
 *
 * This is a latency optimization, not a second source of truth. Every frame
 * is retained in the WAV as well. A changed running gain, an empty audible
 * chunk, a failed offer, or any native exception makes the caller use that
 * complete WAV instead.
 */
internal class SherpaIncrementalSession(
    scope: CoroutineScope,
    private val prepare: suspend () -> Unit,
    private val detector: () -> SpeechActivityDetector? = { null },
    private val decode: suspend (FloatArray) -> SherpaTranscript,
) : LocalIncrementalSession {
    private val accepting = AtomicBoolean(true)
    private val frames = Channel<ShortArray>(capacity = MAX_RECORDING_FRAMES)
    private val result: Deferred<SherpaIncrementalResult> =
        scope.async(Dispatchers.Default) { runSafely() }

    init {
        result.invokeOnCompletion { accepting.set(false) }
    }

    /**
     * Non-blocking: this is called from the AudioRecord callback. Frames under
     * the start cue are left to the WAV; the windows start after it.
     */
    override fun offer(frame: ShortArray, underCue: Boolean): Boolean =
        accepting.get() && (underCue || frames.trySend(frame).isSuccess)

    override suspend fun finish(): LocalIncrementalResult = finishSherpa().toLocal()

    /** As [WhisperIncrementalSession.finish]: a caller cancelled while waiting cancels the session. */
    suspend fun finishSherpa(): SherpaIncrementalResult {
        accepting.set(false)
        frames.close()
        return try {
            result.await()
        } catch (error: CancellationException) {
            cancel()
            throw error
        }
    }

    override fun cancel() {
        accepting.set(false)
        frames.cancel()
        result.cancel()
    }

    private suspend fun runSafely(): SherpaIncrementalResult = try {
        transcribe()
    } catch (error: CancellationException) {
        throw error
    } catch (error: Throwable) {
        SherpaIncrementalResult(
            transcript = SherpaTranscript.EMPTY,
            droppedAudibleChunk = true,
            conditioningChanged = true,
            processingError = error,
        )
    }

    private suspend fun transcribe(): SherpaIncrementalResult {
        prepare()
        val listener = detector()
        try {
            return transcribe(listener)
        } finally {
            listener?.close()
        }
    }

    private suspend fun transcribe(listener: SpeechActivityDetector?): SherpaIncrementalResult {
        val audio = FloatSampleBuffer(
            initialCapacity = SherpaLongAudio.STREAMING_WINDOW_SECONDS * SherpaLongAudio.SAMPLE_RATE,
        )
        var transcript = SherpaTranscript.EMPTY
        var overlapsPrevious = false
        // Whether the last split was cut inside running speech, so the next
        // window's text is joined to the transcript with its seam mended.
        var cutInSpeech = false
        // How much of the front of the next chunk the previous split already
        // decoded. Everything a window can lose sits after it, so it is what
        // the emptiness of its answer is judged on.
        var retainedHead = 0
        var droppedAudibleChunk = false
        var conditioningChanged = false
        // The lowest and highest gains any decoded window was levelled with.
        // The running level a gain derives from can move either way -- up as
        // the speaker gets louder, down as more speech lets a transient be set
        // aside -- so the drift is the spread of every gain used, not one step.
        var lowestGain = 0f
        var highestGain = 0f
        // The loudest frame of everything decoded so far, as the microphone
        // heard it. Raw because each window can be levelled with a slightly
        // different gain, and a level stored at one gain compared with a level
        // measured at another misjudges how loud this window is next to the
        // speech before it. The current gain is applied when comparing, which
        // is what the complete-WAV path's single gain amounts to.
        var loudestFrame = 0.0
        // Speech the detector has heard, in samples since the first window,
        // and where the buffer begins in those samples.
        val regions = ArrayList<SpeechRegion>()
        var offset = 0

        suspend fun consume(chunk: FloatArray) {
            // Silence is judged at the level the model will hear, as the
            // complete-WAV path judges it after levelling the whole recording.
            // The raw level of a quiet speaker -- a phone on the desk -- can sit
            // under the silence floor while the same window, at the gain the
            // WAV decode would give it, is plainly speech. Judging it raw
            // skipped that window without a decode or a fallback, and its
            // words were missing from a result that still looked complete.
            // Below the limiter's knee, which the floor is far under, a frame
            // levelled by `gain` measures `gain` times its raw level.
            val speechLevel = audio.runningLevel.level
            val gain = SpeechAudioConditioning.gainFor(speechLevel)
            val level = SherpaLongAudio.loudestFrame(chunk)
            if (SherpaLongAudio.isEffectivelySilent(level * gain)) return

            // What the model actually hears is the gain, which mostly does not
            // move even while the level it comes from does, so that is what is
            // compared. Past the tolerance the complete-WAV path takes over and
            // every word is levelled once.
            lowestGain = if (lowestGain == 0f) gain else minOf(lowestGain, gain)
            highestGain = maxOf(highestGain, gain)
            if (highestGain / lowestGain > MAX_GAIN_DRIFT) conditioningChanged = true

            // Judged on what this window did not inherit from the one before
            // it. A window that is mostly retained overlap can be six seconds
            // long and carry half a second of new speech, and asking whether
            // the *chunk* was long enough is what let that half second vanish
            // without the file ever being re-read. Measured before levelling,
            // which happens in place.
            val newRegion = chunk.copyOfRange(retainedHead.coerceAtMost(chunk.size), chunk.size)
            val newRegionLevel = SherpaLongAudio.loudestFrame(newRegion)
            val levelled = SpeechAudioConditioning.conditionStreaming(chunk, speechLevel)
            val decoded = decode(levelled)
            if (decoded.text.isEmpty() &&
                SherpaLongAudio.carriesRecoverableSpeech(
                    newRegion = newRegion,
                    inheritsAudio = retainedHead > 0,
                    loudestFrame = newRegionLevel * gain,
                    loudestFrameSoFar = loudestFrame * gain,
                )
            ) {
                droppedAudibleChunk = true
            }
            loudestFrame = maxOf(loudestFrame, level)
            transcript = transcript.append(
                decoded,
                deduplicateOverlap = overlapsPrevious,
                cutInSpeech = cutInSpeech,
            )
        }

        fun commit(split: SherpaStreamingSplit, retainsOnlyQuiet: Boolean = false) {
            audio.discardPrefix(split.nextStart)
            offset += split.nextStart
            // A pause split's retained audio lies inside the quiet it was cut
            // in, so no word can be heard on both sides of it, and matching
            // repeated words back out there could only delete a word the
            // speaker really said twice -- "bravo. Bravo".
            overlapsPrevious = !retainsOnlyQuiet && split.nextStart < split.endExclusive
            cutInSpeech = split.cutInSpeech
            retainedHead = split.endExclusive - split.nextStart
        }

        for (frame in frames) {
            val incoming = audio.append(frame)
            val closed = listener?.accept(incoming).orEmpty()
            regions += closed
            var split = false
            while (true) {
                if (audio.size < SherpaLongAudio.STREAMING_WINDOW_SECONDS * SherpaLongAudio.SAMPLE_RATE) {
                    break
                }
                val available = audio.toFloatArray()
                val next = SherpaLongAudio.nextStreamingSplit(available) ?: break
                consume(available.copyOfRange(0, next.endExclusive))
                commit(next)
                split = true
            }
            // A pause decodes what came before it now, while the speaker is
            // still recording, instead of after Finish. If they finish during
            // it, what is left is the pause, and Finish has almost nothing to
            // wait for.
            if (!split) {
                val next = audio.pauseSplit()
                    ?: closed.lastOrNull()?.let { audio.heardPauseSplit(it.end - offset) }
                if (next != null) {
                    consume(audio.prefix(next.endExclusive))
                    commit(next, retainsOnlyQuiet = true)
                }
            }
        }

        var trimmed = 0
        if (listener != null) regions += listener.finish()
        if (audio.size > 0) {
            val remaining = audio.toFloatArray()
            // The pause after the last word, and the tap on Stop, are not worth
            // a model's time, and are left out only where nothing in them
            // could be speech.
            val end = if (listener == null) {
                remaining.size
            } else {
                SpeechActivity.trimmedEnd(
                    remaining,
                    SpeechActivity.regions(regions, offset),
                    speechBefore = regions.any { it.end <= offset },
                ) ?: remaining.size
            }
            trimmed = remaining.size - end
            if (end > 0) consume(remaining.copyOf(end))
        }
        return SherpaIncrementalResult(
            transcript = transcript.copy(text = transcript.text.trim()),
            droppedAudibleChunk = droppedAudibleChunk,
            conditioningChanged = conditioningChanged,
            trimmedMillis = trimmed * 1_000 / SherpaLongAudio.SAMPLE_RATE,
        )
    }

    private class FloatSampleBuffer(initialCapacity: Int) {
        private var samples = FloatArray(initialCapacity)
        var size: Int = 0
            private set
        /** Of everything captured, including what has been discarded. */
        val runningLevel = SpeechAudioConditioning.RunningLevel()

        /** Appends [frame] and returns it as floats, for the speech detector. */
        fun append(frame: ShortArray): FloatArray {
            ensureCapacity(size + frame.size)
            val values = FloatArray(frame.size)
            for (index in frame.indices) {
                val value = frame[index] / 32_768f
                runningLevel.append(value)
                values[index] = value
                samples[size++] = value
            }
            return values
        }

        fun discardPrefix(count: Int) {
            require(count in 0..size)
            samples.copyInto(
                destination = samples,
                destinationOffset = 0,
                startIndex = count,
                endIndex = size,
            )
            size -= count
        }

        fun toFloatArray(): FloatArray = samples.copyOf(size)

        fun prefix(count: Int): FloatArray = samples.copyOf(count.coerceAtMost(size))

        /**
         * Asked of the live buffer, so the frames between pauses copy nothing,
         * and judged at the gain this audio will be decoded with.
         */
        fun pauseSplit(): SherpaStreamingSplit? = SherpaLongAudio.nextPauseSplit(
            samples,
            size,
            gain = SpeechAudioConditioning.gainFor(runningLevel.level),
        )

        /**
         * A split inside the pause the detector heard after speech ending at
         * [speechEnd], or null.
         *
         * The level test above finds no pause in a room loud enough to sit
         * over its bar; Silero still does. The cut is made just past the last
         * word's padding, inside the half second of quiet the detector waited
         * for before it reported the region, and the retained context lies
         * inside that quiet too. Only where the audio there is also at least
         * 10 dB under the second around it ([SeamRepair.isPause]): a pause
         * found inside speech can cut a word in a result that looks complete,
         * while a missed one costs only latency.
         */
        fun heardPauseSplit(speechEnd: Int): SherpaStreamingSplit? {
            if (size < SherpaLongAudio.PAUSE_SPLIT_MIN_SECONDS * SherpaLongAudio.SAMPLE_RATE) return null
            val end = (speechEnd + SpeechActivity.TAIL_PADDING_SAMPLES).coerceAtMost(size)
            val retained = SherpaLongAudio.SILENCE_OVERLAP_MILLIS * SherpaLongAudio.SAMPLE_RATE / 1_000
            if (speechEnd <= 0 || end >= size || end - retained <= speechEnd) return null
            if (!SeamRepair.isPause(samples.copyOf(size), end)) return null
            return SherpaStreamingSplit(endExclusive = end, nextStart = end - retained)
        }

        private fun ensureCapacity(required: Int) {
            if (required <= samples.size) return
            samples = samples.copyOf(maxOf(required, samples.size * 2))
        }
    }

    private companion object {
        // AudioCapture emits one 100 ms frame; no recording outlasts the
        // longest length Settings offers. A margin of ten seconds on top.
        // The channel allocates as it fills, not up front.
        val MAX_RECORDING_FRAMES = (MaximumRecordingLength.LONGEST.millis / 100).toInt() + 100

        /**
         * How far the streaming gain may drift before the complete WAV has to
         * take over.
         *
         * Two is 6 dB. A gain is a constant offset in every log-mel channel,
         * which per-feature normalization mostly removes and volume
         * augmentation trains through, so 6 dB across a transcript is not what
         * makes one window read differently from the next. What this is
         * guarding against is the eight-fold spread the gain ceiling allows
         * between a whisper and a shout, and that still trips it. Tighter than
         * this and ordinary speech dynamics -- anyone who warms up as they talk
         * -- send every recording to the slow path.
         */
        const val MAX_GAIN_DRIFT = 2f
    }
}
