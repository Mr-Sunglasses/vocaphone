package com.vocahq.vocaphone.ime

import android.media.AudioManager
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class KeyboardTouchTest {
    private val topRow = "qwertyuiop".mapIndexed { index, letter ->
        StripDeadZone.KeySpan(letter, left = index * 40f, right = index * 40f + 36f, top = 200f)
    }
    private val homeRow = "asdfghjkl".mapIndexed { index, letter ->
        StripDeadZone.KeySpan(letter, left = 20f + index * 40f, right = 56f + index * 40f, top = 250f)
    }

    @Test
    fun `a low tap just after a key types a key`() {
        assertTrue(StripDeadZone.typesKey(nowMs = 1_100, lastKeyDownMs = 1_000, keysDown = 0, yFraction = 0.7f))
        assertTrue(StripDeadZone.typesKey(nowMs = 1_250, lastKeyDownMs = 1_000, keysDown = 0, yFraction = 0.5f))
    }

    @Test
    fun `a tap high on the strip, or a moment later, picks the suggestion`() {
        assertFalse(StripDeadZone.typesKey(nowMs = 1_100, lastKeyDownMs = 1_000, keysDown = 0, yFraction = 0.4f))
        assertFalse(StripDeadZone.typesKey(nowMs = 1_251, lastKeyDownMs = 1_000, keysDown = 0, yFraction = 0.9f))
    }

    @Test
    fun `a key still held makes the lower half a key whenever`() {
        assertTrue(StripDeadZone.typesKey(nowMs = 9_000, lastKeyDownMs = 1_000, keysDown = 1, yFraction = 0.6f))
    }

    @Test
    fun `the key is the top-row letter under the finger, or the nearest`() {
        val keys = homeRow + topRow
        assertEquals('e', StripDeadZone.topRowKey(85f, keys))
        // In the gap between w and e: nearest centre.
        assertEquals('w', StripDeadZone.topRowKey(77f, keys))
        assertEquals('p', StripDeadZone.topRowKey(900f, keys))
        assertNull(StripDeadZone.topRowKey(10f, emptyList<StripDeadZone.KeySpan<Char>>()))
    }

    @Test
    fun `the clock remembers the last touch and how many fingers are down`() {
        val clock = KeyTouchClock()
        clock.observe(newDown = true, pressed = 1, nowMs = 500)
        assertEquals(500L, clock.lastDownMs)
        assertEquals(1, clock.pointersDown)
        clock.observe(newDown = false, pressed = 0, nowMs = 600)
        assertEquals(500L, clock.lastDownMs)
        assertEquals(0, clock.pointersDown)
    }

    @Test
    fun `each key gets its own click`() {
        assertEquals(AudioManager.FX_KEYPRESS_STANDARD, KeyClick.effectFor(KeyboardKeyType.CHARACTER))
        assertEquals(AudioManager.FX_KEYPRESS_DELETE, KeyClick.effectFor(KeyboardKeyType.DELETE))
        assertEquals(AudioManager.FX_KEYPRESS_SPACEBAR, KeyClick.effectFor(KeyboardKeyType.SPACE))
        assertEquals(AudioManager.FX_KEYPRESS_RETURN, KeyClick.effectFor(KeyboardKeyType.RETURN))
        assertEquals(AudioManager.FX_KEYPRESS_STANDARD, KeyClick.effectFor(KeyboardKeyType.SHIFT))
    }

    @Test
    fun `sound off plays nothing and never touches the audio service`() {
        val feedback = KeyFeedback(audio = null)
        feedback.play(KeyboardKeyType.CHARACTER)
        feedback.soundOn = true
        feedback.play(KeyboardKeyType.CHARACTER)
    }

    /** The widths a row of cells gets, as Compose's weights hand them out. */
    private fun cellsOf(weights: List<Float>, leading: Float, trailing: Float): List<Pair<KeyCell, Float>> {
        val total = weights.sum() + leading + trailing
        return weights.mapIndexed { index, weight ->
            val first = index == 0
            val last = index == weights.lastIndex
            val cell = KeyCell.of(
                firstRow = false,
                lastRow = false,
                firstKey = first,
                lastKey = last,
                weight = weight,
                leadingSpace = leading,
                trailingSpace = trailing,
            )
            cell to ROW_PX * KeyCell.weight(first, last, weight, leading, trailing) / total
        }
    }

    /** Left and right edge of each drawn key in a row, in pixels from the row's start. */
    private fun drawn(weights: List<Float>, leading: Float = 0f, trailing: Float = 0f): List<Pair<Float, Float>> {
        var x = 0f
        val inset = IntArray(4)
        return cellsOf(weights, leading, trailing).map { (cell, width) ->
            cell.insets(width.toInt(), density = 1f, out = inset)
            val edges = (x + inset[0]) to (x + width - inset[2])
            x += width
            edges
        }
    }

    @Test
    fun `the cells of a row leave no gap a touch could fall into`() {
        for ((weights, leading, trailing) in listOf(
            Triple(List(10) { 1f }, 0f, 0f),
            Triple(List(9) { 1f }, 0.5f, 0.5f),
            Triple(listOf(1.5f) + List(7) { 1f } + listOf(1.5f), 0f, 0f),
        )) {
            val widths = cellsOf(weights, leading, trailing).map { it.second }
            assertEquals(ROW_PX, widths.sum(), 0.01f)
        }
    }

    @Test
    fun `letters share one column grid whatever else is in their row`() {
        val top = drawn(List(10) { 1f })
        val home = drawn(List(9) { 1f }, leading = 0.5f, trailing = 0.5f)
        val bottom = drawn(listOf(1.5f) + List(7) { 1f } + listOf(1.5f))
        val width = top[0].second - top[0].first
        // Every letter is as wide as q, and the home row sits half a key in.
        for (key in home + bottom.subList(1, 8)) {
            assertEquals(width, key.second - key.first, 1f)
        }
        val pitch = ROW_PX / 10f
        assertEquals(top[0].first + pitch / 2, home[0].first, 1f)
        // z is under s, as on Gboard: both a key and a half in.
        assertEquals(home[1].first, bottom[1].first, 1f)
    }

    @Test
    fun `the space beside the home row belongs to a and l`() {
        val cells = cellsOf(List(9) { 1f }, leading = 0.5f, trailing = 0.5f)
        val (a, aWidth) = cells.first()
        val (l, lWidth) = cells.last()
        // A key and a half wide, the key drawn in the inner two thirds.
        assertEquals(ROW_PX * 1.5f / 10f, aWidth, 0.01f)
        assertEquals(1f / 3f, a.leadShare, 0.001f)
        assertEquals(0f, a.trailShare, 0.001f)
        assertEquals(ROW_PX * 1.5f / 10f, lWidth, 0.01f)
        assertEquals(1f / 3f, l.trailShare, 0.001f)
        assertEquals(0f, cells[4].first.leadShare, 0.001f)
    }

    @Test
    fun `rows of cells are as tall together as the keys and gaps were`() {
        val keyHeight = 48f
        val rows = 4
        val heights = (0 until rows).map { row ->
            KeyCell.rowHeightDp(keyHeight, firstRow = row == 0, lastRow = row == rows - 1)
        }
        assertEquals(keyHeight * rows + KeyCell.ROW_GAP_DP * (rows - 1), heights.sum(), 0.001f)
        // A lone row (the emoji panel's) is exactly its key.
        assertEquals(keyHeight, KeyCell.rowHeightDp(keyHeight, firstRow = true, lastRow = true), 0.001f)
    }

    @Test
    fun `the first and last row take the space outside the key area`() {
        val top = KeyCell.of(firstRow = true, lastRow = false, firstKey = true, lastKey = false, weight = 1f, aboveDp = 4f, belowDp = 6f)
        val bottom = KeyCell.of(firstRow = false, lastRow = true, firstKey = false, lastKey = true, weight = 1f, aboveDp = 4f, belowDp = 6f)
        assertEquals(4f, top.topDp, 0f)
        assertEquals(KeyCell.ROW_GAP_DP / 2, top.bottomDp, 0f)
        assertEquals(KeyCell.ROW_GAP_DP / 2, bottom.topDp, 0f)
        assertEquals(6f, bottom.bottomDp, 0f)
        assertEquals(48f + KeyCell.ROW_GAP_DP / 2 + 6f, KeyCell.rowHeightDp(48f, firstRow = false, lastRow = true, aboveDp = 4f, belowDp = 6f), 0.001f)
    }

    @Test
    fun `insets are in whole pixels at the screen's density`() {
        val inset = IntArray(4)
        KeyCell(leftDp = 2f, topDp = 2.5f, rightDp = 2f, bottomDp = 6f, leadShare = 1f / 3f).insets(150, 2.625f, inset)
        assertEquals(50 + 5, inset[0])
        assertEquals(7, inset[1])
        assertEquals(5, inset[2])
        assertEquals(16, inset[3])
    }

    private companion object {
        const val ROW_PX = 1000f
    }
}
