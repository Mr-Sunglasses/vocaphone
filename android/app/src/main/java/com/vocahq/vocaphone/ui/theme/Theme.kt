package com.vocahq.vocaphone.ui.theme

import android.os.Build
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.ColorScheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.dynamicDarkColorScheme
import androidx.compose.material3.dynamicLightColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.platform.LocalContext

/**
 * The light containers are deliberately a full step darker than a Material
 * default would put them.
 *
 * When every group of settings lived in a `surfaceVariant` card, a container only
 * had to be told apart from *that card*, so near-white values worked. Now the
 * groups sit on the page and the page is `surface` — white — and anything filled
 * has to be visible against white instead: at #F4F5F3 a chip was 1.09:1 against
 * the page, which is to say invisible. Measured against #FFFFFF, the containers
 * below sit at 1.24 (chips), 1.23 (notices) and 1.35 (tonal buttons).
 *
 * `outline` moved for a different reason: at #BEC5C0 it was 1.76:1 on white, and
 * it draws the *unfinished* half of the setup checklist — the icons that most
 * need to be seen were the ones that could not be.
 */
internal val VocaPhoneLightColors = lightColorScheme(
    primary = Color(0xFF0F6B57),
    onPrimary = Color(0xFFFFFFFF),
    primaryContainer = Color(0xFFD5E9E1),
    onPrimaryContainer = Color(0xFF093E32),
    secondary = Color(0xFF53635D),
    onSecondary = Color(0xFFFFFFFF),
    // Darker than a tonal container would strictly need on the white page, because
    // it is also the NavigationBar's selected indicator and has to read against
    // surfaceContainer, not just against surface: 1.22:1 there, 1.35:1 on the page.
    secondaryContainer = Color(0xFFD3E1DA),
    onSecondaryContainer = Color(0xFF28332E),
    surface = Color(0xFFFFFFFF),
    surfaceVariant = Color(0xFFE3E8E4),
    // The whole container ramp, not just the one role a component of ours reads
    // directly. Material's own components pick their own: NavigationBar takes
    // surfaceContainer and ModalBottomSheet surfaceContainerLow, so leaving those
    // unset left the bottom bar on every screen and the language sheet rendering
    // the baseline purple-tinted #F3EDF7 -- the same bug as the old overlay, in the
    // most visible chrome in the app.
    surfaceContainerLowest = Color(0xFFFFFFFF),
    surfaceContainerLow = Color(0xFFF7F9F7),
    surfaceContainer = Color(0xFFF1F4F1),
    surfaceContainerHigh = Color(0xFFE3E9E5),
    surfaceContainerHighest = Color(0xFFDCE3DE),
    surfaceBright = Color(0xFFFFFFFF),
    surfaceDim = Color(0xFFDEE4E0),
    background = Color(0xFFFFFFFF),
    onSurface = Color(0xFF1B1C1B),
    onSurfaceVariant = Color(0xFF5A615D),
    outline = Color(0xFF767F7A),
    outlineVariant = Color(0xFFC6CDC8),
    error = Color(0xFFB3261E),
    errorContainer = Color(0xFFF9DEDC),
    onErrorContainer = Color(0xFF410E0B),
    tertiary = Color(0xFF8B5A00),
    onTertiary = Color(0xFFFFFFFF),
    tertiaryContainer = Color(0xFFFFE2B0),
    onTertiaryContainer = Color(0xFF2A1A00),
)

// internal, not private: ColorPaletteTest reads it to pin res/values/colors.xml
// to these values. The light scheme has no counterpart in res/, so it stays private.
internal val VocaPhoneDarkColors = darkColorScheme(
    primary = Color(0xFF77D0B2),
    onPrimary = Color(0xFF003827),
    primaryContainer = Color(0xFF0A4D3B),
    onPrimaryContainer = Color(0xFFC3F3E0),
    secondary = Color(0xFFB8CAC1),
    onSecondary = Color(0xFF24342C),
    secondaryContainer = Color(0xFF34463D),
    onSecondaryContainer = Color(0xFFD4E8DE),
    surface = Color(0xFF1B1C1B),
    // surface < surfaceVariant < surfaceContainerHigh, so a notice still reads as
    // sitting above a chip rather than beside it.
    surfaceVariant = Color(0xFF292C29),
    surfaceContainerLowest = Color(0xFF101210),
    surfaceContainerLow = Color(0xFF1F211F),
    surfaceContainer = Color(0xFF232622),
    surfaceContainerHigh = Color(0xFF30332F),
    surfaceContainerHighest = Color(0xFF3A3E39),
    surfaceBright = Color(0xFF383B37),
    surfaceDim = Color(0xFF131513),
    background = Color(0xFF1B1C1B),
    onSurface = Color(0xFFE3E4E1),
    onSurfaceVariant = Color(0xFFC2C8C3),
    outline = Color(0xFF89928C),
    outlineVariant = Color(0xFF3C403D),
    error = Color(0xFFFFB4AB),
    errorContainer = Color(0xFF8C1D18),
    onErrorContainer = Color(0xFFFFDAD6),
    tertiary = Color(0xFFF0B35A),
    onTertiary = Color(0xFF3D2800),
    tertiaryContainer = Color(0xFF5C3D00),
    onTertiaryContainer = Color(0xFFFFE2B0),
)

/**
 * The companion app's surfaces: warm paper in light, charcoal in dark, with
 * settings groups and cards one step *lighter* than the page — the same
 * canvas/surface pair the iOS app uses (`SemanticPalette.swift`), so the two
 * apps read as one family.
 *
 * Only the app takes these. The keyboard keeps [VocaPhoneLightColors] and
 * [VocaPhoneDarkColors] as they are: its key fills were tuned against them, and
 * a page colour has no business moving a key.
 */
internal fun ColorScheme.withAppSurfaces(dark: Boolean): ColorScheme = if (dark) {
    copy(
        background = Color(0xFF1B1C1B),
        surface = Color(0xFF1B1C1B),
        surfaceContainerLowest = Color(0xFF151615),
        // Groups, cards and sheets: lifted off the page, as on iOS.
        surfaceContainerLow = Color(0xFF262826),
        surfaceContainer = Color(0xFF232523),
        surfaceContainerHigh = Color(0xFF30332F),
        surfaceContainerHighest = Color(0xFF3A3E39),
        outlineVariant = Color(0xFF3A3D3A),
    )
} else {
    copy(
        background = AppCanvasLight,
        surface = AppCanvasLight,
        surfaceBright = AppCanvasLight,
        surfaceContainerLowest = AppSurfaceLight,
        surfaceContainerLow = AppSurfaceLight,
        surfaceContainer = Color(0xFFEFEBE1),
        // Dialogs: light paper over the scrim, not a darker beige than the page.
        surfaceContainerHigh = Color(0xFFFAF7F0),
        surfaceContainerHighest = Color(0xFFE2DCCD),
        surfaceVariant = Color(0xFFEBE5D8),
        surfaceDim = Color(0xFFE2DCCD),
        onSurface = Color(0xFF14231C),
        onSurfaceVariant = Color(0xFF5C6660),
        outlineVariant = Color(0xFFDDD8CB),
    )
}

/**
 * The keyboard's own surfaces. In the light theme the keys are the light
 * thing on a tinted panel, as Gboard and the iPhone keyboard draw them: the
 * panel goes between `surfaceContainer` and `surfaceContainerHigh`, and the
 * raised roles (`surfaceContainerHigh`, `surfaceContainerHighest`, which the
 * letter keys, tiles and previews take) become the scheme's lightest surface.
 * It was the reverse, grey keys on a white panel, which no system keyboard
 * draws. The keyboard paints its panel with `surfaceContainerLowest`.
 *
 * The dark theme already had light keys on a dark panel and is unchanged.
 * Works on a dynamic (wallpaper) scheme the same way, from its own roles.
 */
internal fun ColorScheme.withKeyboardSurfaces(dark: Boolean): ColorScheme = if (dark) {
    this
} else {
    val raised = surfaceContainerLowest
    copy(
        surfaceContainerLowest = lerp(surfaceContainer, surfaceContainerHigh, KEYBOARD_PANEL_STEP),
        surfaceContainerHigh = raised,
        surfaceContainerHighest = raised,
    )
}

private const val KEYBOARD_PANEL_STEP = 0.4f

/**
 * The light keyboard's panel in the fixed palette, for the window behind the
 * navigation bar before the first composition. ThemePaletteTest pins it to
 * [withKeyboardSurfaces].
 */
internal val KeyboardPanelLight = Color(0xFFEBF0EC)

internal val AppCanvasLight = Color(0xFFF4F1E8)
internal val AppSurfaceLight = Color(0xFFFFFDF7)

/**
 * Brand teal by default. [dynamicColor] opts into Material You wallpaper colors
 * on API 31+; otherwise the fixed palette is kept so the IME and companion
 * stay on Voca teal. [appSurfaces] is for the companion app only; see
 * [withAppSurfaces].
 */
@Composable
fun VocaPhoneTheme(
    darkTheme: Boolean = isSystemInDarkTheme(),
    dynamicColor: Boolean = false,
    appSurfaces: Boolean = false,
    keyboard: Boolean = false,
    content: @Composable () -> Unit,
) {
    val colors = when {
        dynamicColor && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S -> {
            val context = LocalContext.current
            if (darkTheme) dynamicDarkColorScheme(context) else dynamicLightColorScheme(context)
        }
        darkTheme -> VocaPhoneDarkColors
        else -> VocaPhoneLightColors
    }.let { scheme ->
        when {
            keyboard -> scheme.withKeyboardSurfaces(darkTheme)
            appSurfaces && !dynamicColor -> scheme.withAppSurfaces(darkTheme)
            else -> scheme
        }
    }
    MaterialTheme(colorScheme = colors, content = content)
}
