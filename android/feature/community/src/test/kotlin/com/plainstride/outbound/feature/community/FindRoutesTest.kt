package com.plainstride.outbound.feature.community

import com.plainstride.outbound.core.network.PlainstrideJson
import com.plainstride.outbound.feature.community.planning.*
import kotlinx.coroutines.*
import org.junit.Assert.*
import org.junit.Test

class FindRoutesTest {
    private fun race(access: String = "verified_public", geometry: Boolean = true) = FindRouteSummary("seattle-half", "race_course", "Seattle Half Marathon", "running", 21097.5,
        race=RaceCourseMetadata(2025,"half_marathon","Seattle","revision-2025","https://example.org/course","Organizer",access,geometry),
        points=listOf(GeneratedRouteCoordinate(47.6,-122.3),GeneratedRouteCoordinate(47.7,-122.2)))
    @Test fun allIncludesPrivateSavedAndRaceWithoutProximity() {
        val race = race()
        val saved = FindRouteSummary("saved", "community", "Saved path", "running", 5000.0, isSaved = true)
        val imported = FindRouteSummary("import:fixture", "imported", "River GPX", "running", 5000.0, isSaved = true)
        val state = FindRoutesState(routes = listOf(race, saved), privateRoutes = listOf(imported))
        assertEquals(listOf(race, saved, imported), state.visibleRoutes)
        assertEquals(listOf(imported, saved), state.copy(saved = true).visibleRoutes)
        assertEquals(listOf(race), state.copy(races = true).visibleRoutes)
        assertEquals(listOf(imported), state.copy(routes = emptyList(), query = "gpx").visibleRoutes)
    }

    @Test fun nearRanksOnlyMatchingLocalStartsAndKeepsAuthoritativeServerMatches() {
        val destination = FindRouteDestination(PlannerPlace(PlannerCoordinate(47.6, -122.3), "Fixture"), 10.0)
        val remote = race().copy(id = "alias", distanceFromSearchM = 450.0)
        val unknownServer = race().copy(id = "server", points = null)
        val local = FindRouteSummary("import:close", "imported", "River path", "walking", isSaved = true,
            start = RoutePlanningRequestCoordinate(47.6002, -122.3))
        val far = local.copy(id = "import:far", start = RoutePlanningRequestCoordinate(47.8, -122.3),
            points = listOf(GeneratedRouteCoordinate(47.8, -122.3), GeneratedRouteCoordinate(47.6, -122.3)))
        val wrongName = local.copy(id = "import:other", name = "Different path")
        val noStart = local.copy(id = "import:unknown", start = null, distanceFromSearchM = 3.0)
        val state = FindRoutesState(query = "river alias", destination = destination, routes = listOf(remote, unknownServer),
            privateRoutes = listOf(local.copy(name = "River alias path"), far.copy(name = "River alias far"), wrongName, noStart.copy(name = "River alias unknown")))
        assertEquals(listOf(local.id, remote.id, unknownServer.id), state.visibleRoutes.map { it.id })
        assertEquals(listOf(remote.id, unknownServer.id), state.copy(races = true).visibleRoutes.map { it.id })
        assertEquals(listOf(local.id), state.copy(saved = true).visibleRoutes.map { it.id })
        assertEquals(listOf(remote.id, unknownServer.id, local.id, far.id, noStart.id),
            state.copy(destination = null).visibleRoutes.map { it.id })
    }

    @Test fun exactNearFallbackUsesStartsAndOnlyTrustsDistanceFromScopedProvider() {
        val near = FindRoutesNear(47.6, -122.3, 10.0)
        val summary = race().copy(points = null, distanceFromSearchM = 9_999.5)
        assertNull(summary.withinNear(near))
        assertNotNull(summary.withinNear(near, providerScoped = true))
        assertNull(summary.copy(distanceFromSearchM = 10_000.5).withinNear(near, providerScoped = true))
        assertNull(summary.copy(start = RoutePlanningRequestCoordinate(47.8, -122.3)).withinNear(near, providerScoped = true))
        assertEquals(9_999.5, summary.withNearRank(near).distanceFromSearchM!!, .0001)
        val nearDateLine = FindRoutesNear(0.0, 179.99, 10.0)
        assertNotNull(summary.copy(start = RoutePlanningRequestCoordinate(0.0, -179.99)).withinNear(nearDateLine))
    }

    @Test fun geoJsonImportRetainsAltitudeAndRejectsInvalidTrack() {
        assertEquals(
            listOf(PlannerCoordinate(47.6, -122.3, 17.0), PlannerCoordinate(47.61, -122.32, 23.0)),
            geoJsonRoutePoints("""{"type":"Feature","geometry":{"type":"LineString","coordinates":[[-122.3,47.6,17],[-122.32,47.61,23]]}}"""),
        )
        assertTrue(runCatching {
            geoJsonRoutePoints("""{"type":"LineString","coordinates":[[-122.3,47.6],[-122.32,94]]}""")
        }.isFailure)
    }

    @Test fun serverAliasYearMatchSurvivesAndLocalResultsDoNotOverrideAuthoritativeSavedState() {
        val server=race().copy(isSaved=false)
        val rows=mergeFindRoutes(listOf(server),listOf(server.copy(isSaved=true),server.copy(id="unrelated",name="Local route")),"Seattle half 2025",false,false)
        assertEquals(listOf(server),rows)
        assertFalse(rows.single().isSaved)
    }
    @Test fun typedIdentityKeepsDistinctSourcesAndDeduplicatesSharedIdentity() {
        val community=FindRouteSummary("same","community","Shared path","running",5000.0,isSaved=true)
        val local=community.copy(source="imported")
        assertEquals(listOf(community,local),mergeFindRoutes(listOf(community,community),listOf(local,community),"",false,false))
        assertEquals(listOf(race()),mergeFindRoutes(listOf(community,race()),listOf(local),"",false,true))
        assertEquals(listOf(community,local),mergeFindRoutes(listOf(community,race()),listOf(local),"",true,false))
    }
    @Test fun bookmarkCompletionAfterBackOnlyUpdatesRowsAndRespectsSavedFilter() {
        val selected=race()
        val saved=selected.copy(isSaved=true)
        val departed=FindRoutesState(routes=listOf(selected),selected=null,preview=null,changing=true)
        val completed=departed.bookmarkCompleted(saved,updateSelected=false)
        assertNull(completed.selected);assertNull(completed.preview);assertFalse(completed.changing)
        assertTrue(completed.routes.single().isSaved)
        val unsaved=FindRoutesState(saved=true,routes=listOf(saved),selected=null).bookmarkCompleted(selected,updateSelected=false)
        assertTrue(unsaved.routes.isEmpty());assertNull(unsaved.selected)
        val other=selected.copy(id="other")
        val replaced=departed.copy(selected=other,preview=other.raceCandidate()).bookmarkCompleted(saved,updateSelected=false)
        assertEquals(other,replaced.selected);assertFalse(replaced.preview!!.isSaved)
        val current=departed.copy(selected=selected,preview=selected.raceCandidate()).bookmarkCompleted(saved,updateSelected=true)
        assertEquals(saved,current.selected);assertTrue(current.preview!!.isSaved)
    }
    @Test fun raceGuidanceRequiresVerifiedPublicOrderedValidGeometryButScoutingDoesNot() {
        val candidate=race().raceCandidate()!!
        assertEquals(PlannerSource.RACE_COURSE,candidate.source)
        assertEquals(47.6,candidate.points.first().latitude,.0001)
        assertEquals("revision-2025",candidate.race!!.revisionId)
        assertNull(race("race_day_only").raceCandidate())
        assertNull(race("unknown").raceCandidate())
        assertEquals(2,race("race_day_only").previewCoordinates().size)
        assertNull(race(geometry=false).raceCandidate())
        assertNull(race().copy(points=emptyList()).raceCandidate())
        assertNull(race().copy(points=listOf(GeneratedRouteCoordinate(Double.NaN,0.0),GeneratedRouteCoordinate(47.7,-122.2))).raceCandidate())
        assertNull(race().copy(points=listOf(GeneratedRouteCoordinate(47.6,-122.3),GeneratedRouteCoordinate(47.6,-122.3))).raceCandidate())
    }
    @Test fun raceRecordingKeepsSourceAndOrderedCanonicalGeometry() {
        val candidate=race().raceCandidate()!!
        val configuration=CommunityRecordingCoordinator.launch(candidate.asCommunityRoute(),false)
        assertEquals(com.plainstride.outbound.feature.recording.FollowedRouteSource.RACE_COURSE,configuration.followedRoute!!.source)
        assertEquals(candidate.points.first().latitude,configuration.followedRoute!!.points.first().latitude,.0001)
    }
    @Test fun namedRequestHasNoImplicitLocationOrWorkoutDistanceAndWireKeepsRevision() {
        val request=PlainstrideJson.encodeToString(FindRoutesRequest.serializer(),FindRoutesRequest(q="Seattle half 2025",activityType="running"))
        assertFalse(request.contains("near"));assertFalse(request.contains("targetDistance"));assertFalse(request.contains("cursor"))
        val empty=PlainstrideJson.encodeToString(FindRoutesRequest.serializer(),FindRoutesRequest())
        assertFalse(empty.contains("q"));assertFalse(empty.contains("activityType"));assertFalse(empty.contains("near"));assertFalse(empty.contains("cursor"))
        val parsed=PlainstrideJson.decodeFromString<FindRoutesResponse>("""{"routes":[{"id":"r","source":"race_course","name":"Half","activityType":"running","distanceM":null,"isSaved":false,"race":{"year":2025,"distanceCategory":"half_marathon","city":"Seattle","revisionId":"r1","sourceUrl":"https://example.org","access":"unknown","hasGeometry":false}}],"nextCursor":"page2"}""")
        assertNull(parsed.routes.single().distanceM);assertEquals("r1",parsed.routes.single().race!!.revisionId);assertEquals("page2",parsed.nextCursor)
    }
    @Test fun namedRacePreviewKeepsWorkoutTargetAndDoesNotGenerateOrSave() = runBlocking {
        var generations=0;var saves=0;var uses=0
        val services=object:PlannerServices {
            override fun accountGuard(accountId:String)={true}
            override suspend fun search(query:String)=emptyList<PlannerPlace>()
            override suspend fun currentLocation():PlannerPlace?=null
            override suspend fun candidates(accountId:String,request:PlannerRequest,onExisting:(List<PlannerCandidate>)->Unit):PlannerResults{generations++;return PlannerResults(emptyList())}
            override suspend fun saveRoute(accountId:String,candidate:PlannerCandidate):AcceptedPlannerRoute{saves++;return AcceptedPlannerRoute(accountId,candidate)}
            override suspend fun accept(accountId:String,candidate:PlannerCandidate):AcceptedPlannerRoute{uses++;return AcceptedPlannerRoute(accountId,candidate)}
            override fun event(result:String,activity:PlannerActivity,source:PlannerSource?){}
        }
        val scope=CoroutineScope(SupervisorJob()+Dispatchers.Unconfined)
        val session=RoutePlannerSession("fixture",PlannerActivity.RUNNING,5000.0,services,scope,mapFirst=true)
        session.previewFound(race().raceCandidate()!!)
        session.generateAutomatically()
        assertEquals(5000.0,session.state.value.targetDistanceM!!,.01)
        assertTrue(session.canUse(session.state.value.selected!!))
        var result:AcceptedPlannerRoute?=null
        session.accept({result=it})
        assertEquals(PlannerSource.RACE_COURSE,result!!.candidate.source)
        assertEquals(5000.0,result!!.plannerTargetDistanceM!!,.01)
        assertEquals(0,generations);assertEquals(0,saves);assertEquals(1,uses)
        session.close();scope.cancel()
    }
}
