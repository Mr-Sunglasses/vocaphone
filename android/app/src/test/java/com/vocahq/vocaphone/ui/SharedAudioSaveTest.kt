package com.vocahq.vocaphone.ui

import com.vocahq.vocaphone.dictation.SharedAudioTranscript
import java.io.IOException
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Test

/** "Saved to History" is shown only for a transcript that History actually took. */
class SharedAudioSaveTest {
    private val transcript = SharedAudioTranscript("Hello there.", "en", "casual", onGateway = false)

    private fun done() = MutableStateFlow<SharedAudioState>(SharedAudioState.Done(transcript))

    private fun MutableStateFlow<SharedAudioState>.save() = (value as SharedAudioState.Done).save

    @Test
    fun aWriteThatSucceedsIsSaved() = runTest {
        val state = done()
        val written = mutableListOf<String>()
        saveSharedTranscript(state) { written += it.text }
        assertEquals(SharedAudioSave.Saved, state.save())
        assertEquals(listOf("Hello there."), written)
    }

    @Test
    fun aWriteThatFailsCanBeTriedAgain() = runTest {
        val state = done()
        saveSharedTranscript(state) { throw IOException("disk full") }
        assertEquals(SharedAudioSave.Failed, state.save())

        val written = mutableListOf<String>()
        saveSharedTranscript(state) { written += it.text }
        assertEquals(SharedAudioSave.Saved, state.save())
        assertEquals(1, written.size)
    }

    @Test
    fun aSavedTranscriptIsNotWrittenTwice() = runTest {
        val state = done()
        var writes = 0
        saveSharedTranscript(state) { writes++ }
        saveSharedTranscript(state) { writes++ }
        assertEquals(1, writes)
    }

    @Test
    fun nothingIsWrittenWithoutATranscript() = runTest {
        val state = MutableStateFlow<SharedAudioState>(SharedAudioState.Failed("No audio."))
        var writes = 0
        saveSharedTranscript(state) { writes++ }
        assertEquals(0, writes)
    }
}
