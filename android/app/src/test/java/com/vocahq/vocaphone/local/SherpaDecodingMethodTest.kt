package com.vocahq.vocaphone.local

import com.vocahq.vocaphone.core.TranscriptionQuality
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * sherpa-onnx answers an unsupported decoding method with `exit(-1)`, so a
 * wrong value here is not a bad transcript — it is the app, or the keyboard,
 * disappearing. These are the tests that keep a quality setting from ever
 * reaching a family that cannot survive it.
 */
class SherpaDecodingMethodTest {

    @Test
    fun `every bundled family stays on its stable greedy decoder`() {
        SherpaFamily.entries.forEach { family ->
            TranscriptionQuality.entries.forEach { quality ->
                val method = family.decodingMethod(quality)
                assertEquals(
                    "$family must stay on greedy search at $quality",
                    SherpaFamily.GREEDY_SEARCH,
                    method,
                )
            }
        }
    }

    @Test
    fun `parakeet never enters the unstable NeMo TDT beam decoder`() {
        TranscriptionQuality.entries.forEach { quality ->
            assertEquals(
                "greedy_search",
                SherpaFamily.NEMO_TRANSDUCER.decodingMethod(quality),
            )
        }
    }

    @Test
    fun `tinyasr keeps its own capitals`() {
        assertFalse(SherpaFamily.TINY_ASR.transcribesInCapitals)
    }

    /**
     * With no type, sherpa-onnx looks for one in the encoder's metadata, and
     * answers a file without one (Kanaria's) with `exit(-1)`.
     */
    @Test
    fun `every transducer family names its model type`() {
        assertEquals("transducer", SherpaFamily.TINY_ASR.sherpaModelType)
        assertEquals("transducer", SherpaFamily.ZIPFORMER_TRANSDUCER.sherpaModelType)
        assertEquals("nemo_transducer", SherpaFamily.NEMO_TRANSDUCER.sherpaModelType)
        LocalModelCatalog.all
            .filter { model -> model.files.any { it.path.startsWith("joiner") } }
            .forEach { assertTrue(it.id, it.sherpaFamily?.sherpaModelType.orEmpty().isNotEmpty()) }
    }

    @Test
    fun `parakeet enables the upstream empty-result dither workaround`() {
        assertEquals(0.00003f, SherpaFamily.NEMO_TRANSDUCER.featureDither, 0f)
        SherpaFamily.entries
            .filterNot { it == SherpaFamily.NEMO_TRANSDUCER }
            .forEach { family -> assertEquals(0f, family.featureDither, 0f) }
    }

    @Test
    fun `every model in the catalog resolves to a method its family survives`() {
        val sherpaModels = LocalModelCatalog.all.filter { it.engine == LocalModelEngine.SHERPA_ONNX }
        assertTrue("the catalog should still ship sherpa models", sherpaModels.isNotEmpty())
        sherpaModels.forEach { model ->
            val family = requireNotNull(model.sherpaFamily) { "${model.id} has no family" }
            TranscriptionQuality.entries.forEach { quality ->
                val method = family.decodingMethod(quality)
                assertTrue(
                    "${model.id} would be sent $method, which $family cannot accept",
                    method == SherpaFamily.GREEDY_SEARCH || family.supportsBeamSearch,
                )
            }
        }
    }

    /**
     * The accuracy control reaches `decodingMethod` and `maxActivePaths`, and
     * greedy search reads neither. Letting it stay part of the loaded identity
     * rebuilds a several-hundred-megabyte graph to produce an identical one.
     */
    @Test
    fun `a greedy family builds the same recognizer at every accuracy setting`() {
        for (family in SherpaFamily.entries) {
            assertFalse(family.nativeConfigVariesWithQuality)
            for (quality in TranscriptionQuality.entries) {
                assertEquals(TranscriptionQuality.DEFAULT, family.effectiveQuality(quality))
            }
        }
    }

    @Test
    fun `changing accuracy alone does not reload a sherpa engine`() {
        for (quality in TranscriptionQuality.entries) {
            val effective = SherpaFamily.NEMO_TRANSDUCER.effectiveQuality(quality)
            assertFalse(
                shouldReloadLocalEngine(
                    engine = LocalModelEngine.SHERPA_ONNX,
                    loadedModelID = "parakeet",
                    requestedModelID = "parakeet",
                    loadedLanguage = "en",
                    requestedLanguage = "en",
                    loadedQuality = SherpaFamily.NEMO_TRANSDUCER
                        .effectiveQuality(TranscriptionQuality.FAST),
                    requestedQuality = effective,
                    languageIsBakedIn = false,
                ),
            )
        }
    }

    /** Everything else still invalidates it. */
    @Test
    fun `a different model still reloads`() {
        assertTrue(
            shouldReloadLocalEngine(
                engine = LocalModelEngine.SHERPA_ONNX,
                loadedModelID = "parakeet",
                requestedModelID = "canary",
                loadedLanguage = "en",
                requestedLanguage = "en",
                loadedQuality = TranscriptionQuality.DEFAULT,
                requestedQuality = TranscriptionQuality.DEFAULT,
            ),
        )
    }

    /**
     * The engine is recorded at the quality it is built at, so a streaming
     * window has to ask for the same. Asking with the raw setting rejected
     * every window of a dictation on Fast or Accurate and decoded the whole
     * file again after Finish.
     */
    @Test
    fun `an engine prepared at any accuracy serves its own streaming windows`() {
        val sherpaModels = LocalModelCatalog.all.filter { it.engine == LocalModelEngine.SHERPA_ONNX }
        assertTrue(sherpaModels.isNotEmpty())
        for (model in sherpaModels) {
            for (quality in TranscriptionQuality.entries) {
                assertTrue(
                    "${model.id} at $quality",
                    sherpaEngineStillLoaded(
                        model = model,
                        requestedLanguage = "en",
                        requestedQuality = quality,
                        requestedTranslateTo = "",
                        loadedModelID = model.id,
                        loadedLanguage = "en",
                        // What prepareEngine records for this request.
                        loadedQuality = model.loadedQuality(quality),
                        loadedTranslateTo = "",
                    ),
                )
            }
        }
    }

    @Test
    fun `a family without a language field serves windows under a relabelled language`() {
        val parakeet = requireNotNull(LocalModelCatalog.find("parakeet-tdt-0.6b-ultra"))
        assertTrue(
            sherpaEngineStillLoaded(
                model = parakeet,
                requestedLanguage = "de",
                requestedQuality = TranscriptionQuality.FAST,
                requestedTranslateTo = "",
                loadedModelID = parakeet.id,
                loadedLanguage = "auto",
                loadedQuality = TranscriptionQuality.DEFAULT,
                loadedTranslateTo = "",
            ),
        )
    }

    @Test
    fun `a reloaded engine still rejects the windows of the old dictation`() {
        val canary = requireNotNull(LocalModelCatalog.find("canary-180m-flash"))
        val parakeet = requireNotNull(LocalModelCatalog.find("parakeet-tdt-0.6b-ultra"))
        // Canary bakes the language in, so a different one is a different engine.
        assertFalse(
            sherpaEngineStillLoaded(
                model = canary,
                requestedLanguage = "de",
                requestedQuality = TranscriptionQuality.DEFAULT,
                requestedTranslateTo = "",
                loadedModelID = canary.id,
                loadedLanguage = "en",
                loadedQuality = TranscriptionQuality.DEFAULT,
                loadedTranslateTo = "",
            ),
        )
        assertFalse(
            sherpaEngineStillLoaded(
                model = parakeet,
                requestedLanguage = "en",
                requestedQuality = TranscriptionQuality.DEFAULT,
                requestedTranslateTo = "",
                loadedModelID = canary.id,
                loadedLanguage = "en",
                loadedQuality = TranscriptionQuality.DEFAULT,
                loadedTranslateTo = "",
            ),
        )
        assertFalse(
            sherpaEngineStillLoaded(
                model = parakeet,
                requestedLanguage = "en",
                requestedQuality = TranscriptionQuality.DEFAULT,
                requestedTranslateTo = "",
                loadedModelID = null,
                loadedLanguage = null,
                loadedQuality = null,
                loadedTranslateTo = "",
            ),
        )
    }
}
