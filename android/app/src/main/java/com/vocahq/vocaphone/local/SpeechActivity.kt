package com.vocahq.vocaphone.local

import kotlin.math.sqrt

/**
 * A stretch of a recording a voice activity detector heard as speech, in
 * samples at 16 kHz counted from the start of what the detector was fed.
 */
internal data class SpeechRegion(val start: Int, val end: Int)

/**
 * Finds speech in audio fed to it in recording order.
 *
 * A region is only reported once the pause after it has lasted
 * [SpeechActivity.PAUSE_SECONDS], so being told about one is being told that
 * the speaker has stopped, at least for now. [SileroSpeechDetector] is the real
 * one; tests stand in their own. Not thread-safe: one detector belongs to one
 * dictation's consuming coroutine.
 */
internal interface SpeechActivityDetector {
    /** The regions that closed while taking [samples]. */
    fun accept(samples: FloatArray): List<SpeechRegion>

    /** Closes a region still open at the end of the recording and returns whatever was left. */
    fun finish(): List<SpeechRegion>

    /** Frees the native detector. Called once, after [finish] or instead of it. */
    fun close() {}
}

/**
 * What the dictation paths do with the detector's answers. Mirrors
 * `SpeechActivity.swift`.
 *
 * Two things, and neither of them is deciding what to throw away on the
 * detector's word alone:
 *
 * - **Deciding when to start decoding.** A closed region means the speaker has
 *   paused. A model decoding the recording *then* has, very often, the finished
 *   transcript waiting by the time Stop is tapped -- people stop talking a
 *   moment before they reach for the button.
 * - **Trimming the tail.** The pause after the last word, and whatever the
 *   phone heard while the user reached for Stop, is audio a model is paid to
 *   read and that Whisper, given nothing to hear, fills with "Thank you." It is
 *   only cut when the detector heard nothing there *and* nothing in it rises
 *   above the room's own noise floor for as long as a word, so a last word the
 *   detector missed is kept however quietly it was said.
 */
internal object SpeechActivity {
    const val SAMPLE_RATE = SherpaLongAudio.SAMPLE_RATE

    /**
     * How long a pause has to last before the speech before it counts as
     * finished. Long enough that a breath between words is not a pause; short
     * enough that the early decode has started before a thumb reaches Stop.
     */
    const val PAUSE_SECONDS = 0.5f

    /** A sound shorter than this is not speech: a click, a knock. */
    const val MINIMUM_SPEECH_SECONDS = 0.25f

    /** Silero's own default, and the one sherpa-onnx's examples use. */
    const val THRESHOLD = 0.5f

    /**
     * Longer than any window a model decodes, so the detector never raises its
     * own threshold to force a split mid-sentence.
     */
    const val MAXIMUM_SPEECH_SECONDS = 30f

    /**
     * Kept after the last word. A word's tail -- a trailing "s", a released
     * "t" -- is quieter than its body and can fall under the detector's
     * threshold, so the cut is never at the edge of what it heard. Shorter than
     * [PAUSE_SECONDS], so everything up to it has been captured by the time a
     * region is reported, and a cut there lies inside the pause.
     */
    const val TAIL_PADDING_SAMPLES = SAMPLE_RATE * 2 / 5

    /** RMS of a frame no speech reaches, however soft: about -54 dBFS. */
    const val NEAR_SILENCE_LEVEL = 0.002f

    private const val FRAME_SAMPLES = SAMPLE_RATE / 20

    /**
     * How far above the room's floor a frame has to be to be heard as more
     * than the room: steady noise sits at about 1.06 times its floor, speech
     * at 12 to 16 times.
     */
    private const val STAND_OUT = 2.5f

    /**
     * Keeps a recording of near digital silence, whose floor is zero, from
     * hearing every frame as standing out.
     */
    private const val MINIMUM_STAND_OUT_LEVEL = 0.001f

    /** 150 ms of frames standing out. */
    private const val SPEECH_FRAMES = 3

    /**
     * Where a recording can end without losing anything anyone said, or null
     * to keep all of it.
     *
     * The tail after the detector's last word is only cut when its level shows
     * it holds no speech -- not merely no *loud* speech. A final word said
     * quieter than the rest, after a pause, can fall under the detector and
     * would also fall under any bar set against the speech before it, so the
     * bar is the room instead: the recording's own floor, the quietest tenth of
     * its 50 ms frames. Three frames standing out -- 150 ms, shorter than any
     * word -- keep the tail whole.
     *
     * @param samples the recording, or the part of it still to be decoded.
     * @param size how much of [samples] is the recording.
     * @param regions speech the detector found, relative to [samples].
     * @param speechBefore the detector heard speech before [samples] began:
     *   the earlier part of the recording was decoded already. With no region
     *   in [samples] themselves, all of them are the pause after that speech,
     *   and are cut on the same test -- otherwise the seconds of room tone
     *   before a tap on Stop go to the model alone, levelled up, and come back
     *   as "Thank you."
     */
    fun trimmedEnd(
        samples: FloatArray,
        regions: List<SpeechRegion>,
        size: Int = samples.size,
        speechBefore: Boolean = false,
    ): Int? {
        // A detector that heard no speech anywhere is a detector that cannot
        // be trusted with this recording -- a whisper, a far-off microphone --
        // and the whole thing goes to the model exactly as it did before.
        val lastEnd = regions.maxOfOrNull { it.end }
            ?: if (speechBefore) -TAIL_PADDING_SAMPLES else return null
        val end = (lastEnd + TAIL_PADDING_SAMPLES).coerceIn(0, size)
        // Less than a frame to gain is not worth a decision.
        if (size - end < SAMPLE_RATE / 10) return null
        val levels = frameLevels(samples, size)
        if (levels.isEmpty()) return null
        val threshold = standOutThreshold(levels)
        val firstTailFrame = (end / FRAME_SAMPLES).coerceAtMost(levels.size)
        var standing = 0
        for (index in firstTailFrame until levels.size) if (levels[index] >= threshold) standing++
        return if (standing < SPEECH_FRAMES) end else null
    }

    /**
     * Whether [samples] is positive evidence that no one spoke: a recording of
     * at least a second, every 50 ms frame of it below [NEAR_SILENCE_LEVEL],
     * and nothing rising above the room's own floor for as long as a word. The
     * detector needs 250 ms of speech, so its silence alone proves nothing: a
     * short or soft "Bye" can fall under it. That reply still breaks one of
     * these three, and is kept.
     */
    fun isNearSilence(samples: FloatArray, from: Int = 0, size: Int = samples.size): Boolean =
        size - from >= SAMPLE_RATE && isNearSilenceLevels(frameLevels(samples, size, from))

    /** [isNearSilence] for a recording already measured in 50 ms frames ([FrameLevels]). */
    fun isNearSilenceLevels(levels: FloatArray): Boolean {
        if (levels.size < SAMPLE_RATE / FRAME_SAMPLES) return false
        val loudest = levels.maxOrNull() ?: return false
        if (loudest >= NEAR_SILENCE_LEVEL) return false
        val threshold = standOutThreshold(levels)
        return levels.count { it >= threshold } < SPEECH_FRAMES
    }

    /**
     * [regions], moved to be relative to a buffer that begins [offset] samples
     * into the recording, keeping only what reaches into it.
     */
    fun regions(regions: List<SpeechRegion>, from: Int): List<SpeechRegion> =
        regions.mapNotNull { region ->
            if (region.end <= from) null else SpeechRegion((region.start - from).coerceAtLeast(0), region.end - from)
        }

    /**
     * The 50 ms frame levels of a recording that arrives in pieces, so a long
     * dictation can be judged by [isNearSilence] without keeping its audio.
     */
    class FrameLevels {
        private var levels = FloatArray(INITIAL_FRAMES)
        private var count = 0
        private var sum = 0.0
        private var filled = 0

        fun append(samples: FloatArray) {
            for (sample in samples) {
                sum += sample * sample
                if (++filled == FRAME_SAMPLES) {
                    if (count == levels.size) levels = levels.copyOf(levels.size * 2)
                    levels[count++] = sqrt(sum / FRAME_SAMPLES).toFloat()
                    sum = 0.0
                    filled = 0
                }
            }
        }

        fun toFloatArray(): FloatArray = levels.copyOf(count)

        private companion object {
            const val INITIAL_FRAMES = 20 * 60
        }
    }

    private fun standOutThreshold(levels: FloatArray): Float {
        val floor = levels.sortedArray()[levels.size / 10]
        return maxOf(floor * STAND_OUT, MINIMUM_STAND_OUT_LEVEL)
    }

    private fun frameLevels(samples: FloatArray, size: Int, from: Int = 0): FloatArray {
        val count = ((size - from) / FRAME_SAMPLES).coerceAtLeast(0)
        return FloatArray(count) { frame ->
            val start = from + frame * FRAME_SAMPLES
            var sum = 0.0
            for (index in start until start + FRAME_SAMPLES) sum += samples[index] * samples[index]
            sqrt(sum / FRAME_SAMPLES).toFloat()
        }
    }
}
