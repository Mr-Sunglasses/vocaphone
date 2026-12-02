package com.vocahq.vocaphone.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import com.vocahq.vocaphone.core.TranscriptionLanguage
import com.vocahq.vocaphone.local.DeviceProfile
import com.vocahq.vocaphone.local.FavouriteLanguage
import com.vocahq.vocaphone.local.FavouriteLanguages
import com.vocahq.vocaphone.local.LocalModelCatalog
import com.vocahq.vocaphone.local.LocalModelDescriptor
import com.vocahq.vocaphone.local.LocalModelState

/**
 * Voice model's "Keyboard languages": the two or three languages the
 * keyboard's language button cycles through, each with the model that hears
 * it. A favourite whose model is not on the phone offers the download here,
 * which is also where the keyboard sends a tap on it.
 */
@Composable
internal fun FavouriteLanguagesGroup(
    favourites: List<FavouriteLanguage>,
    localModels: LocalModelState,
    deviceLanguages: List<String>,
    onChange: (List<FavouriteLanguage>) -> Unit,
    onDownload: (LocalModelDescriptor) -> Unit,
) {
    val profile = remember(localModels.totalRamGB, deviceLanguages) {
        DeviceProfile.current(totalRamGB = localModels.totalRamGB, languages = deviceLanguages)
    }
    var adding by remember { mutableStateOf(false) }
    var choosingModelFor by remember { mutableStateOf<FavouriteLanguage?>(null) }

    SettingsGroup(
        title = "Keyboard languages",
        footer = when {
            favourites.size < FavouriteLanguages.MIN_SHOWN ->
                "Add two or three languages you dictate in. The keyboard then shows the " +
                    "language beside the mic, and a tap switches to the next one and its model."
            else ->
                "Tap the language beside the keyboard's mic to switch. Each language uses " +
                    "the model shown here."
        },
    ) {
        favourites.forEachIndexed { index, favourite ->
            if (index > 0) SettingsDivider()
            val model = LocalModelCatalog.find(favourite.modelId)
            val downloaded = favourite.modelId in localModels.downloaded
            FavouriteRow(
                favourite = favourite,
                model = model,
                downloaded = downloaded,
                downloading = localModels.downloading == favourite.modelId,
                // One transfer at a time: starting another cancels the one in
                // flight and deletes its partial files.
                canDownload = localModels.downloading == null,
                progress = localModels.progress,
                onChooseModel = { choosingModelFor = favourite },
                onDownload = { model?.let(onDownload) },
                onRemove = { onChange(FavouriteLanguages.remove(favourites, favourite.language)) },
            )
        }
        if (favourites.size < FavouriteLanguages.MAX) {
            if (favourites.isNotEmpty()) SettingsDivider()
            SettingsNavRow(
                title = "Add a language",
                supporting = if (favourites.isEmpty()) "None yet" else null,
                onClick = { adding = true },
            )
        }
    }

    if (adding) {
        // Languages some model this phone can run hears, downloaded or not.
        // The rest are greyed rather than offered and silently ignored.
        val addable = remember(profile, localModels.downloaded) {
            FavouriteLanguages.addableLanguages(profile, localModels.downloaded)
        }
        LanguagePickerSheet(
            selected = TranscriptionLanguage.AUTOMATIC,
            // An empty set would mean "no restriction" to the sheet.
            modelLanguages = addable.ifEmpty { setOf(NOTHING_ADDABLE) },
            detectsLanguageAutomatically = false,
            title = "Add a keyboard language",
            unavailableHeader = "No model this phone can run hears these",
            note = "Paired with the best model on this phone that hears it, or offered as a download when none does.",
            hidden = favourites.mapTo(mutableSetOf()) { TranscriptionLanguage.fromWire(it.language) } +
                TranscriptionLanguage.AUTOMATIC,
            onSelect = { language ->
                val code = language.wireValue
                val ranking = FavouriteLanguages.ranking(profile, code)
                FavouriteLanguages.defaultModel(code, localModels.downloaded, ranking)?.let { modelId ->
                    onChange(FavouriteLanguages.put(favourites, FavouriteLanguage(code, modelId)))
                }
            },
            onDismiss = { adding = false },
        )
    }

    choosingModelFor?.let { favourite ->
        val options = remember(favourite, localModels.downloaded, profile) {
            FavouriteLanguages.modelsFor(
                favourite.language,
                localModels.downloaded,
                FavouriteLanguages.ranking(profile, favourite.language),
            )
        }
        ModelChoiceDialog(
            language = TranscriptionLanguage.fromWire(favourite.language).displayName,
            options = options,
            selected = favourite.modelId,
            onSelect = { model ->
                onChange(FavouriteLanguages.put(favourites, favourite.copy(modelId = model.id)))
                choosingModelFor = null
            },
            onDismiss = { choosingModelFor = null },
        )
    }
}

@Composable
private fun FavouriteRow(
    favourite: FavouriteLanguage,
    model: LocalModelDescriptor?,
    downloaded: Boolean,
    downloading: Boolean,
    canDownload: Boolean,
    progress: Int,
    onChooseModel: () -> Unit,
    onDownload: () -> Unit,
    onRemove: () -> Unit,
) {
    val language = TranscriptionLanguage.fromWire(favourite.language)
    val status = when {
        model == null -> "Model no longer offered. Remove and add again."
        downloading -> "${model.displayName} · Downloading $progress%"
        downloaded -> model.displayName
        else -> "${model.displayName} · Not downloaded (${formatBytes(model.sizeBytes)})"
    }
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 56.dp)
            .clickable(enabled = downloaded, role = Role.Button, onClick = onChooseModel)
            .padding(start = 16.dp, end = 4.dp, top = 8.dp, bottom = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        Column(Modifier.weight(1f)) {
            Text(
                "${language.displayName} (${FavouriteLanguages.label(favourite.language)})",
                style = MaterialTheme.typography.bodyLarge,
            )
            Text(
                status,
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
        if (model != null && !downloaded && !downloading) {
            TextButton(onClick = onDownload, enabled = canDownload) { Text("Download") }
        }
        TextButton(onClick = onRemove) { Text("Remove") }
    }
}

@Composable
private fun ModelChoiceDialog(
    language: String,
    options: List<LocalModelDescriptor>,
    selected: String,
    onSelect: (LocalModelDescriptor) -> Unit,
    onDismiss: () -> Unit,
) {
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("Model for $language") },
        text = {
            Column(Modifier.selectableGroup()) {
                options.forEach { model ->
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .heightIn(min = 48.dp)
                            .selectable(
                                selected = model.id == selected,
                                role = Role.RadioButton,
                                onClick = { onSelect(model) },
                            ),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        RadioButton(selected = model.id == selected, onClick = null)
                        Text(
                            model.displayName,
                            style = MaterialTheme.typography.bodyLarge,
                            modifier = Modifier.padding(start = 12.dp),
                        )
                    }
                }
                Text(
                    "Only models on this phone that hear $language.",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.padding(top = 8.dp),
                )
            }
        },
        confirmButton = { TextButton(onClick = onDismiss) { Text("Done") } },
    )
}

/** Matches no language code: every row greyed. */
private const val NOTHING_ADDABLE = "-"
