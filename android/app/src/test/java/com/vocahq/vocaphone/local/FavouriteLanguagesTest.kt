package com.vocahq.vocaphone.local

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Mirrors `FavouriteLanguagesTests` on iOS. */
class FavouriteLanguagesTest {
    private val english = FavouriteLanguage("en", "parakeet-tdt-ctc-110m-en")
    private val hindi = FavouriteLanguage("hi", "indic-conformer-hi")
    private val russian = FavouriteLanguage("ru", "giga-am-v4-ru")
    private val all = setOf(english.modelId, hindi.modelId, russian.modelId)

    @Test
    fun storageRoundTrips() {
        val favourites = listOf(english, hindi, russian)
        assertEquals(favourites, FavouriteLanguages.decode(FavouriteLanguages.encode(favourites)))
    }

    @Test
    fun decodeDropsWhatCannotBeSwitchedTo() {
        // Malformed, Automatic, a repeated language, and a fourth entry.
        val stored = "en:parakeet-tdt-ctc-110m-en,garbage,auto:small-q8_0,:x,en:base-q8_0," +
            "hi:indic-conformer-hi,ru:giga-am-v4-ru,fr:small-q8_0"
        assertEquals(listOf(english, hindi, russian), FavouriteLanguages.decode(stored))
        assertEquals(emptyList<FavouriteLanguage>(), FavouriteLanguages.decode(null))
        assertEquals(emptyList<FavouriteLanguage>(), FavouriteLanguages.decode(""))
    }

    @Test
    fun hiddenUntilTwoFavouritesOnDevice() {
        assertFalse(FavouriteLanguages.isShown(emptyList(), onDevice = true))
        assertFalse(FavouriteLanguages.isShown(listOf(english), onDevice = true))
        assertTrue(FavouriteLanguages.isShown(listOf(english, hindi), onDevice = true))
        // A gateway picks its own model: nothing to pair a language with.
        assertFalse(FavouriteLanguages.isShown(listOf(english, hindi), onDevice = false))
    }

    @Test
    fun nextCyclesInOrderAndWraps() {
        val favourites = listOf(english, hindi, russian)
        assertEquals(
            FavouriteLanguages.Step.Use(hindi),
            FavouriteLanguages.next(favourites, "en", english.modelId, all),
        )
        assertEquals(
            FavouriteLanguages.Step.Use(russian),
            FavouriteLanguages.next(favourites, "hi", hindi.modelId, all),
        )
        assertEquals(
            FavouriteLanguages.Step.Use(english),
            FavouriteLanguages.next(favourites, "ru", russian.modelId, all),
        )
    }

    @Test
    fun settingsThatMatchNoFavouriteStartAtTheFirst() {
        val favourites = listOf(english, hindi)
        // Same language, a different model chosen in Settings: not a favourite.
        assertEquals(
            FavouriteLanguages.Step.Use(english),
            FavouriteLanguages.next(favourites, "en", "small-q8_0", all),
        )
        assertEquals(
            FavouriteLanguages.Step.Use(english),
            FavouriteLanguages.next(favourites, "auto", "small-q8_0", all),
        )
    }

    @Test
    fun aMissingModelAsksForTheDownloadInsteadOfSwitching() {
        val favourites = listOf(english, hindi)
        assertEquals(
            FavouriteLanguages.Step.Download(hindi),
            FavouriteLanguages.next(favourites, "en", english.modelId, setOf(english.modelId)),
        )
        // A model the catalog no longer ships cannot be switched to either.
        val retired = FavouriteLanguage("fr", "whisper-retired")
        assertEquals(
            FavouriteLanguages.Step.Download(retired),
            FavouriteLanguages.next(listOf(english, retired), "en", english.modelId, all + retired.modelId),
        )
    }

    @Test
    fun nothingToSwitchToWithFewerThanTwo() {
        assertNull(FavouriteLanguages.next(listOf(english), "hi", hindi.modelId, all))
        assertNull(FavouriteLanguages.next(emptyList(), "en", english.modelId, all))
    }

    @Test
    fun labelIsTheLanguageCode() {
        assertEquals("EN", FavouriteLanguages.label("en"))
        assertEquals("YUE", FavouriteLanguages.label("yue"))
    }

    @Test
    fun modelsForOffersOnlyDownloadedModelsThatHearTheLanguage() {
        val downloaded = setOf("parakeet-tdt-ctc-110m-en", "indic-conformer-hi", "small-q8_0")
        val ranking = listOf("indic-conformer-hi")
        val hindiModels = FavouriteLanguages.modelsFor("hi", downloaded, ranking).map { it.id }
        // Parakeet English does not hear Hindi; Whisper Small does.
        assertEquals(listOf("indic-conformer-hi", "small-q8_0"), hindiModels)
        assertTrue(FavouriteLanguages.modelsFor("hi", emptySet(), ranking).isEmpty())
    }

    @Test
    fun modelsForFollowsSetupsRanking() {
        val downloaded = setOf("parakeet-tdt-ctc-110m-en", "small-q8_0")
        val ranked = FavouriteLanguages.modelsFor("en", downloaded, listOf("small-q8_0", "parakeet-tdt-ctc-110m-en"))
        assertEquals(listOf("small-q8_0", "parakeet-tdt-ctc-110m-en"), ranked.map { it.id })
    }

    @Test
    fun defaultModelPrefersADownloadAndFallsBackToSetupsBest() {
        val ranking = listOf("indic-conformer-hi", "small-q8_0")
        assertEquals("small-q8_0", FavouriteLanguages.defaultModel("hi", setOf("small-q8_0"), ranking))
        assertEquals("indic-conformer-hi", FavouriteLanguages.defaultModel("hi", emptySet(), ranking))
        assertNull(FavouriteLanguages.defaultModel("hi", emptySet(), emptyList()))
    }

    @Test
    fun rankingIsSetupsChoicesForTheLanguage() {
        val profile = DeviceProfile(totalRamGB = 8, abi = "arm64-v8a", sherpaAvailable = true, language = "en")
        assertEquals(
            ModelChoices.choices(profile, "hi").map { it.model.id },
            FavouriteLanguages.ranking(profile, "hi"),
        )
    }

    @Test
    fun putReplacesALanguageAndCapsAtThree() {
        val two = listOf(english, hindi)
        val changed = FavouriteLanguages.put(two, FavouriteLanguage("hi", "small-q8_0"))
        assertEquals(listOf(english, FavouriteLanguage("hi", "small-q8_0")), changed)
        val three = FavouriteLanguages.put(two, russian)
        assertEquals(listOf(english, hindi, russian), three)
        assertEquals(three, FavouriteLanguages.put(three, FavouriteLanguage("fr", "small-q8_0")))
        assertEquals(listOf(english, russian), FavouriteLanguages.remove(three, "hi"))
    }

    /**
     * A 4 GB phone without sherpa (the F-Droid build): only Whisper Large v3
     * Turbo hears Cantonese and it needs 6 GB, so Cantonese cannot be added
     * -- until that model is on the phone anyway.
     */
    @Test
    fun addableLanguagesNeedAModelThisPhoneCanRunOrAlreadyHas() {
        val profile = DeviceProfile(totalRamGB = 4, abi = "arm64-v8a", sherpaAvailable = false, language = "en")
        val addable = FavouriteLanguages.addableLanguages(profile, emptySet())
        assertTrue("en" in addable)
        assertFalse("yue" in addable)
        assertFalse("auto" in addable)
        assertTrue("yue" in FavouriteLanguages.addableLanguages(profile, setOf("large-v3-turbo-q8_0")))
    }
}
