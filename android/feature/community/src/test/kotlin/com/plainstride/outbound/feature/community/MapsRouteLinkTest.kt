package com.plainstride.outbound.feature.community

import com.plainstride.outbound.feature.community.planning.PlannerCoordinate
import java.net.URI
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class MapsRouteLinkTest {
    @Test fun extractsGoogleDirectionsAndPreservesOrderedStopsIncludingLoopClosure() {
        val link = requireNotNull(MapsRouteLink.extract(
            """Saturday ride (https://www.google.com/maps/dir/?api=1&origin=47,-122&waypoints=47.1,-122|47.2,-122&destination=47,-122&travelmode=bicycling).""",
        ))
        val plan = link.parse()
        assertFalse(plan.needsStart)
        assertEquals(MapsTravelMode.CYCLING, plan.mode)
        assertEquals(listOf(47.0, 47.1, 47.2, 47.0), plan.stops.map { it.coordinate?.latitude })
    }

    @Test fun readsGoogleDirectionsModeFromRouteMessageInsteadOfNestedMetadata() {
        val plan = requireNotNull(MapsRouteLink.extract(
            "https://www.google.com/maps/dir/47,-122/48,-123/@45,-120,17z/data=!4m4!1m2!3e3!1d0!3e0",
        )).parse()
        assertEquals(MapsTravelMode.DRIVING, plan.mode)
        assertEquals("walking", plan.mode.wireName)
        assertEquals(PlannerCoordinate(47.0, -122.0), plan.stops.first().coordinate)
    }

    @Test fun readsGooglePlacePinAndIgnoresTheViewport() {
        val plan = requireNotNull(MapsRouteLink.extract(
            "https://www.google.com/maps/place/Fixture+Park/@45,-120,17z/data=!3d47.1!4d-122.2",
        )).parse()
        assertTrue(plan.needsStart)
        assertEquals("Fixture Park", plan.stops.single().name)
        assertEquals(PlannerCoordinate(47.1, -122.2), plan.stops.single().coordinate)
    }

    @Test fun readsFullAndNearbyPlusCodes() {
        val code = requireNotNull(MapsPlusCode.from("849VCWC8+R9"))
        val center = requireNotNull(code.coordinate())
        assertEquals(37.422, center.latitude, .001)
        assertEquals(-122.084, center.longitude, .001)
        val local = requireNotNull(MapsPlusCode.from("CWC8+R9, Mountain View"))
        assertEquals("Mountain View", local.locality)
        val recovered = requireNotNull(local.coordinate(PlannerCoordinate(37.40, -122.10)))
        assertEquals(center.latitude, recovered.latitude, 1e-9)
        assertEquals(center.longitude, recovered.longitude, 1e-9)
    }

    @Test fun appleDirectionsRetainRepeatedWaypointsAndLegacyPlaceNeedsAStart() {
        val directions = requireNotNull(MapsRouteLink.extract(
            "https://maps.apple.com/directions?mode=cycling&source=47,-122&waypoint=48,-122&waypoint=49,-122&destination=47,-122",
        )).parse()
        assertEquals(MapsTravelMode.CYCLING, directions.mode)
        assertEquals(listOf(47.0, 48.0, 49.0, 47.0), directions.stops.map { it.coordinate?.latitude })
        val place = requireNotNull(MapsRouteLink.extract(
            "https://maps.apple.com/?q=Fixture+Park&ll=47.2,-122.2",
        )).parse()
        assertTrue(place.needsStart)
        assertEquals(PlannerCoordinate(47.2, -122.2), place.stops.single().coordinate)
    }

    @Test fun providerCurrentLocationMarkersRequireAnExplicitStart() {
        val google = requireNotNull(MapsRouteLink.extract(
            "https://www.google.com/maps/dir/?api=1&origin=My+Location&destination=47,-122",
        )).parse()
        val apple = requireNotNull(MapsRouteLink.extract(
            "https://maps.apple.com/directions?source=Current%20Location&source-place-id=my-location&destination=47,-122",
        )).parse()
        assertTrue(google.needsStart)
        assertTrue(apple.needsStart)
        assertEquals(google.stops, apple.stops)
    }

    @Test fun rejectsUnsupportedModesTransitAndStopCounts() {
        val base = "https://maps.apple.com/directions?source=47,-122&destination=48,-122"
        fun problem(link: String) = assertThrows(MapsLinkException::class.java) {
            requireNotNull(MapsRouteLink.extract(link)).parse()
        }.problem
        assertEquals(MapsLinkProblem.TRANSIT, problem("$base&mode=transit"))
        assertEquals(MapsLinkProblem.MODE, problem("$base&mode=flying"))
        assertEquals(MapsLinkProblem.TOO_MANY_STOPS, problem(base + "&waypoint=47.5,-122".repeat(11)))
    }

    @Test fun allowsOnlyTheSupportedProviderHostsAndBoundedText() {
        listOf(
            "https://maps.apple.evil.example/r/fixture",
            "https://maps.apple@evil.example/r/fixture",
            "https://fixture@maps.apple/r/fixture",
            "https://maps.apple:8443/r/fixture",
            "http://maps.apple/r/fixture",
            "https://maps.app.goo.gl/../fixture",
            "https://www.google.com/url?continue=https://maps.apple/r/fixture",
            "https://www.google.com/maps/@47,-122,17z",
        ).forEach { assertNull(it, MapsRouteLink.extract(it)) }
        assertNull(MapsRouteLink.extract("x".repeat(32_769) + "https://maps.apple/r/fixture"))
        assertEquals(MapsLinkProvider.APPLE_MAPS, MapsRouteLink.extract(
            "https://maps.apple.com/ then https://maps.apple.com/place?coordinate=47,-122",
        )?.provider)
    }

    @Test fun expandsAppleWithGetAndDoesNotRequestAFullMapsUrl() = runBlocking {
        val initial = requireNotNull(MapsRouteLink.identify("https://maps.apple/r/one"))
        val requests = mutableListOf<Pair<URI, String>>()
        val resolver = MapsRouteRedirect { uri, method ->
            requests += uri to method
            when (uri.path) {
                "/r/one" -> MapsRedirectResponse(302, "/r/two")
                else -> MapsRedirectResponse(307, "https://maps.apple.com/place?coordinate=47,-122")
            }
        }
        assertEquals(listOf(PlannerCoordinate(47.0, -122.0)), resolver.expand(initial).parse().stops.map { it.coordinate })
        assertEquals(listOf("/r/one", "/r/two"), requests.map { it.first.path })
        assertTrue(requests.all { it.second == "GET" })
    }

    @Test fun googleFallsBackToGetAndRejectsCrossProviderOrLookalikeRedirects() = runBlocking {
        for (target in listOf("https://maps.apple/r/fixture", "https://maps.app.goo.gl.evil.example/fixture")) {
            val initial = requireNotNull(MapsRouteLink.identify("https://maps.app.goo.gl/one"))
            val methods = mutableListOf<String>()
            val resolver = MapsRouteRedirect { _, method ->
                methods += method
                if (method == "HEAD") MapsRedirectResponse(405, null) else MapsRedirectResponse(302, target)
            }
            val result = try {
                resolver.expand(initial)
                null
            } catch (error: MapsLinkException) { error.problem }
            assertEquals(MapsLinkProblem.REDIRECT, result)
            assertEquals(listOf("HEAD", "GET"), methods)
        }
    }

    @Test fun redirectCyclesDoNotRepeatRequests() = runBlocking {
        val initial = requireNotNull(MapsRouteLink.identify("https://maps.apple/r/fixture"))
        var requests = 0
        val resolver = MapsRouteRedirect { _, _ ->
            requests++
            MapsRedirectResponse(302, "/r/fixture")
        }
        val problem = try { resolver.expand(initial); null } catch (error: MapsLinkException) { error.problem }
        assertEquals(MapsLinkProblem.REDIRECT, problem)
        assertEquals(1, requests)
    }
}
