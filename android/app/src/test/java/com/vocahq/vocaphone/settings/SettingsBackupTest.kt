package com.vocahq.vocaphone.settings

import com.vocahq.vocaphone.core.SettingsBackup
import com.vocahq.vocaphone.core.Snippet
import com.vocahq.vocaphone.core.WordReplacement
import com.vocahq.vocaphone.ime.AutocorrectMemory
import java.io.File
import java.util.Locale
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

/**
 * `assets/dictation/settings_backup.json`, which `SettingsBackupTests.swift`
 * reads too, so a settings file saved on either platform imports on the other.
 */
class SettingsBackupTest {
    private val fixture = JSONObject(File(root, "settings_backup.json").readText())
    private val expected = fixture.getJSONObject("expected")
    private val backupText = fixture.getJSONObject("backup").toString()

    private fun strings(array: JSONArray): List<String> = List(array.length()) { array.getString(it) }

    private fun objects(array: JSONArray): List<JSONObject> = List(array.length()) { array.getJSONObject(it) }

    private val fresh = RestorableSettings(VocaPhoneSettings(), learnFromCorrections = true)

    @Test
    fun `shared setting names match the fixture`() {
        assertEquals(strings(fixture.getJSONArray("sharedSettings")), BackupSettings.sharedNames)
    }

    @Test
    fun `platform-only names are prefixed`() {
        val shared = BackupSettings.sharedNames.toSet()
        for (name in BackupSettings.names - shared) assertTrue(name, name.startsWith("android."))
    }

    @Test
    fun `decodes the fixture, dropping entries of the wrong shape`() {
        val backup = SettingsBackup.decode(backupText)
        assertEquals(1, backup.schemaVersion)
        assertEquals(strings(expected.getJSONArray("customWords")), backup.customWords)
        assertEquals(strings(expected.getJSONArray("keyboardWords")), backup.keyboardWords)
        assertEquals(strings(expected.getJSONArray("blockedWords")), backup.blockedWords)
        assertEquals(
            objects(expected.getJSONArray("typingFixes")).map { SettingsBackup.TypingFix(it.getString("typed"), it.getString("fix")) },
            backup.typingFixes,
        )
        assertEquals(
            objects(expected.getJSONArray("replacements")).map {
                SettingsBackup.Replacement(it.getString("heard"), it.getString("written"))
            },
            backup.replacements,
        )
        assertEquals(
            objects(expected.getJSONArray("snippets")).map {
                SettingsBackup.SnippetEntry(it.getString("trigger"), it.getString("expansion"))
            },
            backup.snippets,
        )
        val model = expected.getJSONObject("voiceModel")
        assertEquals(SettingsBackup.VoiceModel(model.getBoolean("onDevice"), model.getString("id")), backup.voiceModel)
    }

    @Test
    fun `turns away what is not a usable file`() {
        for (case in objects(fixture.getJSONArray("rejected"))) {
            val failure = try {
                SettingsBackup.decode(case.getString("text"))
                fail(case.getString("why"))
                return
            } catch (error: SettingsBackup.InvalidBackup) {
                error.failure
            }
            val want = when (case.getString("error")) {
                "newerVersion" -> SettingsBackup.Failure.NEWER_VERSION
                else -> SettingsBackup.Failure.NOT_SETTINGS_FILE
            }
            assertEquals(case.getString("why"), want, failure)
        }
    }

    @Test
    fun `a file with only the required keys changes nothing`() {
        val backup = SettingsBackup.decode(fixture.getJSONObject("minimal").getString("text"))
        val outcome = SettingsRestore.restore(backup, fresh)
        assertEquals(fresh, outcome.state)
        assertEquals(0, outcome.report.settingsRestored)
        assertEquals(SettingsRestore.ModelOutcome.None, outcome.report.model)
    }

    @Test
    fun `importing the fixture then exporting gives the expected settings`() {
        val outcome = SettingsRestore.restore(SettingsBackup.decode(backupText), fresh)
        val exported = SettingsBackup.decode(
            SettingsRestore.export(outcome.state, outcome.typingFixes, "2026-12-02T10:00:00Z", "test").encode(),
        )
        val after = expected.getJSONObject("settingsAfterImport")
        for (name in after.keys()) {
            val want = when (val value = after.get(name)) {
                is JSONArray -> strings(value)
                else -> value
            }
            assertEquals(name, want, exported.settings[name])
        }
        val skipped = strings(expected.getJSONArray("skippedSettings"))
        assertEquals(skipped.sorted(), outcome.report.settingsSkipped.sorted())
        val original = fixture.getJSONObject("backup").getJSONObject("settings")
        for (name in skipped) assertNotEquals(name, original.get(name), exported.settings[name])

        assertEquals(strings(expected.getJSONArray("customWords")), exported.customWords)
        assertEquals(strings(expected.getJSONArray("blockedWords")).toSet(), exported.blockedWords.toSet())
        assertEquals(
            strings(expected.getJSONArray("keyboardWords")).map { it.lowercase(Locale.ROOT) }.toSet(),
            exported.keyboardWords.map { it.lowercase(Locale.ROOT) }.toSet(),
        )
        assertEquals(
            objects(expected.getJSONArray("typingFixes")).map { it.getString("typed") to it.getString("fix") },
            outcome.typingFixes,
        )
        val model = expected.getJSONObject("voiceModel")
        assertEquals(SettingsBackup.VoiceModel(true, model.getString("id")), exported.voiceModel)
        assertEquals(SettingsRestore.ModelOutcome.Selected(model.getString("id")), outcome.report.model)
        assertFalse(outcome.state.learnFromCorrections)
        // Names this app does not know are ignored rather than failing the import.
        assertTrue(outcome.state.settings.keySoundEnabled)
    }

    @Test
    fun `import merges lists into what the phone has`() {
        val merge = fixture.getJSONObject("merge")
        val existing = merge.getJSONObject("existing")
        val want = merge.getJSONObject("expected")
        var ids = 0
        val phone = fresh.copy(
            settings = VocaPhoneSettings(
                customVocabulary = strings(existing.getJSONArray("customWords")).joinToString("\n"),
                replacements = objects(existing.getJSONArray("replacements")).map {
                    WordReplacement(heard = it.getString("heard"), written = it.getString("written"))
                },
                snippets = objects(existing.getJSONArray("snippets")).map {
                    Snippet(id = "existing", trigger = it.getString("trigger"), expansion = it.getString("expansion"))
                },
            ),
        )
        val merged = SettingsRestore.restore(SettingsBackup.decode(backupText), phone) { "new-${ids++}" }.state.settings
        assertEquals(strings(want.getJSONArray("customWords")), SettingsRestore.vocabularyTerms(merged.customVocabulary))
        assertEquals(
            objects(want.getJSONArray("replacements")).map { strings(it.getJSONArray("heardForms")) to it.getString("written") },
            merged.replacements.map { it.heardForms to it.written },
        )
        assertEquals(
            objects(want.getJSONArray("snippets")).map { it.getString("trigger") to it.getString("expansion") },
            merged.snippets.map { it.trigger to it.expansion },
        )
    }

    @Test
    fun `an unknown voice model leaves the selection alone`() {
        val text = """{"format":"vocaphone-settings","schemaVersion":1,"voiceModel":{"onDevice":true,"id":"no-such-model"}}"""
        val phone = fresh.copy(settings = VocaPhoneSettings(localModelId = "sense-voice"))
        val outcome = SettingsRestore.restore(SettingsBackup.decode(text), phone)
        assertEquals("sense-voice", outcome.state.settings.localModelId)
        assertEquals(SettingsRestore.ModelOutcome.Unavailable("no-such-model"), outcome.report.model)
    }

    @Test
    fun `a model this build cannot run leaves the selection alone`() {
        // The fdroid build has no sherpa: the picker's own test refuses the
        // fixture's Parakeet, so the import keeps the phone's Whisper model.
        val fdroid = { model: com.vocahq.vocaphone.local.LocalModelDescriptor ->
            com.vocahq.vocaphone.local.LocalModelCatalog.isUsableOnDevice(model, totalRamGB = 8, sherpaAvailable = false)
        }
        val text = """{"format":"vocaphone-settings","schemaVersion":1,""" +
            """"voiceModel":{"onDevice":true,"id":"parakeet-tdt-ctc-110m-en"}}"""
        val phone = fresh.copy(settings = VocaPhoneSettings(localModelId = "base-q8_0"))
        val refused = SettingsRestore.restore(SettingsBackup.decode(text), phone, canRunModel = fdroid)
        assertEquals("base-q8_0", refused.state.settings.localModelId)
        assertEquals(SettingsRestore.ModelOutcome.Unavailable("parakeet-tdt-ctc-110m-en"), refused.report.model)

        val full = SettingsRestore.restore(SettingsBackup.decode(text), phone, canRunModel = { true })
        assertEquals("parakeet-tdt-ctc-110m-en", full.state.settings.localModelId)
    }

    @Test
    fun `a gateway phone's file does not switch this phone to a gateway`() {
        val text = """{"format":"vocaphone-settings","schemaVersion":1,"voiceModel":{"onDevice":false,"id":""}}"""
        val outcome = SettingsRestore.restore(SettingsBackup.decode(text), fresh)
        assertTrue(outcome.state.settings.localTranscriptionEnabled)
        assertEquals(SettingsRestore.ModelOutcome.Gateway, outcome.report.model)
    }

    @Test
    fun `export never carries the gateway, its token or the clipboard`() {
        val phone = fresh.copy(
            settings = VocaPhoneSettings(
                gatewayUrl = "https://user:secret@gateway.example:8765",
                hasToken = true,
                clipboardHistory = listOf("copied secret text"),
                dismissedClipboardText = "copied secret text",
            ),
        )
        val text = SettingsRestore.export(phone, emptyList(), "2026-12-02T10:00:00Z", "test").encode()
        assertFalse(text.contains("gateway.example"))
        assertFalse(text.contains("copied secret text"))
        val lowered = text.lowercase(Locale.ROOT)
        for (fragment in strings(fixture.getJSONArray("forbiddenKeyFragments"))) {
            assertFalse(fragment, lowered.contains("\"$fragment") || Regex("\"[^\"]*$fragment[^\"]*\"\\s*:").containsMatchIn(lowered))
        }
    }

    @Test
    fun `a learned typing fix round-trips through the memory`() {
        val memory = AutocorrectMemory.EMPTY.withLearnedFix("teh", "the").withPick("wierd", "weird")
        assertEquals(listOf("teh" to "the"), memory.learnedFixes())
        // A typo the phone already has history for keeps it.
        assertEquals(memory, memory.withLearnedFix("wierd", "wired"))
    }

    private fun backupWith(words: String = "", snippets: String = "[]"): SettingsBackup = SettingsBackup.decode(
        """{"format":"vocaphone-settings","schemaVersion":1,"words":{$words},"snippets":$snippets}""",
    )

    @Test
    fun `a full blocked list keeps every word it had`() {
        val full = (1..BlockedSuggestions.CAPACITY).joinToString(", ") { "word$it" }
        val phone = fresh.copy(settings = VocaPhoneSettings(blockedSuggestions = full))
        val outcome = SettingsRestore.restore(backupWith(""""blocked":["brandnew"]"""), phone)
        assertEquals(BlockedSuggestions.words(full), BlockedSuggestions.words(outcome.state.settings.blockedSuggestions))
        assertEquals(0, outcome.report.wordsAdded)
    }

    @Test
    fun `this phone's blocks and kept words win over the file`() {
        val phone = fresh.copy(
            settings = VocaPhoneSettings(blockedSuggestions = "kanishk", personalDictionary = "darn"),
        )
        val outcome = SettingsRestore.restore(
            backupWith(""""keyboard":["Kanishk","Parakeet"],"blocked":["darn","heck"]"""),
            phone,
        )
        val settings = outcome.state.settings
        assertEquals(setOf("kanishk", "heck"), BlockedSuggestions.words(settings.blockedSuggestions))
        assertEquals(listOf("darn", "Parakeet"), com.vocahq.vocaphone.ime.PersonalDictionary.terms(settings.personalDictionary))
    }

    @Test
    fun `a full typing-fix memory takes nothing more`() {
        val full = (1..AutocorrectMemory.CAPACITY).fold(AutocorrectMemory.EMPTY) { memory, n ->
            memory.withPick("typo$n", "fix$n")
        }
        assertEquals(0, full.room)
        assertEquals(full, full.withLearnedFix("teh", "the"))
        val outcome = SettingsRestore.restore(
            backupWith(""""typingFixes":[{"typed":"teh","fix":"the"},{"typed":"adn","fix":"and"}]"""),
            fresh,
            fixRoom = 1,
        )
        assertEquals(listOf("teh" to "the"), outcome.typingFixes)
    }

    @Test
    fun `typos the store would refuse never use up the last free slot`() {
        // One slot left, and a typo this phone is still learning (one pick,
        // not yet a fix) listed first: it is not the one that takes the slot.
        val oneFree = (1 until AutocorrectMemory.CAPACITY - 1).fold(AutocorrectMemory.EMPTY) { memory, n ->
            memory.withPick("typo$n", "fix$n")
        }.withPick("wierd", "weird")
        assertEquals(1, oneFree.room)
        assertEquals(null, oneFree.learnedFix("wierd"))
        val outcome = SettingsRestore.restore(
            backupWith(
                """"typingFixes":[{"typed":"Wierd","fix":"weird"},{"typed":"teh","fix":"the"},""" +
                    """{"typed":"TEH","fix":"then"},{"typed":"same","fix":"same"},{"typed":"adn","fix":"and"}]""",
            ),
            fresh,
            knownTypos = oneFree.typos,
            fixRoom = oneFree.room,
        )
        assertEquals(listOf("teh" to "the"), outcome.typingFixes)
        val imported = outcome.typingFixes.fold(oneFree) { memory, (typed, fix) -> memory.withLearnedFix(typed, fix) }
        assertEquals("the", imported.learnedFix("teh"))
        assertEquals(0, imported.room)
    }

    @Test
    fun `long saved text comes back whole`() {
        val long = "x".repeat(50_000)
        val phone = fresh.copy(
            settings = VocaPhoneSettings(snippets = listOf(Snippet(id = "a", trigger = "long one", expansion = long))),
        )
        val text = SettingsRestore.export(phone, emptyList(), "2026-12-02T10:00:00Z", "test").encodeForExport()
        val restored = SettingsRestore.restore(SettingsBackup.decode(text), fresh).state.settings
        assertEquals(long, restored.snippets.single().expansion)
    }

    @Test
    fun `export refuses a file too large to import again`() {
        val huge = "x".repeat(SettingsBackup.MAX_BYTES)
        val phone = fresh.copy(
            settings = VocaPhoneSettings(snippets = listOf(Snippet(id = "a", trigger = "huge", expansion = huge))),
        )
        val backup = SettingsRestore.export(phone, emptyList(), "2026-12-02T10:00:00Z", "test")
        try {
            backup.encodeForExport()
            fail("exported a file import would refuse")
        } catch (error: SettingsBackup.InvalidBackup) {
            assertEquals(SettingsBackup.Failure.TOO_LARGE_TO_EXPORT, error.failure)
        }
    }

    @Test
    fun `layouts never chosen export as the ones the keyboard shows`() {
        val backup = SettingsRestore.export(fresh, emptyList(), "2026-12-02T10:00:00Z", "test", defaultLayouts = listOf("en", "ru"))
        assertEquals(listOf("en", "ru"), backup.settings["typingLayouts"])
        val chosen = fresh.copy(settings = VocaPhoneSettings(keyboardLayouts = listOf("de")))
        assertEquals(
            listOf("de"),
            SettingsRestore.export(chosen, emptyList(), "t", "test", defaultLayouts = listOf("en")).settings["typingLayouts"],
        )
    }

    private companion object {
        val root: File = generateSequence(File("").absoluteFile) { it.parentFile }
            .map { File(it, "assets/dictation") }
            .first { File(it, "settings_backup.json").isFile }
    }
}
