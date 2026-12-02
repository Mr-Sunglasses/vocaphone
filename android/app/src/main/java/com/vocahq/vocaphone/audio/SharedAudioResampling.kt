package com.vocahq.vocaphone.audio

import kotlin.math.PI
import kotlin.math.ceil
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.min
import kotlin.math.sin

/**
 * Turns whatever a shared audio file decodes to into the one format the
 * engines take: 16 kHz mono floats ([CaptureFormat]). Pure arithmetic, so the
 * JVM tests cover it without a codec.
 */
object SharedAudioPcm {

    /** Interleaved PCM16 frames averaged to one channel, scaled to -1…1. */
    fun downmixPcm16(interleaved: ShortArray, count: Int, channels: Int): FloatArray {
        require(channels >= 1) { "A decoder reported $channels channels." }
        val frames = count / channels
        val mono = FloatArray(frames)
        for (frame in 0 until frames) {
            var sum = 0f
            val base = frame * channels
            for (channel in 0 until channels) sum += interleaved[base + channel]
            mono[frame] = sum / channels / 32_768f
        }
        return mono
    }

    /** Interleaved float frames (PCM_FLOAT decoders) averaged to one channel. */
    fun downmixFloat(interleaved: FloatArray, count: Int, channels: Int): FloatArray {
        require(channels >= 1) { "A decoder reported $channels channels." }
        val frames = count / channels
        val mono = FloatArray(frames)
        for (frame in 0 until frames) {
            var sum = 0f
            val base = frame * channels
            for (channel in 0 until channels) sum += interleaved[base + channel]
            mono[frame] = sum / channels
        }
        return mono
    }

    /** Clamped to PCM16 for the WAV the engines and the gateway read. */
    fun toPcm16(samples: FloatArray, count: Int = samples.size, into: ShortArray = ShortArray(count)): ShortArray {
        for (index in 0 until count) {
            into[index] = (samples[index] * 32_767f).coerceIn(-32_768f, 32_767f).toInt().toShort()
        }
        return into
    }
}

/**
 * Windowed-sinc sample-rate conversion, fed a block at a time so an hour of
 * 48 kHz audio never has to sit in memory at its source rate.
 *
 * Downsampling lowers the cutoff to the new Nyquist frequency first: a voice
 * message at 48 kHz has energy above 8 kHz, and linear interpolation would
 * fold it back into the speech band as noise the model then tries to read.
 * The kernel is tabulated once, so each output sample is a short dot product.
 *
 * The output of feeding a signal in any block sizes and then calling [flush]
 * is identical, and holds `ceil(inputSamples * toRate / fromRate)` samples.
 */
class StreamingResampler(private val fromRate: Int, private val toRate: Int) {

    init {
        require(fromRate > 0 && toRate > 0) { "Sample rates must be positive: $fromRate → $toRate." }
    }

    private val passthrough = fromRate == toRate
    private val cutoff = min(1.0, toRate.toDouble() / fromRate)

    /** Input samples either side of an output that the kernel reaches. */
    private val halfWidth = ceil(ZERO_CROSSINGS / cutoff).toInt()

    private val kernel = FloatArray(halfWidth * TABLE_RESOLUTION + 2) { index ->
        val x = index.toDouble() / TABLE_RESOLUTION
        if (x >= halfWidth) 0f else (cutoff * sinc(cutoff * x) * blackman(x / halfWidth)).toFloat()
    }

    private var buffer = FloatArray(8_192)

    /** Absolute index of `buffer[0]` in the input stream. */
    private var bufferStart = 0L
    private var buffered = 0
    private var received = 0L
    private var produced = 0L
    private var flushed = false

    /** Converts what it can of [input] now; the tail waits for more or for [flush]. */
    fun process(input: FloatArray, count: Int = input.size): FloatArray {
        check(!flushed) { "The resampler was already flushed." }
        if (passthrough) {
            received += count
            produced += count
            return input.copyOf(count)
        }
        append(input, count)
        return drain(final = false)
    }

    /** Everything still owed, treating the input past its end as silence. */
    fun flush(): FloatArray {
        check(!flushed) { "The resampler was already flushed." }
        flushed = true
        return if (passthrough) FloatArray(0) else drain(final = true)
    }

    private fun append(input: FloatArray, count: Int) {
        if (buffered + count > buffer.size) {
            buffer = buffer.copyOf(maxOf(buffer.size * 2, buffered + count))
        }
        input.copyInto(buffer, buffered, 0, count)
        buffered += count
        received += count
    }

    private fun drain(final: Boolean): FloatArray {
        val limit = if (final) outputLength(received) else Long.MAX_VALUE
        var out = FloatArray(64)
        var written = 0
        while (produced < limit) {
            val time = produced.toDouble() * fromRate / toRate
            val center = floor(time).toLong()
            if (!final && center + halfWidth >= received) break
            if (written == out.size) out = out.copyOf(out.size * 2)
            out[written++] = sampleAt(time, center)
            produced++
        }
        discardConsumed()
        return out.copyOf(written)
    }

    private fun sampleAt(time: Double, center: Long): Float {
        var sum = 0f
        val first = maxOf(center - halfWidth + 1, 0L)
        val last = minOf(center + halfWidth, received - 1)
        var index = first
        while (index <= last) {
            val distance = kotlin.math.abs(time - index)
            val position = distance * TABLE_RESOLUTION
            val whole = position.toInt()
            if (whole < kernel.size - 1) {
                val fraction = (position - whole).toFloat()
                val weight = kernel[whole] + (kernel[whole + 1] - kernel[whole]) * fraction
                sum += buffer[(index - bufferStart).toInt()] * weight
            }
            index++
        }
        return sum
    }

    /** Drops input no later output can reach. */
    private fun discardConsumed() {
        val nextCenter = floor(produced.toDouble() * fromRate / toRate).toLong()
        val keepFrom = (nextCenter - halfWidth + 1).coerceAtLeast(bufferStart)
        val drop = (keepFrom - bufferStart).toInt().coerceAtMost(buffered)
        if (drop <= 0) return
        buffer.copyInto(buffer, 0, drop, buffered)
        buffered -= drop
        bufferStart += drop
    }

    private fun outputLength(inputLength: Long): Long =
        (inputLength * toRate + fromRate - 1) / fromRate

    private companion object {
        /** Zero crossings of the sinc kept each side: 8 is ample for speech. */
        const val ZERO_CROSSINGS = 8
        const val TABLE_RESOLUTION = 256

        fun sinc(x: Double): Double = if (x == 0.0) 1.0 else sin(PI * x) / (PI * x)

        /** Blackman window over -1…1, evaluated at |x|. */
        fun blackman(x: Double): Double = 0.42 + 0.5 * cos(PI * x) + 0.08 * cos(2 * PI * x)
    }
}
