package com.vocahq.vocaphone.ui

import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import com.vocahq.vocaphone.core.SettingsBackup
import com.vocahq.vocaphone.local.LocalModelCatalog
import com.vocahq.vocaphone.settings.SettingsRestore
import java.time.LocalDate

/** What the last Export or Import settings came to. */
sealed interface SettingsBackupResult {
    data object Exported : SettingsBackupResult
    data class Imported(val report: SettingsRestore.Report) : SettingsBackupResult
    data class Failed(val message: String) : SettingsBackupResult
}

/** The Back up and restore page's wiring, together so the screen's signature stays readable. */
data class SettingsBackupActions(
    val result: SettingsBackupResult? = null,
    val onExport: (Uri) -> Unit = {},
    val onImport: (Uri) -> Unit = {},
    val onLeave: () -> Unit = {},
)

/**
 * "Export settings" and "Import settings". The person picks where the file is
 * saved and which file is opened, through the system's own picker: nothing is
 * written anywhere they did not choose, and nothing goes over the network.
 */
@Composable
internal fun SettingsBackupPage(
    actions: SettingsBackupActions,
    downloadedModels: Set<String>,
    onOpenModels: () -> Unit,
) {
    val exporter = rememberLauncherForActivityResult(
        ActivityResultContracts.CreateDocument(SettingsBackup.MIME_TYPE),
    ) { uri -> uri?.let(actions.onExport) }
    // Some file providers label a .json file as plain text or as unknown bytes.
    val importer = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        uri?.let(actions.onImport)
    }
    DisposableEffect(Unit) { onDispose(actions.onLeave) }

    SettingsGroup(
        title = "Move to another phone",
        footer = "One file with your custom words, personal dictionary, replacements, snippets and " +
            "settings. It never holds your gateway address or token, transcripts or recordings, " +
            "and voice models are downloaded again. Import adds to what this phone has and " +
            "replaces the settings the file names. The file also opens in VocaPhone for iPhone.",
    ) {
        SettingsActionRow(
            title = "Export settings",
            supporting = "Choose where to save the file",
            onClick = {
                exporter.launch(SettingsBackup.suggestedFileName(LocalDate.now().toString()))
            },
        )
        SettingsDivider()
        SettingsActionRow(
            title = "Import settings",
            supporting = "Open a file saved from VocaPhone",
            onClick = { importer.launch(arrayOf("application/json", "text/plain", "application/octet-stream")) },
        )
    }

    when (val result = actions.result) {
        null -> Unit
        SettingsBackupResult.Exported -> SettingsGroup {
            SettingsGroupContent { Text("Settings exported.", style = MaterialTheme.typography.bodyMedium) }
        }
        is SettingsBackupResult.Failed -> SettingsGroup {
            SettingsGroupContent {
                Text(result.message, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.error)
            }
        }
        is SettingsBackupResult.Imported -> ImportReport(result.report, downloadedModels, onOpenModels)
    }
}

@Composable
private fun ImportReport(
    report: SettingsRestore.Report,
    downloadedModels: Set<String>,
    onOpenModels: () -> Unit,
) {
    SettingsGroup(title = "Imported") {
        SettingsGroupContent {
            Text(importSummary(report), style = MaterialTheme.typography.bodyMedium)
        }
        when (val model = report.model) {
            is SettingsRestore.ModelOutcome.Selected -> if (model.id !in downloadedModels) {
                SettingsDivider()
                SettingsNavRow(
                    title = "Download ${LocalModelCatalog.find(model.id)?.displayName ?: model.id}",
                    supporting = "Your voice model is selected but not on this phone yet",
                    onClick = onOpenModels,
                )
            }
            is SettingsRestore.ModelOutcome.Unavailable -> {
                SettingsDivider()
                SettingsNavRow(
                    title = "Choose a voice model",
                    supporting = "The file's model is not offered on this phone",
                    onClick = onOpenModels,
                )
            }
            SettingsRestore.ModelOutcome.Gateway -> {
                SettingsDivider()
                SettingsNavRow(
                    title = "Voice model unchanged",
                    supporting = "The file came from a phone that used a gateway. Set yours up in Speech.",
                    onClick = null,
                )
            }
            SettingsRestore.ModelOutcome.None -> Unit
        }
    }
}

internal fun importSummary(report: SettingsRestore.Report): String {
    fun count(n: Int, noun: String) = if (n == 1) "1 $noun" else "$n ${noun}s"
    val added = listOf(
        count(report.wordsAdded, "word"),
        count(report.replacementsAdded, "replacement"),
        count(report.snippetsAdded, "snippet"),
    ).joinToString(", ")
    val skipped = if (report.settingsSkipped.isEmpty()) "" else
        " ${count(report.settingsSkipped.size, "setting")} in the file could not be used here."
    return "Added $added. Restored ${count(report.settingsRestored, "setting")}.$skipped"
}
