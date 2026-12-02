package com.vocahq.vocaphone.local

import kotlin.math.abs

/**
 * A stand-in for Silero in tests: 100 ms blocks louder than [threshold] are
 * speech, and a region closes once [SpeechActivity.PAUSE_SECONDS] of quieter
 * blocks follow it, as Silero reports one. Blocks are counted from the first
 * sample fed, like the real detector's regions.
 */
internal class LoudnessSpeechDetector(private val threshold: Float = 0.05f) : SpeechActivityDetector {
    private val block = SpeechActivity.SAMPLE_RATE / 10
    private val pauseBlocks = (SpeechActivity.PAUSE_SECONDS * 10).toInt()
    private var fed = 0
    private var pending = FloatArray(0)
    private var speechStart = -1
    private var speechEnd = -1
    private var quietBlocks = 0
    var closed = false
        private set
    val heard = ArrayList<FloatArray>()

    override fun accept(samples: FloatArray): List<SpeechRegion> {
        heard += samples.copyOf()
        pending += samples
        val regions = ArrayList<SpeechRegion>()
        while (pending.size >= block) {
            val loud = pending.take(block).maxOf { abs(it) } > threshold
            val start = fed
            fed += block
            pending = pending.copyOfRange(block, pending.size)
            if (loud) {
                if (speechStart < 0) speechStart = start
                speechEnd = fed
                quietBlocks = 0
            } else if (speechStart >= 0 && ++quietBlocks >= pauseBlocks) {
                regions += SpeechRegion(speechStart, speechEnd)
                speechStart = -1
                quietBlocks = 0
            }
        }
        return regions
    }

    override fun finish(): List<SpeechRegion> {
        if (speechStart < 0) return emptyList()
        return listOf(SpeechRegion(speechStart, speechEnd)).also { speechStart = -1 }
    }

    override fun close() {
        closed = true
    }
}
