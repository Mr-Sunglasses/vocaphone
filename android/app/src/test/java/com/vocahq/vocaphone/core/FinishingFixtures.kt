package com.vocahq.vocaphone.core

import java.io.File
import org.json.JSONObject

/**
 * The transcript-finishing fixtures under `assets/dictation/`, read from the
 * repository. The same files back the Swift tests (`FinishingFixtures.swift`),
 * so both apps finish a dictation the same way.
 */
internal object FinishingFixtures {
    val root: File = generateSequence(File("").absoluteFile) { it.parentFile }
        .map { File(it, "assets/dictation") }
        .first { it.isDirectory }

    /** The cases in section [name] of `assets/dictation/<file>`. */
    fun cases(file: String, name: String): List<JSONObject> {
        val array = JSONObject(File(root, file).readText()).getJSONArray(name)
        return List(array.length()) { array.getJSONObject(it) }
    }

    /** The strings in section [name] of `assets/dictation/<file>`. */
    fun strings(file: String, name: String): List<String> {
        val array = JSONObject(File(root, file).readText()).getJSONArray(name)
        return List(array.length()) { array.getString(it) }
    }
}
