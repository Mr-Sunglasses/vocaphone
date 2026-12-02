package com.vocahq.vocaphone.audio

import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.sin
import kotlin.math.sqrt
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Shared voice messages arrive at 48 kHz (Opus), 44.1 kHz (MP3, M4A), 8 kHz
 * (phone-call recordings) and in stereo; the engines take 16 kHz mono.
 */
class SharedAudioResamplingTest {

    private fun tone(hz: Double, rate: Int, seconds: Double, amplitude: Float = 0.5f): FloatArray =
        FloatArray((rate * seconds).toInt()) { (amplitude * sin(2 * PI * hz * it / rate)).toFloat() }

    private fun resample(input: FloatArray, from: Int, to: Int, block: Int = input.size): FloatArray {
        val resampler = StreamingResampler(from, to)
        val parts = mutableListOf<FloatArray>()
        var offset = 0
        while (offset < input.size) {
            val count = minOf(block, input.size - offset)
            parts += resampler.process(input.copyOfRange(offset, offset + count))
            offset += count
        }
        parts += resampler.flush()
        return parts.fold(FloatArray(0)) { all, part -> all + part }
    }

    /** RMS of the middle of a signal, away from the edges the kernel pads. */
    private fun rms(samples: FloatArray): Double {
        val middle = samples.copyOfRange(samples.size / 4, samples.size * 3 / 4)
        return sqrt(middle.sumOf { it.toDouble() * it } / middle.size)
    }

    /** Correlation with a reference tone at [hz]: how much of it survived. */
    private fun matches(samples: FloatArray, hz: Double, rate: Int): Double {
        val reference = tone(hz, rate, samples.size.toDouble() / rate, 1f)
        val start = samples.size / 4
        val end = samples.size * 3 / 4
        var dot = 0.0
        var energy = 0.0
        var referenceEnergy = 0.0
        for (index in start until end) {
            dot += samples[index] * reference[index]
            energy += samples[index].toDouble() * samples[index]
            referenceEnergy += reference[index].toDouble() * reference[index]
        }
        return abs(dot) / sqrt(energy * referenceEnergy)
    }

    @Test
    fun `48 kHz becomes 16 kHz with the length and the speech band kept`() {
        val input = tone(440.0, 48_000, 1.0)
        val output = resample(input, 48_000, 16_000)
        assertEquals(16_000, output.size)
        assertEquals(rms(input), rms(output), 0.01)
        assertTrue(matches(output, 440.0, 16_000) > 0.99)
    }

    @Test
    fun `44_1 kHz becomes 16 kHz`() {
        val input = tone(1_000.0, 44_100, 2.0)
        val output = resample(input, 44_100, 16_000)
        assertEquals(32_000, output.size)
        assertEquals(rms(input), rms(output), 0.01)
        assertTrue(matches(output, 1_000.0, 16_000) > 0.99)
    }

    @Test
    fun `8 kHz is upsampled without losing the tone`() {
        val input = tone(300.0, 8_000, 1.0)
        val output = resample(input, 8_000, 16_000)
        assertEquals(16_000, output.size)
        assertEquals(rms(input), rms(output), 0.01)
        assertTrue(matches(output, 300.0, 16_000) > 0.99)
    }

    @Test
    fun `content above the new Nyquist frequency is filtered out rather than folded back`() {
        // 12 kHz would alias to 4 kHz, in the middle of the speech band.
        val output = resample(tone(12_000.0, 48_000, 1.0), 48_000, 16_000)
        assertTrue("aliased energy ${rms(output)}", rms(output) < 0.01)
    }

    @Test
    fun `16 kHz passes through unchanged`() {
        val input = tone(440.0, 16_000, 0.5)
        assertArrayEquals(input, resample(input, 16_000, 16_000, block = 1_000), 0f)
    }

    @Test
    fun `block size does not change the output`() {
        val input = tone(523.0, 48_000, 0.7)
        val whole = resample(input, 48_000, 16_000)
        // Decoders hand over odd-sized buffers; Opus frames are 960 samples.
        assertArrayEquals(whole, resample(input, 48_000, 16_000, block = 960), 1e-6f)
        assertArrayEquals(whole, resample(input, 48_000, 16_000, block = 7), 1e-6f)
        val odd = tone(523.0, 44_100, 0.7)
        assertArrayEquals(resample(odd, 44_100, 16_000), resample(odd, 44_100, 16_000, block = 1_153), 1e-6f)
    }

    @Test
    fun `empty input produces nothing`() {
        assertEquals(0, resample(FloatArray(0), 48_000, 16_000).size)
    }

    @Test
    fun `stereo PCM16 is averaged to mono`() {
        val stereo = shortArrayOf(16_384, -16_384, 32_767, 32_767, 0, 8_192)
        val mono = SharedAudioPcm.downmixPcm16(stereo, stereo.size, channels = 2)
        assertArrayEquals(floatArrayOf(0f, 32_767f / 32_768f, 0.125f), mono, 1e-6f)
    }

    @Test
    fun `a partial trailing frame is dropped`() {
        val mono = SharedAudioPcm.downmixPcm16(shortArrayOf(100, 100, 100), 3, channels = 2)
        assertEquals(1, mono.size)
    }

    @Test
    fun `float PCM is averaged to mono`() {
        val mono = SharedAudioPcm.downmixFloat(floatArrayOf(0.5f, 0.25f, 0f, -0.5f, 1f, 1f), 6, channels = 3)
        assertArrayEquals(floatArrayOf(0.25f, 0.5f), mono, 1e-6f)
    }

    @Test
    fun `conversion back to PCM16 clamps overshoot`() {
        // Sinc resampling can ring slightly past full scale on a clipped input.
        val pcm = SharedAudioPcm.toPcm16(floatArrayOf(1.2f, -1.2f, 0.5f, 0f))
        assertArrayEquals(shortArrayOf(32_767, -32_768, 16_383, 0), pcm)
    }
}
