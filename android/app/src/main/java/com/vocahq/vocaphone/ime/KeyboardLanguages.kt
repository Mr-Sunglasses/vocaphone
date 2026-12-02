package com.vocahq.vocaphone.ime

import android.content.res.AssetManager
import com.vocahq.vocaphone.settings.VocaPhoneSettings
import org.json.JSONObject

/**
 * One typing layout: the three letter rows and what a hold on a letter
 * offers in that language. Read from `assets/keyboard/layouts/layouts.json`,
 * the same file iOS's `TypingLayout.catalogue` reads.
 */
internal data class TypingLayout(
    val id: String,
    /** On the language key and in compact places: EN, РУ. */
    val shortName: String,
    /** On the space bar and in Settings, in its own language. */
    val displayName: String,
    /** Unshifted letter rows, top to bottom. */
    val rows: List<String>,
    /**
     * Accents a hold on a letter offers first in this language, before the
     * general Latin table. Cyrillic letters that have no key of their own
     * (ё, ъ, ґ) are here too: for them a hold is the only way to type them.
     */
    val accents: Map<String, List<String>> = emptyMap(),
    /** Every letter the language writes; tests check each is on a key or behind one. */
    val alphabet: String = "",
) {
    /**
     * The English word list, swipe typing, autocorrect and the suggestion
     * strip only make sense on the English layout. Correction code reads
     * this (or [KeyboardLanguages.isEnglishLayout]) rather than guessing
     * from the text.
     */
    val isEnglish: Boolean get() = id == KeyboardLanguages.ENGLISH_ID

    /**
     * Hold-for-symbols by position, so AZERTY's `a` (top row, first key)
     * offers 1 just as QWERTY's `q` does: top row 1-0, home row `@#$_&-+()`,
     * bottom row `*"':;!?`, matching the `?123` page under them.
     */
    val positionalSymbols: Map<String, String> by lazy {
        buildMap {
            rows.getOrNull(0)?.forEachIndexed { index, letter -> TOP_SYMBOLS.getOrNull(index)?.let { put(letter.toString(), it) } }
            rows.getOrNull(1)?.forEachIndexed { index, letter -> HOME_SYMBOLS.getOrNull(index)?.let { put(letter.toString(), it) } }
            rows.getOrNull(2)?.forEachIndexed { index, letter -> BOTTOM_SYMBOLS.getOrNull(index)?.let { put(letter.toString(), it) } }
        }
    }

    /** The top row's symbols when the number row already shows 1-0: the first `#+=` row. */
    val positionalSymbolsWithNumberRow: Map<String, String> by lazy {
        buildMap {
            rows.getOrNull(0)?.forEachIndexed { index, letter ->
                NUMBER_ROW_TOP_SYMBOLS.getOrNull(index)?.let { put(letter.toString(), it) }
            }
        }
    }

    private companion object {
        val TOP_SYMBOLS = listOf("1", "2", "3", "4", "5", "6", "7", "8", "9", "0")
        val HOME_SYMBOLS = listOf("@", "#", "$", "_", "&", "-", "+", "(", ")")
        val BOTTOM_SYMBOLS = listOf("*", "\"", "'", ":", ";", "!", "?")
        val NUMBER_ROW_TOP_SYMBOLS = listOf("[", "]", "{", "}", "#", "%", "^", "*", "+", "=")
    }
}

internal object KeyboardLanguages {
    /** Under `assets/keyboard/`, shared with iOS. */
    const val ASSET_PATH = "layouts/layouts.json"

    /**
     * The unit-test classpath carries `assets/keyboard/layouts/` as resources
     * (app/build.gradle.kts), so the JVM tests read the very file the APK ships.
     */
    private const val RESOURCE_PATH = "layouts.json"

    const val ENGLISH_ID = "en"

    @Volatile
    private var assets: AssetManager? = null

    /**
     * Called from `VocaPhoneApplication.onCreate`, before any keyboard or
     * Settings screen exists. The file is read once, on first use (warmed off
     * the main thread there), never per keystroke.
     */
    fun bind(assets: AssetManager) {
        this.assets = assets
    }

    /**
     * The layouts, in the order Settings lists them: `assets/keyboard/layouts/layouts.json`,
     * the same file iOS reads. Adding a layout is a new entry there.
     */
    val catalogue: List<TypingLayout> by lazy {
        val json = runCatching { readBundled() }.getOrNull()
        json?.let { runCatching { parse(it) }.getOrNull() }?.takeIf { list -> list.any { it.id == ENGLISH_ID } }
            ?: listOf(FALLBACK_ENGLISH)
    }

    val ENGLISH: TypingLayout by lazy { catalogue.first { it.id == ENGLISH_ID } }

    /**
     * Only if the bundled file is unreadable: a keyboard that cannot type is
     * worse than one with a single layout. Tests pin the file's contents.
     */
    private val FALLBACK_ENGLISH = TypingLayout(
        id = ENGLISH_ID,
        shortName = "EN",
        displayName = "English",
        rows = listOf("qwertyuiop", "asdfghjkl", "zxcvbnm"),
    )

    private fun readBundled(): String? {
        assets?.let { manager ->
            return manager.open(ASSET_PATH).bufferedReader(Charsets.UTF_8).use { it.readText() }
        }
        return KeyboardLanguages::class.java.classLoader
            ?.getResourceAsStream(RESOURCE_PATH)
            ?.bufferedReader(Charsets.UTF_8)
            ?.use { it.readText() }
    }

    /** `layouts.json` to layouts; ignores the fields only iOS reads (flag, checkerLanguage). */
    fun parse(json: String): List<TypingLayout> {
        val array = JSONObject(json).getJSONArray("layouts")
        return List(array.length()) { index ->
            val entry = array.getJSONObject(index)
            val rows = entry.getJSONArray("rows")
            require(rows.length() == 3) { "${entry.optString("id")}: a layout has three letter rows" }
            val accents = entry.optJSONObject("accents")
            TypingLayout(
                id = entry.getString("id"),
                shortName = entry.getString("shortName"),
                displayName = entry.getString("displayName"),
                rows = List(rows.length()) { rows.getString(it) },
                accents = accents?.keys()?.asSequence()?.associateWith { letter ->
                    accents.getJSONArray(letter).let { list -> List(list.length()) { list.getString(it) } }
                }.orEmpty(),
                alphabet = entry.optString("alphabet"),
            )
        }
    }

    fun layout(id: String): TypingLayout? = catalogue.firstOrNull { it.id == id }

    /**
     * The layouts when none were ever chosen: English first, plus one for each
     * of the phone's languages the catalogue has. English is always in, so a
     * user upgrading from the English-only keyboard on a German phone keeps
     * English (and its suggestions, autocorrect and swipe) with a language key
     * to reach German, rather than waking up on German with no way back.
     * Turning English off is an explicit choice in Settings.
     * [languageTags] are BCP 47 tags, `ru-RU`.
     */
    fun forPreferredLanguages(languageTags: List<String>): List<TypingLayout> {
        val subtags = languageTags.map { it.substringBefore('-').substringBefore('_').lowercase() }.toSet()
        return catalogue.filter { it.isEnglish || it.id in subtags }
    }

    /** The layouts turned on, in catalogue order; nothing stored follows the phone. */
    fun enabled(storedIds: List<String>, languageTags: List<String>): List<TypingLayout> {
        if (storedIds.isEmpty()) return forPreferredLanguages(languageTags)
        val chosen = catalogue.filter { it.id in storedIds }
        return chosen.ifEmpty { listOf(ENGLISH) }
    }

    /** The layout to type on: the stored one if it is still on, else the first that is. */
    fun active(activeId: String, enabled: List<TypingLayout>): TypingLayout =
        enabled.firstOrNull { it.id == activeId } ?: enabled.firstOrNull() ?: ENGLISH

    /** The layout after [current], wrapping; null when there is only one. */
    fun next(current: TypingLayout, enabled: List<TypingLayout>, forward: Boolean = true): TypingLayout? {
        if (enabled.size < 2) return null
        val index = enabled.indexOfFirst { it.id == current.id }
        if (index < 0) return enabled.first()
        val step = if (forward) 1 else enabled.size - 1
        return enabled[(index + step) % enabled.size]
    }

    /** Settings' toggle: [id] on or off, never leaving no layout at all. */
    fun toggled(current: List<TypingLayout>, id: String, on: Boolean): List<String> {
        val ids = current.map { it.id }.toMutableSet()
        if (on) ids.add(id) else ids.remove(id)
        if (ids.isEmpty()) return current.map { it.id }
        return catalogue.filter { it.id in ids }.map { it.id }
    }

    /** What the keyboard is typing in right now, for code outside the composable. */
    fun activeFor(settings: VocaPhoneSettings, languageTags: List<String>): TypingLayout =
        active(settings.activeKeyboardLayout, enabled(settings.keyboardLayouts, languageTags))

    /**
     * The single switch the English-only machinery (word list suggestions,
     * swipe, autocorrect, learned fixes) reads: false on Spanish, Russian
     * and the rest, where English corrections would be wrong.
     */
    fun isEnglishLayout(settings: VocaPhoneSettings, languageTags: List<String>): Boolean =
        activeFor(settings, languageTags).isEnglish

    /** The phone's languages as BCP 47 tags, most preferred first. */
    fun deviceLanguageTags(): List<String> {
        val locales = android.os.LocaleList.getDefault()
        return (0 until locales.size()).map { locales[it].toLanguageTag() }
    }
}
