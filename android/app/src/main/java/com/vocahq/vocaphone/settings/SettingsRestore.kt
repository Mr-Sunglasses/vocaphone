package com.vocahq.vocaphone.settings

import com.vocahq.vocaphone.core.SettingsBackup
import com.vocahq.vocaphone.ime.AutocorrectMemory
import com.vocahq.vocaphone.ime.PersonalDictionary
import com.vocahq.vocaphone.local.LocalModelCatalog
import com.vocahq.vocaphone.local.LocalModelDescriptor
import java.util.Locale
import java.util.UUID

/**
 * Turns this phone's state into a [SettingsBackup] and a backup back into
 * state, without touching storage, so both directions are tested against the
 * shared fixture. [SettingsBackupService] does the reading and writing.
 *
 * Import **merges**: words, replacements, snippets and typing fixes are added
 * to what the phone has, an entry it already has is kept as it is, and nothing
 * is removed. Every setting the file names replaces the phone's.
 */
object SettingsRestore {

    /** What the voice model in the file came to on this phone. */
    sealed interface ModelOutcome {
        /** The file names no model. */
        data object None : ModelOutcome

        /** Selected; the model may still have to be downloaded. */
        data class Selected(val id: String) : ModelOutcome

        /**
         * This build has no model by that id (another platform's, or retired),
         * or this build and phone cannot run it (sherpa in the fdroid build, or
         * too little memory): the picker would not offer it either.
         */
        data class Unavailable(val id: String) : ModelOutcome

        /** The other phone used a gateway, which a file never carries. */
        data object Gateway : ModelOutcome
    }

    data class Report(
        val wordsAdded: Int,
        val replacementsAdded: Int,
        val snippetsAdded: Int,
        val typingFixesAdded: Int,
        val settingsRestored: Int,
        val settingsSkipped: List<String>,
        val model: ModelOutcome,
    )

    data class Outcome(
        val state: RestorableSettings,
        val typingFixes: List<Pair<String, String>>,
        val report: Report,
    )

    fun export(
        state: RestorableSettings,
        typingFixes: List<Pair<String, String>>,
        exportedAt: String,
        appVersion: String,
        /**
         * The layouts the keyboard shows when none were ever chosen (it
         * follows the phone's languages). Exported in their place, so a phone
         * left on its defaults still carries its languages across.
         */
        defaultLayouts: List<String> = emptyList(),
    ): SettingsBackup {
        val settings = state.settings
        val exported = if (settings.keyboardLayouts.isEmpty() && defaultLayouts.isNotEmpty()) {
            state.copy(settings = settings.copy(keyboardLayouts = defaultLayouts))
        } else {
            state
        }
        return SettingsBackup(
            exportedAt = exportedAt,
            exportedFrom = "android",
            appVersion = appVersion,
            customWords = vocabularyTerms(settings.customVocabulary),
            keyboardWords = PersonalDictionary.terms(settings.personalDictionary),
            blockedWords = BlockedSuggestions.words(settings.blockedSuggestions).toList(),
            typingFixes = typingFixes.map { SettingsBackup.TypingFix(it.first, it.second) },
            replacements = settings.replacements.filter { it.isValid }
                .map { SettingsBackup.Replacement(it.heard, it.written) },
            snippets = settings.snippets.map { SettingsBackup.SnippetEntry(it.trigger, it.expansion) },
            voiceModel = if (settings.localTranscriptionEnabled && settings.localModelId.isNotEmpty()) {
                SettingsBackup.VoiceModel(onDevice = true, id = settings.localModelId)
            } else if (!settings.localTranscriptionEnabled) {
                SettingsBackup.VoiceModel(onDevice = false, id = "")
            } else {
                null
            },
            settings = BackupSettings.export(exported),
        )
    }

    fun restore(
        backup: SettingsBackup,
        state: RestorableSettings,
        /** Every typo this phone has a fix history for, learned or not ([AutocorrectMemory.typos]). */
        knownTypos: Set<String> = emptySet(),
        /** How many typos the typing-fix memory can still take without dropping one. */
        fixRoom: Int = Int.MAX_VALUE,
        /** The model picker's own test ([LocalModelManager.canRun]); a model failing it is left alone. */
        canRunModel: (LocalModelDescriptor) -> Boolean = { true },
        newId: () -> String = { UUID.randomUUID().toString() },
    ): Outcome {
        val applied = BackupSettings.apply(backup.settings, state)
        var settings = applied.state.settings

        val vocabulary = vocabularyTerms(settings.customVocabulary)
        val newTerms = SettingsBackup.mergeTerms(vocabulary, backup.customWords).drop(vocabulary.size)
        if (newTerms.isNotEmpty()) {
            val kept = settings.customVocabulary.trimEnd()
            settings = settings.copy(
                customVocabulary = (if (kept.isEmpty()) "" else "$kept\n") + newTerms.joinToString("\n"),
            )
        }

        // This phone's own choices win: a word it blocks is not taught back
        // from the file, a word it keeps is not blocked by the file, and a
        // full list takes nothing more rather than dropping what it has.
        val blocked = BlockedSuggestions.words(settings.blockedSuggestions)
        val dictionary = PersonalDictionary.terms(settings.personalDictionary)
        val kept = dictionary.map { it.lowercase(Locale.ROOT) }.toSet()
        val mergedDictionary = SettingsBackup.mergeTerms(
            dictionary,
            backup.keyboardWords.filter { PersonalDictionary.isSavable(it) && it.lowercase(Locale.ROOT) !in blocked },
        ).take(maxOf(dictionary.size, PersonalDictionary.CAPACITY))
        settings = settings.copy(personalDictionary = mergedDictionary.joinToString(", "))

        val newBlocked = backup.blockedWords.map { it.lowercase(Locale.ROOT) }
            .filter { it !in blocked && it !in kept && !it.contains(',') }
            .distinct()
            .take((BlockedSuggestions.CAPACITY - blocked.size).coerceAtLeast(0))
        if (newBlocked.isNotEmpty()) {
            settings = settings.copy(blockedSuggestions = (blocked.toList() + newBlocked).joinToString(", "))
        }

        val replacements = SettingsBackup.mergeReplacements(settings.replacements, backup.replacements)
        val snippets = SettingsBackup.mergeSnippets(settings.snippets, backup.snippets, newId)
        settings = settings.copy(replacements = replacements, snippets = snippets)

        val model = backup.voiceModel
        val modelOutcome = when {
            model == null -> ModelOutcome.None
            !model.onDevice -> ModelOutcome.Gateway
            LocalModelCatalog.find(model.id)?.let(canRunModel) != true -> ModelOutcome.Unavailable(model.id)
            else -> {
                settings = settings.copy(localTranscriptionEnabled = true, localModelId = model.id)
                ModelOutcome.Selected(model.id)
            }
        }

        // Everything the store would turn away goes before the room limit, so
        // a refused row never takes the place of one that fits.
        val fixes = backup.typingFixes
            .filter { fix ->
                val typed = AutocorrectMemory.key(fix.typed)
                val written = AutocorrectMemory.key(fix.fix)
                typed.isNotEmpty() && written.isNotEmpty() && typed != written && typed !in knownTypos
            }
            .distinctBy { AutocorrectMemory.key(it.typed) }
            .map { it.typed to it.fix }
            .take(fixRoom)

        val wordsAdded = newTerms.size + (mergedDictionary.size - dictionary.size) + newBlocked.size
        return Outcome(
            state = applied.state.copy(settings = settings),
            typingFixes = fixes,
            report = Report(
                wordsAdded = wordsAdded,
                replacementsAdded = replacements.sumOf { it.heardForms.size } -
                    state.settings.replacements.sumOf { it.heardForms.size },
                snippetsAdded = snippets.size - state.settings.snippets.size,
                typingFixesAdded = fixes.size,
                settingsRestored = applied.restored,
                settingsSkipped = applied.skipped,
                model = modelOutcome,
            ),
        )
    }

    /**
     * The dictation word list split the way the editor splits it: on lines and
     * commas, with no length cap, so a long phrase survives the round trip.
     */
    fun vocabularyTerms(raw: String): List<String> {
        val seen = mutableSetOf<String>()
        return raw.split('\n', ',')
            .map { it.trim() }
            .filter { it.isNotEmpty() && seen.add(it.lowercase(Locale.ROOT)) }
    }
}
