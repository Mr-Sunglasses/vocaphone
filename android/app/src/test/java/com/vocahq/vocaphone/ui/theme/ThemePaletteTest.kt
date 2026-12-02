package com.vocahq.vocaphone.ui.theme

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class ThemePaletteTest {

    @Test
    fun brandDarkPrimaryStaysVocaTeal() {
        assertEquals(Color(0xFF77D0B2), VocaPhoneDarkColors.primary)
    }

    @Test
    fun lightKeysSitOnATintedPanelAsOnGboard() {
        val keyboard = VocaPhoneLightColors.withKeyboardSurfaces(dark = false)
        // Keys (and tiles) are the lightest surface; the panel is darker than them.
        assertEquals(Color.White, keyboard.surfaceContainerHighest)
        assertEquals(Color.White, keyboard.surfaceContainerHigh)
        assertTrue(keyboard.surfaceContainerLowest.luminance() < keyboard.surfaceContainerHighest.luminance())
        // Function keys are tinted darker than the panel, as Gboard's are.
        assertTrue(keyboard.secondaryContainer.luminance() < keyboard.surfaceContainerLowest.luminance())
    }

    @Test
    fun theServicesFirstFrameMatchesTheKeyboardPanel() {
        val panel = VocaPhoneLightColors.withKeyboardSurfaces(dark = false).surfaceContainerLowest
        // Within one step of 8-bit rounding.
        assertEquals(KeyboardPanelLight.red, panel.red, 1f / 255)
        assertEquals(KeyboardPanelLight.green, panel.green, 1f / 255)
        assertEquals(KeyboardPanelLight.blue, panel.blue, 1f / 255)
    }

    @Test
    fun theDarkKeyboardIsUnchanged() {
        assertSame(VocaPhoneDarkColors, VocaPhoneDarkColors.withKeyboardSurfaces(dark = true))
    }
}
