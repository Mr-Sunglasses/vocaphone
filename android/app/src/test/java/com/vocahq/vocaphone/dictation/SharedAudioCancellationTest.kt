package com.vocahq.vocaphone.dictation

import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.util.UUID
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.delay
import kotlinx.coroutines.job
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Every way a shared file's transcription can stop early: the screen closed,
 * another file shared while it ran, the gateway failing, the process killed.
 */
class SharedAudioCancellationTest {

    @Test
    fun aSecondShareStopsTheFirstAndSaysWhy() = runTest {
        val turns = SharedAudioTurns()
        var firstStop: CancellationException? = null
        val first = launch {
            turns.claim(coroutineContext.job)
            try {
                awaitCancellation()
            } catch (error: CancellationException) {
                firstStop = error
                throw error
            }
        }
        advanceUntilIdle()
        val second = launch { turns.claim(coroutineContext.job) }
        advanceUntilIdle()
        assertTrue(first.isCancelled)
        assertTrue(checkNotNull(firstStop).isSuperseded())
        assertFalse(second.isCancelled)
    }

    @Test
    fun aClosedScreenIsNotReportedAsSuperseded() = runTest {
        var stop: CancellationException? = null
        val job = launch {
            try {
                awaitCancellation()
            } catch (error: CancellationException) {
                stop = error
                throw error
            }
        }
        advanceUntilIdle()
        job.cancel()
        advanceUntilIdle()
        assertFalse(checkNotNull(stop).isSuperseded())
    }

    @Test
    fun aFinishedTurnDoesNotCancelTheNextOne() = runTest {
        val turns = SharedAudioTurns()
        val first = launch { turns.claim(coroutineContext.job) }
        advanceUntilIdle()
        turns.release(first)
        val second = launch {
            turns.claim(coroutineContext.job)
            delay(10)
        }
        advanceUntilIdle()
        assertFalse(second.isCancelled)
    }

    @Test
    fun aFailedGatewayTranscriptionDeletesItsSession() = runTest {
        val id = UUID.randomUUID()
        val deleted = mutableListOf<UUID>()
        val thrown = runCatching {
            withGatewaySession(id, { deleted += it }) { throw IOException("gateway went away") }
        }.exceptionOrNull()
        assertTrue(thrown is IOException)
        assertEquals(listOf(id), deleted)
    }

    @Test
    fun aCancelledGatewayTranscriptionDeletesItsSession() = runTest {
        val id = UUID.randomUUID()
        val deleted = CompletableDeferred<UUID>()
        val job = launch {
            withGatewaySession(id, { deleted.complete(it) }) { awaitCancellation() }
        }
        advanceUntilIdle()
        job.cancel()
        advanceUntilIdle()
        assertEquals(id, deleted.await())
    }

    @Test
    fun aSuccessfulGatewayTranscriptionKeepsItsSession() = runTest {
        var deletes = 0
        val result = withGatewaySession(UUID.randomUUID(), { deletes++ }) { "hello" }
        assertEquals("hello", result)
        assertEquals(0, deletes)
    }

    @Test
    fun anUnreachableGatewayCannotHoldTheNextFile() = runTest {
        // The delete gets a bounded window; the error still surfaces after it.
        val thrown = runCatching {
            withGatewaySession(UUID.randomUUID(), { delay(60_000) }) { throw IOException("down") }
        }.exceptionOrNull()
        assertTrue(thrown is IOException)
        assertTrue(testScheduler.currentTime <= GATEWAY_CLEANUP_MILLIS)
    }

    @Test
    fun aKilledProcessLeavesNoDecodedCopy() = runTest {
        val directory: File = Files.createTempDirectory("shared-audio").toFile()
        try {
            File(directory, "orphan.wav").writeBytes(ByteArray(16))
            SharedAudioScratch.sweepLeftovers(directory)
            assertEquals(0, directory.listFiles()?.size)
        } finally {
            directory.deleteRecursively()
        }
    }
}
