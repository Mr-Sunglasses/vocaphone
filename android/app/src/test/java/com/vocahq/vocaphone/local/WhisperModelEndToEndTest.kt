package com.vocahq.vocaphone.local

import com.vocahq.vocaphone.audio.SpeechAudioConditioning
import com.vocahq.vocaphone.core.DictatedTranscript
import com.vocahq.vocaphone.core.HallucinationGuard
import com.vocahq.vocaphone.core.TranscriptionQuality
import com.vocahq.vocaphone.core.WritingStyle
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.atomic.AtomicInteger
import kotlin.system.measureTimeMillis
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject
import org.junit.AfterClass
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.BeforeClass
import org.junit.Test

/**
 * The pinned whisper.cpp and the app's own JNI glue, built for this computer,
 * decoding synthesized speech with a real pinned model through the same
 * levelling, decode parameters and text finishing as a dictation on a phone.
 *
 * Every other test of this path stops short of native code, so a whisper.cpp
 * bump that returned empty or truncated text would pass them. This runs on the
 * CI host with no emulator. It is skipped unless `vocaphone.modelE2E` names a
 * directory; `just android model-test` builds the library, fetches the model,
 * speaks the scenarios and sets it. See `tools/model-e2e/`.
 */
class WhisperModelEndToEndTest {

    /**
     * With `vocaphone.modelE2E.report` set, records each scenario's missing
     * words to that file instead of failing. CI uses that to compare a
     * re-pinned model with the pin it replaces: a weaker model mishearing a
     * word is not a regression, the new pin doing worse than the old one is.
     */
    @Test
    fun everySentenceIsTyped() = runBlocking {
        val missingByScenario = scenarios().associate { scenario ->
            val text = dictate(scenario.samples())
            scenario.name to (scenario.markers.filterNot { text.lowercase().contains(it) } to text)
        }
        System.getProperty("vocaphone.modelE2E.report")?.let { path ->
            val report = JSONObject()
            missingByScenario.forEach { (name, result) -> report.put(name, JSONArray(result.first)) }
            File(path).writeText(report.toString(2))
            return@runBlocking
        }
        val failures = missingByScenario.mapNotNull { (name, result) ->
            val (missing, text) = result
            if (missing.isEmpty()) null else "$name: missing $missing in \"$text\""
        }
        assertTrue(failures.joinToString("\n"), failures.isEmpty())
    }

    /**
     * Where speech starts inside the audio whisper is handed decides what its
     * first token is, and that is exactly where a decoder regression shows up:
     * WhisperKit 1.1.0 ended such windows on the spot and returned nothing. A
     * dozen seconds of continuous speech from many offsets, most of them
     * mid-word, at full and at a whispered level, must all produce text.
     */
    @Test
    fun noWindowOfSpeechDecodesToNothing() = runBlocking {
        val speech = scenarios().single { it.name == "continuous" }.samples()
        val empty = mutableListOf<String>()
        for (gain in listOf(1f, 0.12f)) {
            for (step in 0 until 16) {
                val start = step * 8_000 + 3_000
                val window = speech.copyOfRange(start, minOf(speech.size, start + 12 * RATE))
                for (index in 0 until minOf(window.size, 3 * RATE)) window[index] *= gain
                if (dictate(window).isBlank()) empty += "${start.toDouble() / RATE}s x$gain"
            }
        }
        assertTrue("empty windows starting at $empty", empty.isEmpty())
    }

    /**
     * Transcribe while recording: every scenario dictated through
     * [WhisperIncrementalSession] frame by frame, as a phone fast enough to
     * keep up would, with chunks forced to eight seconds so the long scenarios
     * are cut and stitched. The host has no sherpa-onnx JNI, so a loudness
     * stand-in hears the pauses instead of Silero. It must type every marker
     * the whole-recording decode types: decoding at pauses may make a
     * dictation faster, never drop part of it. A marker the early decode
     * misheard is not a sentence it lost: Whisper Base slips on a different
     * word of eSpeak's with every version of it. See [hearsSentence].
     */
    @Test
    fun decodingAtPausesTypesWhatTheWholeRecordingDoes() = runBlocking {
        val failures = mutableListOf<String>()
        val report = StringBuilder()
        for (scenario in scenarios()) {
            val samples = scenario.samples()
            val whole = dictate(samples).lowercase()
            val (result, decodes) = dictateWhileRecording(samples)
            val text = if (result.isSafe) finish(result.transcription.text, result.speech).lowercase() else whole
            report.append(
                "${scenario.name}: safe=${result.isSafe} reused=${result.reusedEarlyDecode} " +
                    "decodes=$decodes trimmedMs=${result.trimmedMillis}\n  whole: $whole\n  early: $text\n",
            )
            val lost = scenario.markers.filter {
                whole.contains(it) && !text.contains(it) && !hearsSentence(scenario.sentences.getValue(it), text)
            }
            if (lost.isNotEmpty()) failures += "${scenario.name}: lost $lost in \"$text\" (whole: \"$whole\")"
        }
        println(report)
        assertTrue(failures.joinToString("\n"), failures.isEmpty())
    }

    private suspend fun dictateWhileRecording(samples: FloatArray): Pair<LocalIncrementalResult, Int> =
        coroutineScope {
            val inFlight = AtomicInteger()
            val decodes = AtomicInteger()
            val session = WhisperIncrementalSession(
                scope = this,
                prepare = {},
                detector = { LoudnessSpeechDetector(threshold = 0.02f) },
                decode = { levelled, heard ->
                    inFlight.incrementAndGet()
                    decodes.incrementAndGet()
                    try {
                        requireNotNull(context).transcribe(
                            levelled,
                            language = heard ?: "auto",
                            translateTo = "",
                            quality = TranscriptionQuality.DEFAULT,
                            prompt = "",
                            cropAudioContext = model.cropsAudioContext &&
                                TranscriptionQuality.DEFAULT.whisperCropsAudioContext,
                            threads = WhisperCpuConfig.preferredThreadCount(model.id),
                        )
                    } finally {
                        inFlight.decrementAndGet()
                    }
                },
                commitSamples = 8 * RATE,
            )
            for (start in samples.indices step RATE / 10) {
                val end = minOf(samples.size, start + RATE / 10)
                val frame = ShortArray(end - start) { (samples[start + it].coerceIn(-1f, 1f) * 32_767f).toInt().toShort() }
                assertTrue(session.offer(frame))
                // Let a decode the frame started run before the next frame.
                delay(1)
                while (inFlight.get() > 0) delay(5)
            }
            session.finish() to decodes.get()
        }

    private fun finish(raw: String, speech: HallucinationGuard.Speech): String = DictatedTranscript.finished(
        raw,
        style = WritingStyle.CASUAL,
        language = "en",
        repairSpeech = true,
        numbersAsDigits = true,
        spokenEmoji = true,
        speech = speech,
    )

    /** Custom vocabulary reaches whisper.cpp as an initial prompt. */
    @Test
    fun customVocabularyDoesNotEmptyTheTranscript() = runBlocking {
        val scenario = scenarios().single { it.name == "two_windows" }
        val text = dictate(scenario.samples(), vocabulary = "VocaPhone, Kanishk, whisper.cpp")
        val missing = scenario.markers.filterNot { text.lowercase().contains(it) }
        assertTrue("with vocabulary: missing $missing in \"$text\"", missing.isEmpty())
    }

    /**
     * A cancelled decode stops inside whisper.cpp rather than running to the
     * end, and the context is left usable: the next dictation's decode is not
     * stopped by the abort the last one asked for.
     */
    @Test
    fun cancellingStopsTheNativeDecodeAndLeavesTheContextUsable() = runBlocking {
        val scenario = scenarios().single { it.name == "two_windows" }
        val samples = SpeechAudioConditioning.condition(scenario.samples())
        // Its own context, because this one is released mid-test.
        val whisper = requireNotNull(
            WhisperContext.create(File(root, model.primaryFile.path).absolutePath),
        )
        val decode: suspend () -> LocalTranscription = {
            whisper.transcribe(
                samples.copyOf(),
                language = "auto",
                translateTo = "",
                quality = TranscriptionQuality.DEFAULT,
                prompt = "",
                cropAudioContext = model.cropsAudioContext && TranscriptionQuality.DEFAULT.whisperCropsAudioContext,
                threads = WhisperCpuConfig.preferredThreadCount(model.id),
            )
        }
        val full = measureTimeMillis { decode() }
        // Cancelled only once whisper.cpp is under way. A decode cancelled
        // while still queued never reaches native code, and would let this
        // pass with the abort broken.
        val started = Channel<Unit>(Channel.UNLIMITED)
        whisper.onNativeDecodeStart = { started.trySend(Unit) }

        val abandoned = async(Dispatchers.Default) { decode() }
        started.receive()
        delay(full / 10)
        abandoned.cancel()
        val next = decode()
        started.receive()
        assertTrue(abandoned.isCancelled)
        assertTrue("the decode after an abort was empty", next.text.isNotBlank())

        val stopped = async(Dispatchers.Default) { decode() }
        started.receive()
        delay(full / 10)
        // Release runs on the decode's own thread, so it starts only once the
        // cancelled native call has actually returned.
        val waited = measureTimeMillis {
            stopped.cancel()
            whisper.release()
        }
        assertTrue("waited ${waited}ms behind a cancelled ${full}ms decode", waited < full / 2)
    }

    private class Scenario(
        val name: String,
        val file: File,
        val markers: List<String>,
        val sentences: Map<String, String>,
    ) {
        fun samples(): FloatArray {
            // The scenario WAVs are 32-bit float, mono, 16 kHz.
            val bytes = file.readBytes()
            var offset = 12
            while (offset + 8 <= bytes.size) {
                val id = String(bytes, offset, 4, Charsets.US_ASCII)
                val size = ByteBuffer.wrap(bytes, offset + 4, 4).order(ByteOrder.LITTLE_ENDIAN).int
                if (id == "data") {
                    val floats = ByteBuffer.wrap(bytes, offset + 8, size)
                        .order(ByteOrder.LITTLE_ENDIAN)
                        .asFloatBuffer()
                    return FloatArray(floats.remaining()).also(floats::get)
                }
                offset += 8 + size
            }
            error("${file.name} has no data chunk")
        }
    }

    private fun scenarios(): List<Scenario> {
        val directory = File(requireNotNull(root), "scenarios")
        val manifest = JSONArray(File(directory, "scenarios.json").readText())
        return (0 until manifest.length()).map { index ->
            val entry = manifest.getJSONObject(index)
            val markers = entry.getJSONArray("markers")
            val sentences = entry.getJSONObject("sentences")
            Scenario(
                name = entry.getString("name"),
                file = File(directory, entry.getString("file")),
                markers = (0 until markers.length()).map(markers::getString),
                sentences = sentences.keys().asSequence().associateWith(sentences::getString),
            )
        }
    }

    /** What `LocalModelManager.transcribe` does with a finished recording. */
    private suspend fun dictate(samples: FloatArray, vocabulary: String = ""): String {
        val transcription = requireNotNull(context).transcribe(
            SpeechAudioConditioning.condition(samples),
            language = "auto",
            translateTo = "",
            quality = TranscriptionQuality.DEFAULT,
            prompt = whisperPrompt(vocabulary),
            cropAudioContext = model.cropsAudioContext && TranscriptionQuality.DEFAULT.whisperCropsAudioContext,
            threads = WhisperCpuConfig.preferredThreadCount(model.id),
        )
        return DictatedTranscript.finished(
            transcription.text,
            style = WritingStyle.CASUAL,
            language = "en",
            repairSpeech = true,
            numbersAsDigits = true,
            spokenEmoji = true,
        )
    }

    companion object {
        private const val RATE = 16_000
        private val root: String? = System.getProperty("vocaphone.modelE2E")
        private val model = requireNotNull(
            LocalModelCatalog.find(System.getProperty("vocaphone.modelE2E.model") ?: "base-q8_0"),
        )
        private var context: WhisperContext? = null

        @BeforeClass
        @JvmStatic
        fun loadModel() {
            assumeTrue("set -Dvocaphone.modelE2E; see just android model-test", root != null)
            val file = File(root, model.primaryFile.path)
            context = runBlocking { WhisperContext.create(file.absolutePath) }
            check(context != null) { "whisper.cpp could not load $file" }
        }

        @AfterClass
        @JvmStatic
        fun releaseModel() {
            runBlocking { context?.release() }
        }
    }
}
