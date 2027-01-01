package com.vocahq.vocaphone.local

import com.vocahq.vocaphone.core.TranscriptionLanguage
import java.io.File

/**
 * Telegram's TinyASR, through `native/tinyasr`.
 *
 * One model holds one to a few languages and recognizes in exactly one at a
 * time. Which one is decided natively, for each part of the audio between two
 * pauses, among the languages it is given; see `native/tinyasr/src/plan.rs`,
 * which iOS shares.
 *
 * Not thread-safe: [LocalModelManager] decodes one window at a time.
 */
internal class TinyAsrEngine private constructor(private var handle: Long) {

    /**
     * [languages] are the codes this speaker may be using, their own first: one
     * is used without detection, and none allows every language of the model.
     */
    fun decode(samples: FloatArray, languages: List<String>): SherpaTranscript {
        check(handle != 0L) { "TinyASR is closed" }
        val (text, language) = nativeDecode(handle, samples, languages.joinToString(","))
            .map { it.toString(Charsets.UTF_8) }
        return SherpaTranscript(
            text = text,
            language = SherpaTranscript.languageCode(language.substringBefore('-')),
        )
    }

    fun release() {
        if (handle != 0L) nativeRelease(handle)
        handle = 0L
    }

    companion object {
        private const val VAD = "silero_vad.onnx"
        private const val DETECTOR = "tinylid.bin"

        private val loaded: Boolean by lazy {
            runCatching { System.loadLibrary("vocaphone_tinyasr") }.isSuccess
        }

        fun create(model: LocalModelDescriptor, directory: File, threads: Int): TinyAsrEngine {
            check(loaded) { "TinyASR is not in this build" }
            fun path(name: String): String {
                val file = File(directory, name)
                require(file.isFile) { "${model.displayName} is missing $name" }
                return file.absolutePath
            }
            // A model with one language has nothing to detect, and ships without it.
            val detector = if (model.files.any { it.path == DETECTOR }) path(DETECTOR) else ""
            return TinyAsrEngine(nativeCreate(path(model.primaryFile.path), path(VAD), detector, threads))
        }

        @JvmStatic private external fun nativeCreate(
            modelPath: String,
            vadPath: String,
            detectorPath: String,
            threads: Int,
        ): Long

        @JvmStatic private external fun nativeDecode(
            handle: Long,
            samples: FloatArray,
            languages: String,
        ): Array<ByteArray>

        @JvmStatic private external fun nativeRelease(handle: Long)
    }
}

/**
 * The languages a dictation in [requested] may be in, for a model that is told
 * them ([SherpaFamily.choosesAmongLanguages]); empty for every other model.
 *
 * An explicit choice is the only one. Automatic is whatever [spoken] -- the
 * phone's languages and keyboards, and the user's favourites, in that order --
 * the model has: a language is never a candidate only because the model knows
 * it, which would let a Spanish word turn an English sentence Portuguese. Empty
 * when it has none of them, which allows all of the model's.
 */
internal fun LocalModelDescriptor.candidateLanguages(requested: String, spoken: List<String>): List<String> = when {
    sherpaFamily?.choosesAmongLanguages != true -> emptyList()
    requested.isNotBlank() && coversLanguage(requested) -> listOf(requested)
    else -> spoken.mapNotNull(::catalogLanguageCode).distinct().filter(::coversLanguage)
}

/**
 * What Automatic listens for, as the language picker names it: [candidateLanguages],
 * or all of the model's when the user speaks none of them. Empty for a model
 * that is not told its languages, and for one with nothing to choose between.
 */
internal fun LocalModelDescriptor.automaticLanguages(spoken: List<String>): List<String> {
    if (sherpaFamily?.choosesAmongLanguages != true || languageCodes.size < 2) return emptyList()
    return candidateLanguages(TranscriptionLanguage.AUTOMATIC.wireValue, spoken)
        .ifEmpty { languageCodes.toList() }
        .map { TranscriptionLanguage.fromWire(it).displayName }
}
