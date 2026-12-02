package com.vocahq.vocaphone.core

/**
 * A writing style the user chose for one app ("Casual in WhatsApp, Formal in
 * Gmail"). [label] is the app's name as it was when the style was set, kept so
 * Settings can name the app without asking Android to see every installed
 * package.
 *
 * The list stays on the phone: in this app's private settings only, never in
 * usage reporting, diagnostics or an export. `allowBackup` is off, so it does
 * not leave in a backup either.
 */
data class AppStyle(
    val packageName: String,
    val label: String,
    val style: WritingStyle,
)

/** Resolving and storing per-app styles. Pure, so every rule is unit tested. */
object AppStyles {
    private const val FIELD = '\t'
    private const val RECORD = '\n'

    /**
     * The style a dictation into [packageName] is written in: that app's own
     * choice when there is one, otherwise the global [fallback]. A dictation
     * with no target app (the companion app's scratchpad) always gets [fallback].
     */
    fun resolve(fallback: WritingStyle, overrides: List<AppStyle>, packageName: String?): WritingStyle {
        if (packageName.isNullOrEmpty()) return fallback
        return overrides.firstOrNull { it.packageName == packageName }?.style ?: fallback
    }

    /** The app's own choice, or null when it follows the global style. */
    fun overrideFor(overrides: List<AppStyle>, packageName: String?): AppStyle? =
        packageName?.takeIf { it.isNotEmpty() }?.let { name -> overrides.firstOrNull { it.packageName == name } }

    /** [overrides] with [packageName] set to [style], sorted by app name. */
    fun setting(
        overrides: List<AppStyle>,
        packageName: String,
        label: String,
        style: WritingStyle,
    ): List<AppStyle> {
        if (packageName.isEmpty()) return overrides
        val name = cleanLabel(label).ifEmpty { overrideFor(overrides, packageName)?.label ?: packageName }
        return (overrides.filter { it.packageName != packageName } + AppStyle(packageName, name, style))
            .sortedWith(compareBy({ it.label.lowercase() }, { it.packageName }))
    }

    fun removing(overrides: List<AppStyle>, packageName: String): List<AppStyle> =
        overrides.filter { it.packageName != packageName }

    fun encode(overrides: List<AppStyle>): String = overrides.joinToString(RECORD.toString()) {
        listOf(it.packageName, it.style.wireValue, cleanLabel(it.label)).joinToString(FIELD.toString())
    }

    /**
     * Reads [encode]'s output. A line that does not parse, or names a style
     * this version does not know, is dropped rather than read as the default:
     * an unknown style quietly becoming Casual would be a surprise.
     */
    fun decode(stored: String?): List<AppStyle> {
        if (stored.isNullOrEmpty()) return emptyList()
        return stored.split(RECORD).mapNotNull { line ->
            val parts = line.split(FIELD, limit = 3)
            if (parts.size < 2 || parts[0].isEmpty()) return@mapNotNull null
            val style = WritingStyle.entries.firstOrNull { it.wireValue == parts[1] } ?: return@mapNotNull null
            AppStyle(parts[0], parts.getOrNull(2)?.ifEmpty { null } ?: parts[0], style)
        }.distinctBy { it.packageName }
    }

    /** App names are free text: no field or record separators inside them. */
    private fun cleanLabel(label: String): String =
        label.replace(Regex("[\\t\\r\\n]+"), " ").trim()
}
