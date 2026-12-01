package com.vocahq.vocaphone.ui

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The plan [HeaderAndFill]'s MeasurePolicy measures and places by. Pixel
 * figures are a 1080 x 2400 phone at 420 dpi (2.625 px per dp): a 12 dp gap
 * is 32 px and the 180 dp minimum pad is 473 px.
 */
class DictateLayoutTest {
    private val gap = 32
    private val minimum = 473

    @Test
    fun withRoomThePadEndsExactlyAtTheBottomOfTheViewport() {
        // The region under the app bar, less two rows of chips.
        val viewport = 1_500
        val plan = headerAndFillPlan(viewport = viewport, header = 300, spacing = gap, minimumFill = minimum)

        // The action row sits along the pad's bottom edge: on screen, not below it.
        assertEquals(viewport, plan.fillBottom)
        assertFalse(plan.scrolls(viewport))
        assertEquals(viewport, plan.totalHeight)
        assertEquals(1_500 - 300 - gap, plan.fillHeight)
    }

    @Test
    fun theGapSitsBetweenTheHeaderAndThePad() {
        val plan = headerAndFillPlan(viewport = 1_500, header = 300, spacing = gap, minimumFill = minimum)
        assertEquals(300 + gap, plan.fillTop)

        // No header, no gap: the pad starts at the top.
        val bare = headerAndFillPlan(viewport = 1_500, header = 0, spacing = gap, minimumFill = minimum)
        assertEquals(0, bare.fillTop)
        assertEquals(1_500, bare.fillBottom)
    }

    @Test
    fun aTallHeaderLeavesTheMinimumAndTheColumnScrolls() {
        // Font scale 1.5 in landscape: the header leaves less than 180 dp.
        val viewport = 700
        for (header in listOf(300, 600, 900)) {
            val plan = headerAndFillPlan(viewport = viewport, header = header, spacing = gap, minimumFill = minimum)
            assertEquals(header.toString(), minimum, plan.fillHeight)
            assertTrue(header.toString(), plan.scrolls(viewport))
            assertEquals(header + gap, plan.fillTop)
            // The whole pad, action row included, is inside the content the
            // column scrolls through.
            assertEquals(plan.totalHeight, plan.fillBottom)
        }
    }

    @Test
    fun exactlyTheMinimumLeftDoesNotScroll() {
        val viewport = 300 + gap + minimum
        val plan = headerAndFillPlan(viewport = viewport, header = 300, spacing = gap, minimumFill = minimum)
        assertEquals(minimum, plan.fillHeight)
        assertEquals(viewport, plan.fillBottom)
        assertFalse(plan.scrolls(viewport))
    }

    @Test
    fun aTabletGetsAllTheRoomItHas() {
        val plan = headerAndFillPlan(viewport = 3_400, header = 300, spacing = gap, minimumFill = minimum)
        assertEquals(3_400 - 300 - gap, plan.fillHeight)
        assertEquals(3_400, plan.fillBottom)
    }
}
