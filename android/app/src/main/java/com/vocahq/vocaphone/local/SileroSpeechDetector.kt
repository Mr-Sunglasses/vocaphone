package com.vocahq.vocaphone.local

import android.content.res.AssetManager
import com.k2fsa.sherpa.onnx.SileroVadModelConfig
import com.k2fsa.sherpa.onnx.Vad
import com.k2fsa.sherpa.onnx.VadModelConfig

/**
 * Silero VAD through the sherpa-onnx runtime the `full` and `x` flavors already
 * ship for their own models. Mirrors iOS's `SileroSpeechDetector`.
 *
 * The model is 644 KB, MIT-licensed, and ships in the APK (`assets/vad/`,
 * merged by those two flavors only), so it works with every on-device model,
 * Whisper included, whether or not a sherpa model was ever downloaded. The
 * `fdroid` flavor has no sherpa-onnx, so it has no detector, and decodes
 * exactly as it did before there was one.
 */
internal class SileroSpeechDetector private constructor(private val vad: Vad) : SpeechActivityDetector {

    override fun accept(samples: FloatArray): List<SpeechRegion> {
        if (samples.isEmpty()) return emptyList()
        vad.acceptWaveform(samples)
        return drain()
    }

    override fun finish(): List<SpeechRegion> {
        vad.flush()
        return drain()
    }

    override fun close() = vad.release()

    private fun drain(): List<SpeechRegion> {
        val regions = ArrayList<SpeechRegion>(1)
        while (!vad.empty()) {
            val segment = vad.front()
            vad.pop()
            val start = segment.start.toInt()
            val end = start + segment.samples.size
            if (end > start) regions += SpeechRegion(start, end)
        }
        return regions
    }

    companion object {
        /** The asset's name, at the root of the APK's assets. */
        const val ASSET = "silero_vad.onnx"

        /**
         * The bundled model, pinned like the downloaded ones: the sherpa-onnx
         * `asr-models` release asset (Silero VAD v4, re-exported by sherpa-onnx
         * for its runtime), by size and SHA-256. `SileroVadPinTest` checks the
         * file in `assets/vad/` against both.
         */
        const val SOURCE_URL = "https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/silero_vad.onnx"
        const val SIZE_BYTES = 643_854L
        const val SHA256 = "9e2449e1087496d8d4caba907f23e0bd3f78d91fa552479bb9c23ac09cbb1fd6"

        /**
         * A detector, or null where there is none to be had: a build without
         * sherpa-onnx, an ABI it was not built for, a missing asset, or a model
         * that will not load. Callers then carry on exactly as they did before
         * there was a detector.
         */
        fun create(assets: AssetManager): SpeechActivityDetector? {
            if (!LocalModelCatalog.sherpaAvailable) return null
            // sherpa-onnx ends the process over a model it cannot open rather
            // than returning an error, so a missing asset never reaches it.
            val present = runCatching { assets.open(ASSET).use { it.read() >= 0 } }.getOrDefault(false)
            if (!present) return null
            return runCatching {
                SileroSpeechDetector(
                    Vad(
                        assetManager = assets,
                        config = VadModelConfig(
                            sileroVadModelConfig = SileroVadModelConfig(
                                model = ASSET,
                                threshold = SpeechActivity.THRESHOLD,
                                minSilenceDuration = SpeechActivity.PAUSE_SECONDS,
                                minSpeechDuration = SpeechActivity.MINIMUM_SPEECH_SECONDS,
                                windowSize = 512,
                                maxSpeechDuration = SpeechActivity.MAXIMUM_SPEECH_SECONDS,
                            ),
                            sampleRate = SpeechActivity.SAMPLE_RATE,
                            numThreads = 1,
                        ),
                    ),
                )
            }.getOrNull()
        }
    }
}
