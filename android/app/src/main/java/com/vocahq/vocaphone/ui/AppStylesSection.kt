package com.vocahq.vocaphone.ui

import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import com.vocahq.vocaphone.core.AppStyle
import com.vocahq.vocaphone.core.WritingStyle

/**
 * "Casual in WhatsApp, Formal in Gmail": the apps with a writing style of
 * their own. Each row's first choice puts the app back on the global style.
 *
 * Apps are added from the keyboard (Style, then "Only in <app>"), which is
 * where the app is known. [installedApps] is only filled in the X build, which
 * may already list launcher apps for its exclusion list; the keyboard builds
 * do not ask Android to see every installed app for this.
 */
@Composable
fun AppStylesSection(
    global: WritingStyle,
    appStyles: List<AppStyle>,
    installedApps: List<InstalledApp>,
    onAppStyle: (packageName: String, label: String, style: WritingStyle?) -> Unit,
) {
    var choosingApp by remember { mutableStateOf(false) }
    var adding by remember { mutableStateOf<InstalledApp?>(null) }
    val sameAsEverywhere = "Same as everywhere (${global.displayName})"
    val addable = installedApps.filter { app -> appStyles.none { it.packageName == app.packageName } }
    SettingsGroup(
        title = "Style per app",
        footer = AppStylesCopy.FOOTER,
    ) {
        if (appStyles.isEmpty()) {
            SettingsGroupContent {
                Text(
                    "Every app uses ${global.displayName}. ${AppStylesCopy.EMPTY}",
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        }
        appStyles.forEachIndexed { index, appStyle ->
            if (index > 0) SettingsDivider()
            SettingsChoiceRow(
                title = appStyle.label,
                options = listOf<WritingStyle?>(null) + WritingStyle.entries,
                selected = appStyle.style,
                label = { it?.displayName ?: sameAsEverywhere },
                detail = { it?.detail ?: "" },
                supporting = appStyle.style.displayName,
                onSelect = { onAppStyle(appStyle.packageName, appStyle.label, it) },
            )
        }
        if (addable.isNotEmpty()) {
            SettingsDivider()
            SettingsNavRow(title = "Add an app", onClick = { choosingApp = true })
        }
    }
    if (choosingApp) {
        SettingsChoiceDialog(
            title = "Add an app",
            options = addable,
            selected = null,
            label = { it?.label.orEmpty() },
            detail = { "" },
            optionEnabled = { true },
            onSelect = { app ->
                choosingApp = false
                adding = app
            },
            onDismiss = { choosingApp = false },
        )
    }
    adding?.let { app ->
        SettingsChoiceDialog(
            title = "Style in ${app.label}",
            options = WritingStyle.entries,
            selected = global,
            label = { it.displayName },
            detail = { it.detail },
            optionEnabled = { true },
            onSelect = { style ->
                adding = null
                onAppStyle(app.packageName, app.label, style)
            },
            onDismiss = { adding = null },
        )
    }
}

internal object AppStylesCopy {
    const val EMPTY = "To give an app its own style, open Style on the keyboard while typing in it " +
        "and choose “Only in” that app."
    const val FOOTER = "An app's own style wins over the one above. This list stays on this phone: " +
        "it is not in backups, usage reports or diagnostics."
}
