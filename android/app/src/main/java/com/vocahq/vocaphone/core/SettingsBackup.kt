package com.vocahq.vocaphone.core

import java.util.Locale
import org.json.JSONArray
import org.json.JSONObject

/**
 * The file "Export settings" writes and "Import settings" reads: the user's
 * words, replacements, snippets and settings, in one versioned JSON document.
 * Mirrors `SettingsBackup.swift`, and the format is the same on both
 * platforms, so a file saved on an Android phone imports on an iPhone and the
 * other way round (`assets/dictation/settings_backup.json` holds both to it).
 *
 * What it never holds: the gateway address or token, transcripts and their
 * history, audio, or the voice models themselves. Only the model's id goes in;
 * the phone that imports it downloads the model again.
 *
 * [settings] are canonical names with JSON values, not storage keys, so a
 * rename in either app does not break a file already saved. Each platform
 * reads the names it knows and ignores the rest; names only one platform has
 * are prefixed `android.` or `ios.`. See `docs/settings-backup.md`.
 */
data class SettingsBackup(
    val schemaVersion: Int = SCHEMA_VERSION,
    val exportedAt: String = "",
    val exportedFrom: String = "",
    val appVersion: String = "",
    /** Dictation's custom words, as terms. */
    val customWords: List<String> = emptyList(),
    /** Words the keyboard learned or was taught: the personal dictionary here. */
    val keyboardWords: List<String> = emptyList(),
    /** Words long-pressed off the suggestion strip, lowercase. */
    val blockedWords: List<String> = emptyList(),
    /** Typing fixes the keyboard learned (typed → fix). */
    val typingFixes: List<TypingFix> = emptyList(),
    val replacements: List<Replacement> = emptyList(),
    val snippets: List<SnippetEntry> = emptyList(),
    val voiceModel: VoiceModel? = null,
    /** Canonical name → Boolean, Int, String or List<String>. */
    val settings: Map<String, Any> = emptyMap(),
) {
    data class TypingFix(val typed: String, val fix: String)
    data class Replacement(val heard: String, val written: String)
    data class SnippetEntry(val trigger: String, val expansion: String)

    /** Which voice model the phone used. [onDevice] false means a gateway. */
    data class VoiceModel(val onDevice: Boolean, val id: String)

    /** Why a file was turned away, worded for the person who picked it. */
    enum class Failure(val message: String) {
        NOT_SETTINGS_FILE("This file is not a VocaPhone settings file."),
        NEWER_VERSION("This file was saved by a newer version of VocaPhone. Update the app, then import it again."),
        TOO_LARGE("This file is too large to be a VocaPhone settings file."),
        TOO_LARGE_TO_EXPORT("Your words and snippets are too large for one settings file. Nothing was saved."),
    }

    class InvalidBackup(val failure: Failure) : Exception(failure.message)

    fun encode(): String {
        val root = JSONObject()
        root.put("format", FORMAT)
        root.put("schemaVersion", schemaVersion)
        if (exportedAt.isNotEmpty()) root.put("exportedAt", exportedAt)
        if (exportedFrom.isNotEmpty()) root.put("exportedFrom", exportedFrom)
        if (appVersion.isNotEmpty()) root.put("appVersion", appVersion)
        root.put(
            "words",
            JSONObject()
                .put("custom", JSONArray(customWords))
                .put("keyboard", JSONArray(keyboardWords))
                .put("blocked", JSONArray(blockedWords))
                .put(
                    "typingFixes",
                    JSONArray(typingFixes.map { JSONObject().put("typed", it.typed).put("fix", it.fix) }),
                ),
        )
        root.put(
            "replacements",
            JSONArray(replacements.map { JSONObject().put("heard", it.heard).put("written", it.written) }),
        )
        root.put(
            "snippets",
            JSONArray(snippets.map { JSONObject().put("trigger", it.trigger).put("expansion", it.expansion) }),
        )
        voiceModel?.let { root.put("voiceModel", JSONObject().put("onDevice", it.onDevice).put("id", it.id)) }
        val settingsJson = JSONObject()
        for (name in settings.keys.sorted()) {
            when (val value = settings.getValue(name)) {
                is List<*> -> settingsJson.put(name, JSONArray(value.filterIsInstance<String>()))
                else -> settingsJson.put(name, value)
            }
        }
        root.put("settings", settingsJson)
        return root.toString(2)
    }

    /** [encode], or [InvalidBackup] when the file would be too large to import again. */
    fun encodeForExport(): String {
        val text = encode()
        if (text.toByteArray(Charsets.UTF_8).size > MAX_BYTES) throw InvalidBackup(Failure.TOO_LARGE_TO_EXPORT)
        return text
    }

    companion object {
        const val FORMAT = "vocaphone-settings"
        const val SCHEMA_VERSION = 1
        const val MIME_TYPE = "application/json"

        /**
         * A real file is a few kilobytes; this is far past any honest one. The
         * only limit: entries are never shortened or dropped for length, so
         * what is saved is what comes back. Export refuses a file past it
         * ([encodeForExport]) rather than save one that will not import.
         */
        const val MAX_BYTES = 2 * 1024 * 1024

        fun suggestedFileName(date: String): String = "vocaphone-settings-$date.json"

        /**
         * Reads [text], or throws [InvalidBackup]. Strict about what makes it
         * a VocaPhone file (format and an integer schema version no newer than
         * this app's); lenient about the contents, where an entry of the wrong
         * shape is dropped rather than failing the whole import. Unknown keys
         * anywhere are ignored.
         */
        fun decode(text: String): SettingsBackup {
            if (text.length > MAX_BYTES) throw InvalidBackup(Failure.TOO_LARGE)
            val root = runCatching { JSONObject(text) }.getOrNull()
                ?: throw InvalidBackup(Failure.NOT_SETTINGS_FILE)
            if (root.opt("format") != FORMAT) throw InvalidBackup(Failure.NOT_SETTINGS_FILE)
            val version = root.opt("schemaVersion")
            if (version !is Int || version < 1) throw InvalidBackup(Failure.NOT_SETTINGS_FILE)
            if (version > SCHEMA_VERSION) throw InvalidBackup(Failure.NEWER_VERSION)

            val words = root.optJSONObject("words")
            return SettingsBackup(
                schemaVersion = version,
                exportedAt = root.optString("exportedAt", ""),
                exportedFrom = root.optString("exportedFrom", ""),
                appVersion = root.optString("appVersion", ""),
                customWords = terms(words?.optJSONArray("custom")),
                keyboardWords = terms(words?.optJSONArray("keyboard")),
                blockedWords = terms(words?.optJSONArray("blocked")).map { it.lowercase(Locale.ROOT) }.distinct(),
                typingFixes = objects(words?.optJSONArray("typingFixes")).mapNotNull { entry ->
                    val typed = entry.stringOrNull("typed")?.trim().orEmpty()
                    val fix = entry.stringOrNull("fix")?.trim().orEmpty()
                    if (typed.isEmpty() || fix.isEmpty() || typed.equals(fix, ignoreCase = true)) null
                    else TypingFix(typed, fix)
                },
                replacements = objects(root.optJSONArray("replacements")).mapNotNull { entry ->
                    val heard = entry.stringOrNull("heard")?.trim().orEmpty()
                    val written = entry.stringOrNull("written")?.trim().orEmpty()
                    if (heard.isEmpty() || written.isEmpty()) null else Replacement(heard, written)
                },
                snippets = objects(root.optJSONArray("snippets")).mapNotNull { entry ->
                    val trigger = entry.stringOrNull("trigger")?.trim().orEmpty()
                    val expansion = entry.stringOrNull("expansion").orEmpty()
                    if (trigger.isEmpty() || expansion.isBlank()) null else SnippetEntry(trigger, expansion)
                },
                voiceModel = root.optJSONObject("voiceModel")?.let { model ->
                    val onDevice = model.opt("onDevice") as? Boolean ?: return@let null
                    VoiceModel(onDevice, model.stringOrNull("id")?.trim().orEmpty())
                },
                settings = settings(root.optJSONObject("settings")),
            )
        }

        /** Distinct non-blank strings, compared ignoring case, the first spelling kept. */
        private fun terms(array: JSONArray?): List<String> {
            if (array == null) return emptyList()
            val seen = mutableSetOf<String>()
            val result = mutableListOf<String>()
            for (index in 0 until array.length()) {
                val term = (array.opt(index) as? String)?.trim() ?: continue
                if (term.isNotEmpty() && seen.add(term.lowercase(Locale.ROOT))) result += term
            }
            return result
        }

        private fun objects(array: JSONArray?): List<JSONObject> {
            if (array == null) return emptyList()
            return (0 until array.length()).mapNotNull { array.opt(it) as? JSONObject }
        }

        private fun JSONObject.stringOrNull(name: String): String? = opt(name) as? String

        /** Booleans, integers, strings and string lists; anything else is dropped here. */
        private fun settings(json: JSONObject?): Map<String, Any> {
            if (json == null) return emptyMap()
            val result = LinkedHashMap<String, Any>()
            for (name in json.keys()) {
                when (val value = json.opt(name)) {
                    is Boolean -> result[name] = value
                    is Int -> result[name] = value
                    is Long -> if (value in Int.MIN_VALUE..Int.MAX_VALUE) result[name] = value.toInt()
                    is String -> result[name] = value
                    is JSONArray -> result[name] = (0 until value.length())
                        .mapNotNull { value.opt(it) as? String }
                }
            }
            return result
        }

        /**
         * [existing] with each of [imported] not already in it, compared
         * ignoring case. Import adds to a list and never takes anything away.
         */
        fun mergeTerms(existing: List<String>, imported: List<String>): List<String> {
            val seen = existing.map { it.lowercase(Locale.ROOT) }.toMutableSet()
            return existing + imported.filter { seen.add(it.lowercase(Locale.ROOT)) }
        }

        /**
         * Each imported heard form the phone does not already replace is added
         * the way Settings adds one ([WordReplacements.adding]). A heard form
         * the phone already has keeps the phone's written form.
         */
        fun mergeReplacements(existing: List<WordReplacement>, imported: List<Replacement>): List<WordReplacement> {
            var result = existing
            for (row in imported) {
                for (form in WordReplacement(heard = row.heard, written = row.written).heardForms) {
                    val known = result.any { replacement ->
                        replacement.heardForms.any { it.equals(form, ignoreCase = true) }
                    }
                    if (!known) result = WordReplacements.adding(form, row.written, result)
                }
            }
            return result
        }

        /** Imported snippets whose trigger the phone does not have yet, compared ignoring case. */
        fun mergeSnippets(existing: List<Snippet>, imported: List<SnippetEntry>, newId: () -> String): List<Snippet> {
            val triggers = existing.map { it.trigger.lowercase(Locale.ROOT) }.toMutableSet()
            return existing + imported
                .filter { triggers.add(it.trigger.lowercase(Locale.ROOT)) }
                .map { Snippet(id = newId(), trigger = it.trigger, expansion = it.expansion) }
        }
    }
}
