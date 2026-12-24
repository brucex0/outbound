package com.plainstride.outbound.feature.community

import com.plainstride.outbound.feature.community.planning.PlannerCoordinate
import com.plainstride.outbound.feature.community.planning.PlannerPlace
import com.plainstride.outbound.feature.community.planning.RoutePlaceAddress
import com.plainstride.outbound.feature.community.planning.RoutePlaceSearch
import com.plainstride.outbound.feature.community.planning.RoutePlaceSearchState
import com.plainstride.outbound.feature.community.planning.asPlace
import com.plainstride.outbound.feature.community.planning.routePlaceFromCoordinateQuery
import java.io.IOException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import kotlinx.coroutines.yield
import org.junit.Assert.*
import org.junit.Test

class RoutePlaceSearchTest {
    private val california = RoutePlaceAddress(
        PlannerCoordinate(33.7701, -118.1937), "Long Beach", null, null,
        "Long Beach", "California", "United States", "Long Beach, CA, USA",
    )
    private val washington = california.copy(
        coordinate = PlannerCoordinate(46.3523, -124.0549), region = "Washington", fullAddress = "Long Beach, WA, USA",
    )

    @Test fun namesakesKeepGeographicContextAndCoordinates() {
        val first = requireNotNull(california.asPlace())
        val second = requireNotNull(washington.asPlace())
        assertEquals(first.name, second.name)
        assertEquals("California, United States", first.geographicContext)
        assertEquals("Washington, United States", second.geographicContext)
        assertEquals(PlannerCoordinate(46.3523, -124.0549), second.coordinate)
        assertNotEquals(first.coordinate, second.coordinate)
    }

    @Test fun addressUsesStreetAndHandlesMissingOrRepeatedFields() {
        val street = california.copy(
            feature = "10201", number = "10201", street = "NE 4th St",
            locality = "Bellevue", region = "Washington", fullAddress = "10201 NE 4th St, Bellevue, WA",
        )
        assertEquals(PlannerPlace(street.coordinate, "10201 NE 4th St", "Bellevue, Washington, United States"), street.asPlace())
        assertEquals("10201 NE 4th St, Bellevue, Washington, United States",
            street.copy(feature = "City Hall").asPlace()?.geographicContext)
        assertEquals("California, United States", california.copy(locality = " long beach ").asPlace()?.geographicContext)
        assertNull(california.copy(coordinate = PlannerCoordinate(91.0, 0.0)).asPlace())
    }

    @Test fun coordinateQueryPreservesExactPointWithoutLookupOrImplicitSelection() {
        val expected = PlannerCoordinate(46.3523, -124.0549)
        assertEquals(expected, routePlaceFromCoordinateQuery("46.3523, -124.0549")?.coordinate)
        assertEquals(expected, routePlaceFromCoordinateQuery("46.3523 -124.0549")?.coordinate)
        assertNull(routePlaceFromCoordinateQuery("46.3523, -181"))
        assertNull(routePlaceFromCoordinateQuery("10201 NE 4th St"))
    }

    @Test fun cancelledLookupCannotReplaceRetryResultsOrPublishAfterClosing() = runBlocking {
        val started = CompletableDeferred<Unit>()
        val release = CompletableDeferred<List<PlannerPlace>>()
        val first = requireNotNull(california.asPlace())
        val second = requireNotNull(washington.asPlace())
        var fail = true
        val settled = mutableListOf<RoutePlaceSearchState>()
        val errors = mutableListOf<Exception>()
        val search = RoutePlaceSearch(this, lookup = { query ->
            if (query == "older") {
                started.complete(Unit)
                withContext(NonCancellable) { release.await() }
            } else {
                if (fail) throw IOException("fixture")
                listOf(first, second)
            }
        }, isCurrent = { true }, onSettled = { settled += it }, onFailure = { errors += it })
        withTimeout(5_000) {
            search.search("older")
            started.await()
            search.search("newer")
            search.state.first { it == RoutePlaceSearchState.Failed }
            assertFalse(search.isSelectable(first))
            assertEquals(1, errors.size)
            fail = false
            search.search("newer")
            assertEquals(RoutePlaceSearchState.Matches(listOf(first, second)),
                search.state.first { it is RoutePlaceSearchState.Matches })
            assertTrue(search.isSelectable(second))
            search.clear()
            release.complete(listOf(first))
        }
        yield()
        assertEquals(RoutePlaceSearchState.Idle, search.state.value)
        assertFalse(search.isSelectable(second))
        assertEquals(listOf(RoutePlaceSearchState.Failed, RoutePlaceSearchState.Matches(listOf(first, second))), settled)
    }
}
