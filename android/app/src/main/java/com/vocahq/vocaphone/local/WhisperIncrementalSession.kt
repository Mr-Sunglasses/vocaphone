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
import kotlinx.coroutines.supervisorScope

/**
 * Listens to a Whisper dictation while it is being recorded, and decodes it at
 * the speaker's pauses, so that at Stop only the last stretch -- usually
 * nothing -- is left to decode. Mirrors iOS's `WhisperIncrementalSession`.
 *
 * Whisper used to decode the whole recording after Stop, which was the whole
 * of a short dictation's wait. Now:
 *
 * - **Each pause the detector hears starts a decode** of everything not yet
 *   committed, up to just past the last word. At Stop the recording is
 *   trimmed after its last word the same way, so when nothing more was said
 *   the answer is already there and Stop decodes nothing.
 * - **A long dictation is committed in chunks.** Once the audio not yet
 *   committed reaches [commitSamples] (twenty seconds), the decode at the
 *   next pause is kept for good and its audio let go. Every chunk ends inside
 *   a pause, so no word is cut. The app runs whisper.cpp with `no_context`,
 *   so its own thirty-second windows never carried text from one to the next
 *   either; a chunk is what whisper.cpp would have decoded anyway, cut at a
 *   pause instead of wherever thirty seconds fell.
 * - **The pause after the last word is left out** where nothing in it could be
 *   speech ([SpeechActivity.trimmedEnd]).
 *
 * The WAV file stays authoritative. A refused frame, a failed or empty
 * decode, or a gain that drifted between chunks makes the result unsafe and
 * the caller decodes the WAV as before.
 *
 * @param detector made once, on the consuming coroutine, which owns it. Null
 *   records without decoding early or trimming: the session then decodes the
 *   whole recording at Stop, as the WAV path would.
 * @param decode one complete, already-levelled chunk at a time; cancellation
 *   must stop the native decode.
 */
internal class WhisperIncrementalSession(
    scope: CoroutineScope,
    private val prepare: suspend () -> Unit,
    private val detector: () -> SpeechActivityDetector?,
    private val decode: suspend (FloatArray) -> LocalTranscription,
    private val commitSamples: Int = COMMIT_SECONDS * SpeechActivity.SAMPLE_RATE,
) : LocalIncrementalSession {
    private class Frame(val samples: ShortArray, val underCue: Boolean)

    private val accepting = AtomicBoolean(true)
    private val frames = Channel<Frame>(capacity = MAX_RECORDING_FRAMES)
    private val result: Deferred<LocalIncrementalResult> =
        scope.async(Dispatchers.Default) { runSafely() }

    init {
        result.invokeOnCompletion { accepting.set(false) }
    }

    override fun offer(frame: ShortArray, underCue: Boolean): Boolean =
        accepting.get() && frames.trySend(Frame(frame, underCue)).isSuccess

    /**
     * Waits for the answer. The session runs in a scope that outlives the
     * dictation, so a caller cancelled while waiting -- a dictation cancelled
     * after Stop -- cancels the session too: otherwise the discarded decode
     * keeps whisper.cpp busy and the next dictation waits behind it.
     */
    override suspend fun finish(): LocalIncrementalResult {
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

    private suspend fun runSafely(): LocalIncrementalResult {
        val listener = try {
            prepare()
            detector()
        } catch (error: CancellationException) {
            throw error
        } catch (error: Throwable) {
            return LocalIncrementalResult(LocalTranscription(""), processingError = error)
        }
        return try {
            supervisorScope { Listening(this, listener).run() }
        } catch (error: CancellationException) {
            throw error
        } catch (error: Throwable) {
            LocalIncrementalResult(LocalTranscription(""), processingError = error)
        } finally {
            listener?.close()
        }
    }

    /** One decode of the audio from [start] to [end], in recording samples. */
    private class Decode(
        val start: Int,
        val end: Int,
        /** Only for a chunk after the first: the first is levelled on its own audio. */
        val gain: Float,
        val commit: Boolean,
        val job: Deferred<LocalTranscription>,
    )

    /** The state of one dictation, confined to the consuming coroutine. */
    private inner class Listening(
        private val decodes: CoroutineScope,
        private val listener: SpeechActivityDetector?,
    ) {
        /** Audio not yet committed, from [offset] in the recording. */
        private var audio = FloatArray(INITIAL_SAMPLES)
        private var size = 0
        private var offset = 0
        /** Captured while the start cue sounded: the level is measured after them. */
        private var cueSamples = 0
        private val runningLevel = SpeechAudioConditioning.RunningLevel()
        private val levels = SpeechActivity.FrameLevels()
        private val regions = ArrayList<SpeechRegion>()

        private var committed: LocalTranscription? = null
        private val gains = ArrayList<Float>()
        private var droppedAudibleChunk = false
        private var running: Decode? = null
        /** The latest pause not yet decoded, in recording samples. */
        private var pendingEnd: Int? = null
        /** The last early decode that finished, kept for Stop to reuse. */
        private var early: Pair<Decode, LocalTranscription>? = null

        private val recorded: Int get() = offset + size

        suspend fun run(): LocalIncrementalResult {
            for (frame in frames) {
                take(frame)
                collect()
            }
            return finish()
        }

        private fun take(frame: Frame) {
            val incoming = FloatArray(frame.samples.size) { frame.samples[it] / 32_768f }
            append(incoming)
            // The silence evidence covers every frame, the cue's included: a
            // short reply said over the tone is decoded, so it must not be
            // judged on the audio after it alone. An audible cue therefore
            // never reads as near silence, and the guard leaves it alone.
            levels.append(incoming)
            if (frame.underCue) {
                cueSamples += incoming.size
            } else {
                for (value in incoming) runningLevel.append(value)
            }
            // The tone is the app's, not the speaker's: the detector hears
            // silence in its place, so the regions stay in recording samples.
            val closed = listener?.accept(if (frame.underCue) FloatArray(incoming.size) else incoming).orEmpty()
            if (closed.isEmpty()) return
            regions += closed
            pendingEnd = minOf(closed.last().end + SpeechActivity.TAIL_PADDING_SAMPLES, recorded)
            startPending()
        }

        /** Takes a finished decode's answer, then starts the latest pause's. */
        private suspend fun collect() {
            val decode = running ?: return
            if (!decode.job.isCompleted) return
            running = null
            settle(decode)
            startPending()
        }

        private suspend fun settle(decode: Decode) {
            val transcription = try {
                decode.job.await()
            } catch (error: CancellationException) {
                if (decode.commit) throw error
                return
            } catch (error: Throwable) {
                // An early decode is only ever a head start; a committed chunk
                // is part of the transcript and its loss is the result's.
                if (decode.commit) throw error
                return
            }
            if (!decode.commit) {
                early = decode to transcription
                return
            }
            commit(decode, transcription)
        }

        private fun commit(decode: Decode, transcription: LocalTranscription) {
            if (transcription.text.isBlank()) droppedAudibleChunk = true
            committed = committed?.let { join(it, transcription) } ?: transcription
            gains += decode.gain
            discardBefore(decode.end)
            early = null
        }

        private fun startPending() {
            val end = pendingEnd ?: return
            if (running != null) return
            pendingEnd = null
            if (end <= offset) return
            val length = end - offset
            val commit = length >= commitSamples && end < recorded && SeamRepair.isPause(audio.copyOf(size), length)
            // Past one Whisper window with no pause to commit at, an early
            // decode would re-read more than it saves; Stop decodes it.
            if (!commit && length > MAX_EARLY_SAMPLES) return
            running = launch(offset, end, commit)
        }

        private fun launch(start: Int, end: Int, commit: Boolean): Decode {
            val chunk = audio.copyOf(end - start)
            val gain = gainFor(chunk, start)
            // Levelled here, on the coroutine that owns the running level.
            val input = level(chunk, start)
            val job = decodes.async(Dispatchers.Default) { decode(input) }
            return Decode(start, end, gain, commit, job)
        }

        /**
         * The first chunk is levelled as the WAV path levels a whole recording
         * -- one gain from its own speech, measured after the cue -- so a
         * dictation decoded in one piece gets exactly the gain it always did.
         * Later chunks take the gain of everything heard so far, so a final
         * chunk that is mostly pause is not levelled up into noise.
         */
        private fun level(chunk: FloatArray, start: Int): FloatArray =
            if (start == 0) {
                SpeechAudioConditioning.condition(chunk, cueSamples.conditioningStart())
            } else {
                SpeechAudioConditioning.conditionStreaming(chunk, runningLevel.level)
            }

        private fun gainFor(chunk: FloatArray, start: Int): Float =
            if (start == 0) {
                SpeechAudioConditioning.gainFor(
                    SpeechAudioConditioning.speechLevel(
                        chunk,
                        cueSamples.conditioningStart().coerceAtMost(chunk.size),
                    ),
                )
            } else {
                SpeechAudioConditioning.gainFor(runningLevel.level)
            }

        private suspend fun finish(): LocalIncrementalResult {
            pendingEnd = null
            if (listener != null) regions += listener.finish()
            // A chunk being committed is part of the transcript: wait for it.
            running?.takeIf { it.commit }?.let { decode ->
                running = null
                settle(decode)
            }
            val remaining = audio.copyOf(size)
            val end = if (listener == null) {
                size
            } else {
                SpeechActivity.trimmedEnd(
                    remaining,
                    SpeechActivity.regions(regions, offset),
                    speechBefore = offset > 0 && regions.any { it.end <= offset },
                ) ?: size
            }
            val target = offset + end
            val gain = if (end > 0) gainFor(remaining.copyOf(end), offset) else 0f

            fun matches(decode: Decode) =
                decode.start == offset && decode.end == target && (offset == 0 || decode.gain == gain)

            // The decode of exactly this audio is waited for, since it is
            // producing the answer; one of anything else is stopped, since
            // nothing will read it.
            running?.let { decode ->
                running = null
                if (matches(decode)) settle(decode) else decode.job.cancel()
            }
            var reused = false
            val last: LocalTranscription? = when {
                end <= 0 -> null
                early?.let { matches(it.first) } == true -> {
                    reused = true
                    gains += early!!.first.gain
                    early!!.second
                }
                else -> {
                    gains += gain
                    decode(level(remaining.copyOf(end), offset))
                }
            }
            if (last != null && last.text.isBlank() && committed != null) droppedAudibleChunk = true
            val transcription = when {
                committed == null -> last ?: LocalTranscription("")
                last == null -> committed!!
                else -> join(committed!!, last)
            }
            val lowest = gains.filter { it > 0f }.minOrNull()
            val highest = gains.maxOrNull()
            return LocalIncrementalResult(
                transcription = transcription.copy(text = transcription.text.trim()),
                droppedAudibleChunk = droppedAudibleChunk,
                conditioningChanged = lowest != null && highest != null && highest / lowest > MAX_GAIN_DRIFT,
                // Unconfirmed only on positive evidence of silence: the
                // detector closed no region of speech *and* the capture itself
                // is near silence throughout.
                speech = HallucinationGuard.Speech.of(
                    detectorRan = listener != null,
                    heardSpeech = regions.isNotEmpty() || !SpeechActivity.isNearSilenceLevels(levels.toFloatArray()),
                ),
                reusedEarlyDecode = reused,
                trimmedMillis = (size - end) * 1_000 / SpeechActivity.SAMPLE_RATE,
            )
        }

        private fun append(samples: FloatArray) {
            if (size + samples.size > audio.size) {
                audio = audio.copyOf(maxOf(size + samples.size, audio.size * 2))
            }
            samples.copyInto(audio, size)
            size += samples.size
        }

        private fun discardBefore(recordingSample: Int) {
            val count = (recordingSample - offset).coerceIn(0, size)
            audio.copyInto(audio, 0, count, size)
            size -= count
            offset += count
        }
    }

    internal companion object {
        /** How much not-yet-committed audio makes the next pause a chunk boundary. */
        const val COMMIT_SECONDS = 20

        /** One Whisper window: past it, an early decode is left to Stop. */
        const val MAX_EARLY_SAMPLES = 30 * SpeechActivity.SAMPLE_RATE

        /** As [SherpaIncrementalSession]: 6 dB of drift across chunks sends the caller to the WAV. */
        const val MAX_GAIN_DRIFT = 2f

        private const val INITIAL_SAMPLES = 10 * SpeechActivity.SAMPLE_RATE

        // AudioCapture emits one 100 ms frame; no recording outlasts the
        // longest length Settings offers. A margin of ten seconds on top.
        // The channel allocates as it fills, not up front.
        val MAX_RECORDING_FRAMES = (MaximumRecordingLength.LONGEST.millis / 100).toInt() + 100

        /**
         * Where the level is measured from: past the cue and the frame that
         * may still hold its tail, as `CueTiming.conditioningStartSample`
         * tells the WAV path.
         */
        fun Int.conditioningStart(): Int = if (this > 0) this + SpeechActivity.SAMPLE_RATE / 10 else 0

        /** Two chunks of one dictation, in order. Cut in pauses, so nothing to de-duplicate or mend. */
        fun join(left: LocalTranscription, right: LocalTranscription): LocalTranscription {
            val language = left.language.ifEmpty { right.language }
            return LocalTranscription(
                text = SherpaTranscriptMerger.append(
                    left.text,
                    right.text,
                    deduplicateOverlap = false,
                    cutInSpeech = false,
                    language = language,
                ),
                language = language,
                confidence = left.confidence.merging(right.confidence),
            )
        }
    }
}
