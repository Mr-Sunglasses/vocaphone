package com.vocahq.vocaphone.settings

import com.vocahq.vocaphone.core.ChineseScript
import com.vocahq.vocaphone.core.DictationTone
import com.vocahq.vocaphone.core.MaximumRecordingLength
import com.vocahq.vocaphone.core.TranscriptionLanguage
import com.vocahq.vocaphone.core.TranscriptionQuality
import com.vocahq.vocaphone.core.WritingStyle
import com.vocahq.vocaphone.ime.KeyboardLanguages

/**
 * Everything a settings backup restores that is a setting rather than a list:
 * [settings] plus the one switch that lives in [CorrectionLearningStore].
 */
data class RestorableSettings(
    val settings: VocaPhoneSettings,
    val learnFromCorrections: Boolean,
)

/**
 * The `settings` section of a [com.vocahq.vocaphone.core.SettingsBackup]:
 * canonical names and values on one side, [VocaPhoneSettings] on the other.
 * Mirrors `BackupSettings` in `SettingsBackup.swift`.
 *
 * Deliberately left out: the gateway (address, token and what it last
 * reported), onboarding progress, telemetry consent, clipboard contents,
 * emoji recents, the microphone choice (it names hardware on one phone), and
 * Fix grammar, which would start a 28 MB download on the next launch without
 * anyone asking for it here.
 */
internal object BackupSettings {

    private class Entry(
        val name: String,
        /** Null leaves the setting out of the file: one this phone decides because nobody chose. */
        val read: (RestorableSettings) -> Any?,
        /** The state with [value] applied, or null when the value is not one this setting takes. */
        val write: (RestorableSettings, Any) -> RestorableSettings?,
    )

    private fun setting(
        name: String,
        read: (VocaPhoneSettings) -> Any?,
        write: (VocaPhoneSettings, Any) -> VocaPhoneSettings?,
    ) = Entry(name, { read(it.settings) }, { state, value -> write(state.settings, value)?.let { state.copy(settings = it) } })

    private fun bool(name: String, read: (VocaPhoneSettings) -> Boolean?, write: VocaPhoneSettings.(Boolean) -> VocaPhoneSettings) =
        setting(name, read) { settings, value -> (value as? Boolean)?.let { settings.write(it) } }

    private fun <T : Any> choice(
        name: String,
        options: List<T>,
        stored: (T) -> Any,
        read: (VocaPhoneSettings) -> T?,
        write: VocaPhoneSettings.(T) -> VocaPhoneSettings,
    ) = setting(name, { settings -> read(settings)?.let(stored) }) { settings, value ->
        options.firstOrNull { stored(it) == value }?.let { settings.write(it) }
    }

    /** iOS spells these out; Android stores shorter forms. The file uses the iOS words. */
    private fun keyboardHeightName(height: KeyboardHeight): String =
        if (height == KeyboardHeight.DEFAULT) "standard" else height.storedValue

    private fun clipboardRetentionName(retention: ClipboardRetention): String = when (retention) {
        ClipboardRetention.ONE_HOUR -> "hour"
        ClipboardRetention.ONE_DAY -> "day"
        ClipboardRetention.ONE_WEEK -> "week"
    }

    private val languages = TranscriptionLanguage.entries

    /** Read and written by both apps; `assets/dictation/settings_backup.json` lists the same names. */
    private val shared: List<Entry> = listOf(
        choice("language", languages, { it.wireValue }, { it.language }) { copy(language = it) },
        choice("translateTo", languages, { it.wireValue }, { it.translateTo }) { copy(translateTo = it) },
        choice("writingStyle", WritingStyle.entries, { it.wireValue }, { it.style }) { copy(style = it) },
        bool("repairSpeech", { it.repairSpeech }) { copy(repairSpeech = it) },
        bool("numbersAsDigits", { it.numbersAsDigits }) { copy(numbersAsDigits = it) },
        bool("smallNumbersAsWords", { it.smallNumbersAsWords }) { copy(smallNumbersAsWords = it) },
        bool("spokenEmoji", { it.spokenEmoji }) { copy(spokenEmoji = it) },
        bool("spokenPunctuation", { it.spokenPunctuation }) { copy(spokenPunctuation = it) },
        bool("stopAfterPause", { it.stopAfterPause }) { copy(stopAfterPause = it) },
        choice("maximumRecordingMinutes", MaximumRecordingLength.entries, { it.minutes }, { it.maximumRecordingLength }) {
            copy(maximumRecordingLength = it)
        },
        choice("chineseScript", ChineseScript.entries, { it.storedValue }, { it.chineseScript }) { copy(chineseScript = it) },
        bool("serbianLatin", { it.serbianLatin }) { copy(serbianLatin = it) },
        bool("useNearbyText", { it.useNearbyText }) { copy(useNearbyText = it) },
        choice("transcriptionQuality", TranscriptionQuality.entries, { it.storedValue }, { it.transcriptionQuality }) {
            copy(transcriptionQuality = it)
        },
        Entry(
            "learnFromCorrections",
            { it.learnFromCorrections },
            { state, value -> (value as? Boolean)?.let { state.copy(learnFromCorrections = it) } },
        ),
        bool("grammarSureOnly", { it.grammarSureOnly }) { copy(grammarSureOnly = it) },
        bool("typingSuggestions", { it.suggestionsEnabled }) { copy(suggestionsEnabled = it) },
        bool("autocorrect", { it.correctionsEnabled }) { copy(correctionsEnabled = it) },
        choice("autocorrectStrength", AutocorrectStrength.entries, { it.storedValue }, { it.autocorrectStrength }) {
            copy(autocorrectStrength = it)
        },
        bool("autoCapitalize", { it.autoCapitalizeEnabled }) { copy(autoCapitalizeEnabled = it) },
        bool("swipeTyping", { it.swipeTypingEnabled }) { copy(swipeTypingEnabled = it) },
        bool("quickAccents", { it.quickAccentsEnabled }) { copy(quickAccentsEnabled = it) },
        bool("emojiSuggestions", { it.emojiSuggestionsEnabled }) { copy(emojiSuggestionsEnabled = it) },
        bool("suggestSwearWords", { it.suggestSwearWords }) { copy(suggestSwearWords = it) },
        bool("spaceCursor", { it.spaceCursorEnabled }) { copy(spaceCursorEnabled = it) },
        bool("numberRow", { it.numberRowEnabled }) { copy(numberRowEnabled = it) },
        bool("keyHaptics", { it.keyHapticsEnabled }) { copy(keyHapticsEnabled = it) },
        choice("keyboardHeight", KeyboardHeight.entries, ::keyboardHeightName, { it.keyboardHeight }) { copy(keyboardHeight = it) },
        choice("oneHandedKeyboard", OneHandedMode.entries, { it.storedValue }, { it.oneHandedMode }) { copy(oneHandedMode = it) },
        bool("clipboardHistory", { it.clipboardHistoryEnabled }) { copy(clipboardHistoryEnabled = it) },
        choice("clipboardRetention", ClipboardRetention.entries, ::clipboardRetentionName, { it.clipboardRetention }) {
            copy(clipboardRetention = it)
        },
        setting("typingLayouts", { it.keyboardLayouts }) { settings, value ->
            // Unknown layouts are dropped, not the list: a file from a newer app
            // may name one this build does not have.
            val ids = (value as? List<*>)?.filterIsInstance<String>()
                ?.filter { KeyboardLanguages.layout(it) != null }?.distinct()
            if (ids.isNullOrEmpty()) null else settings.copy(keyboardLayouts = ids)
        },
        bool("writingCheck", { it.typingGrammar }) { copy(typingGrammar = it) },
        bool("writingClarity", { it.writingClarity }) { copy(writingClarity = it) },
        bool("writingEngagement", { it.writingEngagement }) { copy(writingEngagement = it) },
        bool("writingDelivery", { it.writingDelivery }) { copy(writingDelivery = it) },
        bool("writingSerialComma", { it.writingSerialComma }) { copy(writingSerialComma = it) },
        bool("writingTone", { it.writingTone }) { copy(writingTone = it) },
        bool("typoAutoFix", { it.typoAutoFix }) { copy(typoAutoFix = it) },
    )

    /** Settings only Android has. iOS ignores them, as Android ignores `ios.` names. */
    private val androidOnly: List<Entry> = listOf(
        choice("android.dictationSound", DictationTone.entries, { it.id }, { it.dictationTone }) { copy(dictationTone = it) },
        choice("android.failedAudioHours", AudioRetention.entries, { it.hours }, { it.audioRetention }) { copy(audioRetention = it) },
        choice("android.modelIdleTimeout", ModelIdleTimeout.entries, { it.storedValue }, { it.chosenModelIdleTimeout }) {
            copy(chosenModelIdleTimeout = it)
        },
        bool("android.transcribeWhileRecording", { it.transcribeWhileRecording }) { copy(transcribeWhileRecording = it) },
        bool("android.dictationUsesPersonalDictionary", { it.syncWhisperDictionary }) { copy(syncWhisperDictionary = it) },
        bool("android.doubleSpacePeriod", { it.doubleSpacePeriod }) { copy(doubleSpacePeriod = it) },
        bool("android.numberKeyHints", { it.numberKeyHintsEnabled }) { copy(numberKeyHintsEnabled = it) },
        bool("android.longPressSymbols", { it.longPressSymbolsEnabled }) { copy(longPressSymbolsEnabled = it) },
        bool("android.keySound", { it.keySoundEnabled }) { copy(keySoundEnabled = it) },
        bool("android.keyPopup", { it.keyPopupEnabled }) { copy(keyPopupEnabled = it) },
        choice("android.splitKeyboard", SplitKeyboard.entries, { it.storedValue }, { it.splitKeyboard }) { copy(splitKeyboard = it) },
        bool("android.wallpaperColors", { it.dynamicColorEnabled }) { copy(dynamicColorEnabled = it) },
        bool("android.asciiEmoji", { it.asciiEmojiEnabled }) { copy(asciiEmojiEnabled = it) },
        bool("android.clipboardChip", { it.clipboardChipEnabled }) { copy(clipboardChipEnabled = it) },
        bool("android.learnTypingFixes", { it.learnTypingFixes }) { copy(learnTypingFixes = it) },
        choice("android.emojiSkinTone", (0..5).toList(), { it }, { it.emojiSkinTone }) { copy(emojiSkinTone = it) },
        bool("android.floatingMicInsertsText", { it.automaticInsertion }) { copy(automaticInsertion = it) },
        choice("android.floatingMic", BubbleBehavior.entries, { it.name.lowercase() }, { it.bubbleBehavior }) {
            copy(bubbleBehavior = it)
        },
        setting("android.floatingMicExcludedApps", { it.excludedPackages.sorted() }) { settings, value ->
            (value as? List<*>)?.filterIsInstance<String>()?.let { settings.copy(excludedPackages = it.toSet()) }
        },
    )

    private val all = shared + androidOnly

    val sharedNames: List<String> get() = shared.map { it.name }

    val names: List<String> get() = all.map { it.name }

    fun export(state: RestorableSettings): Map<String, Any> = buildMap {
        for (entry in all) entry.read(state)?.let { put(entry.name, it) }
    }

    /** The outcome of applying a file's settings. */
    data class Applied(
        val state: RestorableSettings,
        /** Names this app knows whose value it could not take. */
        val skipped: List<String>,
        val restored: Int,
    )

    /**
     * [state] with every setting in [values] this app knows applied. Names it
     * does not know are ignored; a known name with a value it cannot take
     * leaves that setting as it was and is reported in [Applied.skipped].
     */
    fun apply(values: Map<String, Any>, state: RestorableSettings): Applied {
        var next = state
        val skipped = mutableListOf<String>()
        var restored = 0
        for (entry in all) {
            val value = values[entry.name] ?: continue
            val applied = entry.write(next, value)
            if (applied == null) {
                skipped += entry.name
            } else {
                next = applied
                restored++
            }
        }
        return Applied(next, skipped, restored)
    }
}
