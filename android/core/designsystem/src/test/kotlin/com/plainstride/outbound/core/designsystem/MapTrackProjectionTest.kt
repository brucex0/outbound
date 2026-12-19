package com.plainstride.outbound.core.designsystem

import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Test

class MapTrackProjectionTest {
    @Test
    fun appendingProjectsOnlyNewPointsAndKeepsPublishedSegmentsFixed() {
        var conversions = 0
        val projection = MapTrackProjection<Int> { point ->
            conversions++
            MapCoordinate(point.toDouble(), 0.0)
        }
        val initial = listOf(1, 2, 3)
        val original = projection.update(initial)
        val segment = original.subList(1, 3)

        assertSame(original, projection.update(initial))
        assertSame(original, projection.update(initial.toMutableList()))
        val extended = projection.update(initial + listOf(4, 5))

        assertEquals(5, conversions)
        assertSame(original[2], extended[2])
        assertEquals(listOf(1.0, 2.0, 3.0), original.map { it.latitude })
        assertEquals(listOf(2.0, 3.0), segment.map { it.latitude })
        assertEquals(segment, extended.subList(1, 3))
        assertEquals(listOf(4.0, 5.0), extended.subList(3, 5).map { it.latitude })
    }

    @Test
    fun replacementAndTruncationLeavePreviousProjectionIntact() {
        val projection = MapTrackProjection<Int> { MapCoordinate(it.toDouble(), 0.0) }
        val beforeRecovery = projection.update(listOf(1, 2, 3))
        val replaced = projection.update(listOf(1, 9, 3, 4))
        val truncated = projection.update(listOf(1, 9))

        assertEquals(listOf(1.0, 2.0, 3.0), beforeRecovery.map { it.latitude })
        assertEquals(listOf(1.0, 9.0, 3.0, 4.0), replaced.map { it.latitude })
        assertEquals(listOf(1.0, 9.0), truncated.map { it.latitude })
    }
}
