package com.vocahq.vocaphone.settings

import com.vocahq.vocaphone.core.SettingsBackup
import com.vocahq.vocaphone.ime.KeyboardLanguages
import com.vocahq.vocaphone.local.LocalModelDescriptor
import java.time.Instant
import java.time.temporal.ChronoUnit

/**
 * "Export settings" and "Import settings": reads the stores into a
 * [SettingsBackup] and writes an imported one back. The file itself is opened
 * and saved by the caller, through the system file picker, wherever the person
 * chooses; nothing here touches the network or a fixed path.
 */
internal class SettingsBackupService(
    private val settings: SettingsRepository,
    private val correctionLearning: CorrectionLearningStore,
    private val typingFixes: TypingFixStore,
    /** Whether this build and phone can run a model: the picker's test. */
    private val canRunModel: (LocalModelDescriptor) -> Boolean,
) {
    suspend fun export(appVersion: String, now: Instant = Instant.now()): String {
        val state = RestorableSettings(settings.current(), correctionLearning.current().enabled)
        return SettingsRestore.export(
            state = state,
            typingFixes = typingFixes.learnedFixes(),
            exportedAt = now.truncatedTo(ChronoUnit.SECONDS).toString(),
            appVersion = appVersion,
            defaultLayouts = KeyboardLanguages.enabled(emptyList(), KeyboardLanguages.deviceLanguageTags()).map { it.id },
        ).encodeForExport()
    }

    /** Throws [SettingsBackup.InvalidBackup] before changing anything when [text] is not a usable file. */
    suspend fun import(text: String): SettingsRestore.Report {
        val backup = SettingsBackup.decode(text)
        val learning = correctionLearning.current().enabled
        val knownTypos = typingFixes.typos()
        val fixRoom = typingFixes.room()
        var outcome: SettingsRestore.Outcome? = null
        settings.restoreBackup { current ->
            SettingsRestore.restore(
                backup,
                RestorableSettings(current, learning),
                knownTypos,
                fixRoom = fixRoom,
                canRunModel = canRunModel,
            ).also { outcome = it }
                .state.settings
        }
        val result = checkNotNull(outcome)
        // The Settings picker prunes clips when the retention changes; a file
        // with a shorter retention has to drop the expired clips the same way.
        settings.pruneClipboardHistory()
        if (result.state.learnFromCorrections != learning) {
            correctionLearning.setEnabled(result.state.learnFromCorrections)
        }
        if (result.typingFixes.isNotEmpty()) typingFixes.importFixes(result.typingFixes)
        return result.report
    }
}
