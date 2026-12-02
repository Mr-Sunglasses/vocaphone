package com.vocahq.vocaphone.dictation

import java.io.File
import java.io.IOException
import java.nio.file.Files
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.runTest
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

/**
 * The retention rule for shared audio: VocaPhone keeps no copy. The decoded
 * WAV, and an upload copy made beside it, are gone once transcription ends,
 * however it ends.
 */
class SharedAudioScratchTest {
    private val root: File = Files.createTempDirectory("shared-audio-test").toFile()
    private val scratch = File(root, "shared-audio")

    @After
    fun cleanUp() {
        root.deleteRecursively()
    }

    private fun leftovers(): List<String> = scratch.listFiles()?.map { it.name }.orEmpty()

    @Test
    fun `success deletes the decoded audio and returns the transcript`() = runTest {
        var seen: File? = null
        val text = SharedAudioScratch.withTemporaryWav(
            scratch,
            decode = { wav -> wav.writeBytes(ByteArray(100)); 1_000L },
            use = { wav, duration ->
                seen = wav
                assertTrue(wav.isFile)
                assertEquals(1_000L, duration)
                // An upload copy beside it, as GatewayUploadAudio makes one.
                File(scratch, "gateway-upload-x").mkdirs()
                File(scratch, "gateway-upload-x/upload.m4a").writeBytes(ByteArray(10))
                "hello"
            },
        )
        assertEquals("hello", text)
        assertFalse(checkNotNull(seen).exists())
        assertEquals(emptyList<String>(), leftovers())
    }

    @Test
    fun `a decode failure deletes the partial file`() = runTest {
        try {
            SharedAudioScratch.withTemporaryWav<Long, String>(
                scratch,
                decode = { wav -> wav.writeBytes(ByteArray(100)); throw IOException("corrupt") },
                use = { _, _ -> fail("must not transcribe"); "" },
            )
            fail("expected the decode failure")
        } catch (expected: IOException) {
            assertEquals("corrupt", expected.message)
        }
        assertEquals(emptyList<String>(), leftovers())
    }

    @Test
    fun `a transcription failure deletes the audio`() = runTest {
        try {
            SharedAudioScratch.withTemporaryWav(
                scratch,
                decode = { wav -> wav.writeBytes(ByteArray(100)) },
                use = { _, _ -> throw IllegalStateException("engine") },
            )
            fail("expected the engine failure")
        } catch (expected: IllegalStateException) {
            assertEquals("engine", expected.message)
        }
        assertEquals(emptyList<String>(), leftovers())
    }

    @Test
    fun `closing the screen mid-transcription deletes the audio`() = runTest {
        val decoded = CompletableDeferred<File>()
        val job = launch {
            SharedAudioScratch.withTemporaryWav(
                scratch,
                decode = { wav -> wav.writeBytes(ByteArray(100)) },
                use = { wav, _ -> decoded.complete(wav); awaitCancellation() },
            )
        }
        val wav = decoded.await()
        assertTrue(wav.isFile)
        job.cancelAndJoin()
        assertFalse(wav.exists())
        assertEquals(emptyList<String>(), leftovers())
    }

    @Test
    fun `files a killed process left behind are swept before the next one`() = runTest {
        scratch.mkdirs()
        File(scratch, "orphan.wav").writeBytes(ByteArray(100))
        File(scratch, "gateway-upload-old").mkdirs()
        val names = SharedAudioScratch.withTemporaryWav(
            scratch,
            decode = { wav -> wav.writeBytes(ByteArray(1)) },
            use = { _, _ -> leftovers() },
        )
        assertEquals(1, names.size)
        assertTrue(names.single().endsWith(".wav"))
        assertFalse(names.single() == "orphan.wav")
    }

    @Test
    fun `a second file waits for the first instead of sweeping it away`() = runTest {
        val firstDecoded = CompletableDeferred<File>()
        val release = CompletableDeferred<Unit>()
        val first = async {
            SharedAudioScratch.withTemporaryWav(
                scratch,
                decode = { wav -> wav.writeBytes(ByteArray(100)) },
                use = { wav, _ -> firstDecoded.complete(wav); release.await(); wav.isFile },
            )
        }
        val firstWav = firstDecoded.await()
        val second = async {
            SharedAudioScratch.withTemporaryWav(scratch, decode = { it.writeBytes(ByteArray(1)) }, use = { _, _ -> "second" })
        }
        testScheduler.runCurrent()
        assertTrue(firstWav.isFile)
        release.complete(Unit)
        assertTrue("the first file was still there while it was used", first.await())
        assertEquals("second", second.await())
        assertEquals(emptyList<String>(), leftovers())
    }

    @Test
    fun `minutes are rounded up for the gateway limit message`() {
        assertEquals("1 minute", SharedAudioTranscriber.minutesLabel(30_000))
        assertEquals("2 minutes", SharedAudioTranscriber.minutesLabel(60_001))
        assertEquals("2 minutes", SharedAudioTranscriber.minutesLabel(120_000))
    }
}
