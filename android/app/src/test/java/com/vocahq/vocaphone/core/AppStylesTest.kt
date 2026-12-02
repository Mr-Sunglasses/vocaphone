package com.vocahq.vocaphone.core

import com.vocahq.vocaphone.settings.VocaPhoneSettings
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class AppStylesTest {
    private val whatsapp = AppStyle("com.whatsapp", "WhatsApp", WritingStyle.VERY_CASUAL)
    private val gmail = AppStyle("com.google.android.gm", "Gmail", WritingStyle.FORMAL)

    @Test
    fun noOverridesKeepsTheGlobalStyle() {
        assertEquals(WritingStyle.CLEAN, AppStyles.resolve(WritingStyle.CLEAN, emptyList(), "com.whatsapp"))
    }

    @Test
    fun anAppsOwnStyleWinsOverTheGlobalOne() {
        val overrides = listOf(whatsapp, gmail)
        assertEquals(WritingStyle.VERY_CASUAL, AppStyles.resolve(WritingStyle.CLEAN, overrides, "com.whatsapp"))
        assertEquals(WritingStyle.FORMAL, AppStyles.resolve(WritingStyle.CLEAN, overrides, "com.google.android.gm"))
    }

    @Test
    fun anotherAppFallsBackToTheGlobalStyle() {
        assertEquals(WritingStyle.CASUAL, AppStyles.resolve(WritingStyle.CASUAL, listOf(whatsapp), "org.telegram.messenger"))
    }

    @Test
    fun noTargetAppAlwaysUsesTheGlobalStyle() {
        assertEquals(WritingStyle.RAW, AppStyles.resolve(WritingStyle.RAW, listOf(whatsapp), null))
        assertEquals(WritingStyle.RAW, AppStyles.resolve(WritingStyle.RAW, listOf(whatsapp), ""))
    }

    @Test
    fun settingReplacesAnExistingChoiceAndSortsByName() {
        val set = AppStyles.setting(listOf(whatsapp), "com.google.android.gm", "Gmail", WritingStyle.FORMAL)
        assertEquals(listOf("Gmail", "WhatsApp"), set.map { it.label })
        val changed = AppStyles.setting(set, "com.whatsapp", "WhatsApp", WritingStyle.EXCITED)
        assertEquals(2, changed.size)
        assertEquals(WritingStyle.EXCITED, AppStyles.overrideFor(changed, "com.whatsapp")?.style)
    }

    @Test
    fun settingWithoutANameKeepsTheSavedOne() {
        val changed = AppStyles.setting(listOf(whatsapp), "com.whatsapp", "", WritingStyle.FORMAL)
        assertEquals("WhatsApp", changed.single().label)
        val unnamed = AppStyles.setting(emptyList(), "com.example.app", " ", WritingStyle.FORMAL)
        assertEquals("com.example.app", unnamed.single().label)
    }

    @Test
    fun removingPutsTheAppBackOnTheGlobalStyle() {
        val remaining = AppStyles.removing(listOf(whatsapp, gmail), "com.whatsapp")
        assertEquals(listOf(gmail), remaining)
        assertEquals(WritingStyle.CASUAL, AppStyles.resolve(WritingStyle.CASUAL, remaining, "com.whatsapp"))
    }

    @Test
    fun encodingRoundTripsAndCleansNames() {
        val odd = AppStyle("com.example.notes", "My\tNotes\napp", WritingStyle.CLEAN)
        val decoded = AppStyles.decode(AppStyles.encode(listOf(whatsapp, odd)))
        assertEquals(listOf(whatsapp, odd.copy(label = "My Notes app")), decoded)
    }

    @Test
    fun decodeDropsWhatItCannotRead() {
        assertTrue(AppStyles.decode(null).isEmpty())
        assertTrue(AppStyles.decode("").isEmpty())
        val stored = "com.whatsapp\tvery_casual\tWhatsApp\ncom.future\tshouty\tFuture\n\tformal\tNo package\nbroken"
        assertEquals(listOf(whatsapp), AppStyles.decode(stored))
    }

    @Test
    fun settingsResolveTheStyleForTheTargetApp() {
        val settings = VocaPhoneSettings(style = WritingStyle.CASUAL, appStyles = listOf(gmail))
        assertEquals(WritingStyle.FORMAL, settings.forApp("com.google.android.gm").style)
        assertEquals(listOf(gmail), settings.forApp("com.google.android.gm").appStyles)
        assertSame(settings, settings.forApp("com.whatsapp"))
        assertSame(settings, settings.forApp(null))
        assertNull(AppStyles.overrideFor(settings.appStyles, null))
    }

    @Test
    fun aRetryKeepsTheStyleItWasRecordedIn() {
        val settings = VocaPhoneSettings(style = WritingStyle.CASUAL, appStyles = listOf(gmail))
        // History retries as the companion app (no package): the recorded
        // style still wins over the global one.
        assertEquals(WritingStyle.RAW, settings.forRetry("raw", null).style)
        assertEquals(WritingStyle.RAW, settings.forRetry("raw", "com.google.android.gm").style)
        assertSame(settings, settings.forRetry("casual", "com.google.android.gm"))
        // An unknown or missing style falls back to the app's own, then global.
        assertEquals(WritingStyle.FORMAL, settings.forRetry("shouty", "com.google.android.gm").style)
        assertEquals(WritingStyle.CASUAL, settings.forRetry(null, null).style)
    }

    @Test
    fun defaultSettingsHaveNoOverrides() {
        val settings = VocaPhoneSettings()
        assertTrue(settings.appStyles.isEmpty())
        assertEquals(WritingStyle.DEFAULT, settings.styleFor("com.whatsapp"))
    }
}
