package com.vocahq.vocaphone.local

import com.vocahq.vocaphone.core.TranscriptionLanguage
import com.vocahq.vocaphone.settings.VocaPhoneSettings
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * On-device transcription must not inherit the gateway's language claim: the
 * gateway's last engine report says nothing about the model running on the phone.
 */
class LocalModelLanguageTest {

    /** No transducer reports a language, so a model with only one names it. */
    @Test
    fun `a model for one language names it`() {
        assertEquals("vi", LocalModelCatalog.find("zipformer-vi")?.soleLanguage)
        assertEquals("ja", LocalModelCatalog.find("kanaria-ja")?.soleLanguage)
        assertEquals("", LocalModelCatalog.find("parakeet-tdt-0.6b-ultra")?.soleLanguage)
        assertEquals("", LocalModelCatalog.find("base-q8_0")?.soleLanguage)
    }

    private val tinyAsr = requireNotNull(LocalModelCatalog.find("tinyasr-en-es-it-pt"))

    @Test
    fun `automatic chooses only among languages the user speaks`() {
        assertEquals(
            listOf("pt", "en"),
            tinyAsr.candidateLanguages("auto", listOf("pt-BR", "de-DE", "en-US", "pt", "emoji")),
        )
        // None of them: every language the picker lists, and no other in the file.
        val all = listOf("en", "es", "it", "pt")
        assertEquals(all, tinyAsr.candidateLanguages("auto", listOf("de-DE")))
        assertEquals(all, tinyAsr.candidateLanguages("", emptyList()))
    }

    @Test
    fun `an explicit language is the only candidate`() {
        assertEquals(listOf("es"), tinyAsr.candidateLanguages("es", listOf("en", "pt")))
        // One the model lacks is Automatic, as everywhere else.
        assertEquals(listOf("en", "pt"), tinyAsr.candidateLanguages("de", listOf("en", "pt")))
    }

    @Test
    fun `a model that is not told its languages gets none`() {
        val parakeet = requireNotNull(LocalModelCatalog.find("parakeet-tdt-0.6b-ultra"))
        assertEquals(emptyList<String>(), parakeet.candidateLanguages("auto", listOf("en", "es")))
        assertEquals(emptyList<String>(), parakeet.candidateLanguages("es", listOf("en", "es")))
    }

    @Test
    fun `the picker names what automatic listens for`() {
        assertEquals(listOf("Portuguese", "English"), tinyAsr.automaticLanguages(listOf("pt-BR", "en-US")))
        assertEquals(4, tinyAsr.automaticLanguages(listOf("de-DE")).size)
        val parakeet = requireNotNull(LocalModelCatalog.find("parakeet-tdt-0.6b-ultra"))
        assertEquals(emptyList<String>(), parakeet.automaticLanguages(listOf("en")))
    }

    @Test
    fun `a norwegian phone is norwegian`() {
        assertEquals("no", catalogLanguageCode("nb-NO"))
        assertEquals("no", catalogLanguageCode("nn"))
    }

    /** Changing the language must not reload the model. */
    /** Its file holds Lao too, which the picker does not offer. */
    @Test
    fun `a row for one language is always told it`() {
        val thai = requireNotNull(LocalModelCatalog.find("tinyasr-th"))
        for (requested in listOf("auto", "th", "en")) {
            assertEquals(listOf("th"), thai.candidateLanguages(requested, listOf("en-US")))
        }
    }

    @Test
    fun `tinyasr is told the language per decode`() {
        assertFalse(SherpaFamily.TINY_ASR.acceptsLanguage)
        assertTrue(SherpaFamily.TINY_ASR.choosesAmongLanguages)
        assertFalse(tinyAsr.detectsLanguage)
    }
    @Test
    fun omnilingualHasExplicitCoverageAndUsesSafeGreedyDecoding() {
        val model = LocalModelCatalog.find("omnilingual-300m-ctc")!!
        assertTrue(model.languageCodes.containsAll(setOf("ar", "sw", "hi")))
        assertTrue(model.detectsLanguage)
        assertFalse(model.sherpaFamily!!.acceptsLanguage)
        assertFalse(model.sherpaFamily!!.supportsBeamSearch)
        assertTrue(model.translationTargets.isEmpty())
        assertEquals(6, model.minimumRamGB)
    }

    private fun settings(
        language: TranscriptionLanguage,
        localModelId: String = "",
        localEnabled: Boolean = true,
        gatewayLanguages: Set<String> = emptySet(),
        gatewayDetects: Boolean = false,
    ) = VocaPhoneSettings(
        language = language,
        modelLanguages = gatewayLanguages,
        modelDetectsLanguage = gatewayDetects,
        localTranscriptionEnabled = localEnabled,
        localModelId = localModelId,
    )

    @Test
    fun aStaleGatewayClaimNoLongerNarrowsALocalMultilingualModel() {
        // The gateway last reported an English-only engine; the phone is running
        // a 100-language whisper build.
        val configured = settings(
            TranscriptionLanguage.HINDI,
            localModelId = "large-v3-turbo-q8_0",
            gatewayLanguages = setOf("en"),
        )
        assertEquals(TranscriptionLanguage.HINDI, configured.effectiveLanguage)
        assertTrue(configured.activeModelLanguages.isEmpty())
    }

    @Test
    fun aStaleGatewayAutoDetectClaimNoLongerForcesAutomatic() {
        val configured = settings(
            TranscriptionLanguage.GERMAN,
            localModelId = "large-v3-turbo-q8_0",
            gatewayDetects = true,
        )
        assertEquals(TranscriptionLanguage.GERMAN, configured.effectiveLanguage)
    }

    @Test
    fun anEnglishOnlyLocalModelStillRejectsOtherLanguages() {
        // Every whisper build in the catalog is multilingual now, so the
        // English-only case is a sherpa model.
        val configured = settings(TranscriptionLanguage.HINDI, localModelId = "parakeet-tdt-ctc-110m-en")
        assertEquals(TranscriptionLanguage.AUTOMATIC, configured.effectiveLanguage)
        assertEquals(setOf("en"), configured.activeModelLanguages)
    }

    /**
     * SenseVoice takes a language on its sherpa config, so the pick is honoured
     * by the decoder itself rather than only by the punctuation pass.
     */
    @Test
    fun aPinnableLocalModelKeepsTheLanguageItCovers() {
        val configured = settings(TranscriptionLanguage.ENGLISH, localModelId = "sense-voice")
        assertEquals(TranscriptionLanguage.ENGLISH, configured.effectiveLanguage)
        assertFalse(configured.activeModelDetectsLanguage)
        assertEquals(
            TranscriptionLanguage.AUTOMATIC,
            settings(TranscriptionLanguage.HINDI, localModelId = "sense-voice").effectiveLanguage,
        )
    }

    /**
     * Parakeet v3 decides the language from the audio, but it still covers 25 of
     * them and the picker has to offer those: the choice is what the transcript
     * gets punctuated in, and before this it had none to work from.
     */
    @Test
    fun anAutoDetectingLocalModelStillOffersTheLanguagesItCovers() {
        val configured =
            settings(TranscriptionLanguage.RUSSIAN, localModelId = "parakeet-tdt-0.6b-ultra")
        assertEquals(TranscriptionLanguage.RUSSIAN, configured.effectiveLanguage)
        assertTrue(configured.activeModelDetectsLanguage)
        assertTrue(configured.activeModelLanguages.contains("uk"))
        // Hindi is not one of the 25, so it still falls back.
        assertEquals(
            TranscriptionLanguage.AUTOMATIC,
            settings(TranscriptionLanguage.HINDI, localModelId = "parakeet-tdt-0.6b-ultra")
                .effectiveLanguage,
        )
    }

    @Test
    fun aNarrowLocalModelAllowsOnlyItsOwnLanguages() {
        assertEquals(
            TranscriptionLanguage.GERMAN,
            settings(TranscriptionLanguage.GERMAN, localModelId = "canary-180m-flash")
                .effectiveLanguage,
        )
        assertEquals(
            TranscriptionLanguage.AUTOMATIC,
            settings(TranscriptionLanguage.HINDI, localModelId = "canary-180m-flash")
                .effectiveLanguage,
        )
    }

    @Test
    fun theGatewayClaimStillAppliesWhenOnDeviceIsOff() {
        val configured = settings(
            TranscriptionLanguage.HINDI,
            localModelId = "large-v3-turbo-q8_0",
            localEnabled = false,
            gatewayLanguages = setOf("en"),
        )
        assertEquals(TranscriptionLanguage.AUTOMATIC, configured.effectiveLanguage)
        assertEquals(setOf("en"), configured.activeModelLanguages)
    }

    /**
     * The point of declaring Parakeet's coverage: every one of its 25 languages
     * has to be a row the user can actually reach.
     */
    @Test
    fun everyLanguageParakeetCoversHasAPickerEntry() {
        val picker = TranscriptionLanguage.entries.map { it.wireValue }.toSet()
        val parakeet = LocalModelCatalog.find("parakeet-tdt-0.6b-ultra")!!
        assertEquals(25, parakeet.languageCodes.size)
        assertTrue(
            "missing picker entries: ${parakeet.languageCodes - picker}",
            picker.containsAll(parakeet.languageCodes),
        )
        for (model in LocalModelCatalog.all) {
            assertTrue(
                "${model.id} covers codes the picker cannot show: " +
                    "${model.languageCodes - picker}",
                picker.containsAll(model.languageCodes),
            )
        }
    }

    /**
     * Cantonese is language 100. Offering it on a Whisper build that stops at 99
     * would not fail, it would silently decode against the wrong token.
     */
    @Test
    fun cantoneseIsOfferedOnlyWhereItDecodes() {
        val cantonese = TranscriptionLanguage.CANTONESE
        assertEquals(
            TranscriptionLanguage.AUTOMATIC,
            settings(cantonese, localModelId = "small-q8_0").effectiveLanguage,
        )
        assertEquals(
            cantonese,
            settings(cantonese, localModelId = "large-v3-turbo-q8_0").effectiveLanguage,
        )
        assertEquals(
            cantonese,
            settings(cantonese, localModelId = "sense-voice").effectiveLanguage,
        )
        // Everything else the pre-v3 builds cover is still on offer.
        assertEquals(
            TranscriptionLanguage.HINDI,
            settings(TranscriptionLanguage.HINDI, localModelId = "small-q8_0").effectiveLanguage,
        )
    }

    @Test
    fun anUnknownLocalModelIdFallsBackToNoClaim() {
        val configured = settings(TranscriptionLanguage.HINDI, localModelId = "not-a-model")
        assertEquals(TranscriptionLanguage.HINDI, configured.effectiveLanguage)
        assertNull(LocalModelCatalog.find("not-a-model"))
    }
}
