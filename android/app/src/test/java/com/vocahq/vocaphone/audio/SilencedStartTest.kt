package com.vocahq.vocaphone.audio

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class SilencedStartTest {
    private var clock = 0L

    /** [answer] is what Android says at a given moment; asking it takes [asking]. */
    private fun heard(asking: Long = 0, answer: (Long) -> Boolean?): Boolean = heardWithin(
        limitMillis = 400,
        now = { clock },
        silenced = { answer(clock).also { clock += asking } },
        pause = { clock += 20 },
    )

    @Test
    fun `a microphone that is heard at once costs no wait`() {
        assertTrue(heard { false })
        assertEquals(0, clock)
    }

    @Test
    fun `a route change that silences for a moment is waited out`() {
        assertTrue(heard { it < 300 })
        assertEquals(300, clock)
    }

    @Test
    fun `a microphone another app holds is not heard`() {
        assertFalse(heard { true })
        assertEquals(400, clock)
    }

    @Test
    fun `an answer that is not in yet is waited for`() {
        // What a muted microphone looked like on a device: unknown, then silenced.
        assertFalse(heard { if (it < 100) null else true })
        clock = 0
        assertTrue(heard { if (it < 100) null else false })
        assertEquals(100, clock)
    }

    @Test
    fun `a device that never answers can still dictate`() {
        assertTrue(heard { null })
        assertEquals(400, clock)
    }

    @Test
    fun `slow answers do not stretch the wait`() {
        assertFalse(heard(asking = 50) { true })
        assertTrue(clock <= 400 + 50 + 20)
    }

    @Test
    fun `only a recording that hears our input explains the silence`() {
        assertTrue(holdsOurInput(silenced = false, device = 7, ours = 7))
        assertTrue(holdsOurInput(silenced = false, device = null, ours = 7))
        assertTrue(holdsOurInput(silenced = false, device = 7, ours = null))
        // Another microphone, or silenced too, as all are when access is off.
        assertFalse(holdsOurInput(silenced = false, device = 3, ours = 7))
        assertFalse(holdsOurInput(silenced = true, device = 7, ours = 7))
    }

    @Test
    fun `a microphone that did not open blames another app only when there is one`() {
        val held = microphoneNotOpened(inCall = false, anotherApp = true)
        assertEquals(MicrophoneInterruption.SILENCED, (held as MicrophoneInterruptedException).interruption)
        assertEquals(IN_USE_MESSAGE, held.message)
        val call = microphoneNotOpened(inCall = true, anotherApp = true)
        assertEquals(MicrophoneInterruption.SILENCED, (call as MicrophoneInterruptedException).interruption)
        assertTrue(call.message!!.contains("call"))
        val broken = microphoneNotOpened(inCall = false, anotherApp = false)
        assertFalse(broken is MicrophoneInterruptedException)
        assertFalse(broken.message!!.contains("app"))
    }

    @Test
    fun `only zeros are looked into once a second`() {
        val start = SilentStart(everySamples = 1_000)
        val zeros = ShortArray(100)
        val looked = (1..25).filter { start.observe(zeros, zeros.size) }
        assertEquals(listOf(10, 20), looked)
    }

    @Test
    fun `a capture that has heard anything is never looked into`() {
        val start = SilentStart(everySamples = 1_000)
        val zeros = ShortArray(100)
        // A quiet room, far below speech, is still a working microphone.
        assertFalse(start.observe(ShortArray(100) { if (it == 50) 4 else 0 }, 100))
        assertTrue((1..50).none { start.observe(zeros, zeros.size) })
    }
}
