package com.plainstride.outbound.feature.community

import com.plainstride.outbound.core.network.PlainstrideJson
import com.plainstride.outbound.feature.community.planning.*
import kotlinx.coroutines.*
import org.junit.Assert.*
import org.junit.Test

class MapFirstRouteFinderTest {
    private val start = PlannerCoordinate(47.67, -122.10)
    private fun route(id: String, meters: Double = 5000.0, offset: Double = .002) = PlannerCandidate(id,PlannerSource.COMMUNITY,id,PlannerActivity.RUNNING,
        listOf(start.copy(latitude=start.latitude+offset),start.copy(latitude=start.latitude+.02)),meters,null,"Fixture source",start,shape="point_to_point")
    @Test fun cardUseRequiresNativeIdleAndUnchangedSettledSelection() {
        val first = route("first"); val second = route("second"); val deck = listOf(first, second)
        assertTrue(settledPlannerCard(0, 0, false, first, deck, deck, first.id))
        assertFalse(settledPlannerCard(0, 0, true, first, deck, deck, first.id))
        assertFalse(settledPlannerCard(1, 0, false, second, deck, deck, first.id))
        assertFalse(settledPlannerCard(1, 1, false, second, deck, deck, first.id))
        assertFalse(settledPlannerCard(0, 0, false, first, deck, deck.reversed(), first.id))
        assertFalse(settledPlannerCard(0, 0, false, first, deck, listOf(first.copy(distanceM = 6000.0), second), first.id))
        assertTrue(settledPlannerCard(1, 1, false, second, deck, deck, second.id))
        assertTrue(settledPlannerCard(0, 0, false, first, deck, deck, first.id)) // cancelled swipe returns to its origin
    }
    @Test fun eventMeetupSeedsPlanningWithoutChangingCanonicalAttachedRoute() = runBlocking {
        val services = Services(emptyList())
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Unconfined)
        val attached = route("attached")
        val meetup = PlannerPlace(PlannerCoordinate(47.7, -122.2), "Meetup")
        val session = RoutePlannerSession("fixture", PlannerActivity.RUNNING, 5000.0, services, scope,
            AcceptedPlannerRoute("fixture", attached, reverse = true), initialStart = meetup)
        assertEquals(meetup, session.state.value.start)
        assertFalse(session.resumeRequests()) // An explicit meetup does not request GPS.
        assertEquals(attached.points.reversed(), session.state.value.selected!!.points)
        var result: AcceptedPlannerRoute? = null
        session.accept({ result = it })
        assertEquals(attached.points, result!!.candidate.points)
        assertTrue(result!!.reverse)
        session.close(); scope.cancel()
    }
    @Test fun rolloutAbsentAndFalseStayOff() {
        assertFalse(PlainstrideJson.decodeFromString<RoutePlanningCapabilities>("{}").mapFirstRouteFinderEnabled)
        assertFalse(PlainstrideJson.decodeFromString<RoutePlanningCapabilities>("""{"mapFirstRouteFinderEnabled":false}""").mapFirstRouteFinderEnabled)
        assertTrue(PlainstrideJson.decodeFromString<RoutePlanningCapabilities>("""{"mapFirstRouteFinderEnabled":true}""").mapFirstRouteFinderEnabled)
    }
    @Test fun nearbyRanksWholeRoutesWithinRadiusAndDistanceWithoutGeneratedClosureGate() {
        val ranked=rankNearbyPlannerRoutes(listOf(route("long",8000.0),route("b"),route("a"),route("far",5000.0,1.0)),start,PlannerActivity.RUNNING,5000.0)
        assertEquals(listOf("a","b"),ranked.map { it.id })
        assertEquals("point_to_point",ranked.first().shape)
    }
    private class Services(val nearby: List<PlannerCandidate>) : PlannerServices {
        var gate: CompletableDeferred<Unit>? = null; var radius: Double? = null
        var locationGate: CompletableDeferred<PlannerPlace?>? = null; var nearbyGate: CompletableDeferred<Unit>? = null
        var privateSaves=0; var uses=0; var savedGate: CompletableDeferred<List<PlannerCandidate>>? = null
        override suspend fun savedRoutes(accountId:String,activity:PlannerActivity):List<PlannerCandidate> = savedGate?.await() ?: nearby
        override suspend fun saveRoute(accountId:String,candidate:PlannerCandidate):AcceptedPlannerRoute { privateSaves++; return AcceptedPlannerRoute(accountId,candidate) }
        var generations=0; var nearbyReads=0; var request:PlannerRequest?=null
        override fun accountGuard(accountId:String) = {true}
        override suspend fun search(query:String)=emptyList<PlannerPlace>()
        override suspend fun currentLocation():PlannerPlace?=locationGate?.await()
        override suspend fun nearbyRoutes(accountId:String,start:PlannerCoordinate,activity:PlannerActivity,distanceM:Double,radiusM:Double):List<PlannerCandidate> { nearbyReads++;radius=radiusM;nearbyGate?.await();return nearby }
        override suspend fun candidates(accountId:String,request:PlannerRequest,onExisting:(List<PlannerCandidate>)->Unit):PlannerResults {generations++;this.request=request;gate?.await();return PlannerResults(emptyList())}
        override suspend fun accept(accountId:String,candidate:PlannerCandidate):AcceptedPlannerRoute { uses++; return AcceptedPlannerRoute(accountId,candidate) }
        override fun event(result:String,activity:PlannerActivity,source:PlannerSource?) {}
    }
    @Test fun createDraftRestoresNearbyAndCustomizesWithoutPersistingOrGenerating() = runBlocking {
        val original = route("original", 750.0)
        val services = Services(listOf(original)); val scope = CoroutineScope(SupervisorJob()+Dispatchers.Unconfined)
        val session = RoutePlannerSession("fixture",PlannerActivity.RUNNING,5000.0,services,scope,mapFirst=true)
        session.edit(start=PlannerPlace(start));session.generateAutomatically()
        session.customize(original)
        assertEquals(FinderMode.CREATE,session.state.value.finderMode)
        assertEquals(original.points.first(),session.state.value.start!!.coordinate)
        assertEquals(1000.0,session.state.value.targetDistanceM!!,.01)
        session.applyOptions(listOf(PlannerPlace(start)),true,"loop")
        session.generateAutomatically()
        assertEquals(0,services.generations);assertEquals(0,services.uses);assertEquals(0,services.privateSaves)
        assertTrue(session.state.value.candidates.isEmpty())
        session.showNearby()
        assertEquals(5000.0,session.state.value.targetDistanceM!!,.01)
        assertEquals(start,session.state.value.start!!.coordinate)
        session.showCreate()
        assertEquals(1000.0,session.state.value.targetDistanceM!!,.01)
        assertEquals(1,session.state.value.waypoints.size)
        assertEquals(750.0,original.distanceM,.01)
        session.generate();assertEquals(1,services.generations);assertTrue(services.request!!.generatedOnly)
        session.close();scope.cancel()
    }
    @Test fun savedWorksWithoutLocationAndLateReadsCannotReplaceCreateDraft() = runBlocking {
        val saved=route("saved");val services=Services(listOf(saved));val scope=CoroutineScope(SupervisorJob()+Dispatchers.Unconfined)
        val session=RoutePlannerSession("fixture",PlannerActivity.RUNNING,5000.0,services,scope,mapFirst=true)
        session.showSaved();assertEquals("saved",session.state.value.selected!!.id)
        assertTrue(session.canUse(saved));assertEquals(0,services.generations)
        session.accept({},saved,saveOnly=true)
        assertEquals(1,services.privateSaves);assertEquals(0,services.uses)
        services.savedGate=CompletableDeferred();session.showSaved();session.showCreate()
        services.savedGate!!.complete(listOf(route("late")))
        assertEquals(FinderMode.CREATE,session.state.value.finderMode)
        assertTrue(session.state.value.candidates.isEmpty())
        assertEquals(0,services.generations)
        session.close();scope.cancel()
    }
    @Test fun nearbyLoadsWithoutGeneratingAndOptionsReturnToRetainedSelection() = runBlocking {
        val services=Services(listOf(route("first"),route("second")))
        val scope=CoroutineScope(SupervisorJob()+Dispatchers.Unconfined)
        val session=RoutePlannerSession("fixture",PlannerActivity.RUNNING,5000.0,services,scope,mapFirst=true)
        session.edit(start=PlannerPlace(start));session.generateAutomatically()
        assertEquals(0,services.generations);assertEquals(1,services.nearbyReads)
        session.select(services.nearby[1]);assertTrue(session.canUse(services.nearby[1]))
        session.generate();assertFalse(session.state.value.nearbyMode);assertTrue(services.request!!.generatedOnly)
        session.applyOptions(emptyList(),true,"loop")
        assertTrue(session.state.value.nearbyMode);assertEquals("second",session.state.value.selected?.id)
        session.generateAutomatically();assertEquals(1,services.nearbyReads)
        session.generate();session.showNearby();assertEquals("second",session.state.value.selected?.id)
        session.edit(distance=10000.0);assertTrue(session.state.value.candidates.isEmpty());session.generateAutomatically()
        assertEquals(2,services.nearbyReads)
        session.close();scope.cancel()
    }
    @Test fun attachedRouteStaysNearbyAndPreservesCanonicalDirectionOnUse() = runBlocking {
        val services=Services(emptyList());val scope=CoroutineScope(SupervisorJob()+Dispatchers.Unconfined)
        val attached=route("attached").copy(source=PlannerSource.GENERATED)
        val session=RoutePlannerSession("fixture",PlannerActivity.RUNNING,5000.0,services,scope,AcceptedPlannerRoute("fixture",attached,reverse=true),mapFirst=true)
        session.generateAutomatically()
        assertTrue(session.state.value.nearbyMode);assertEquals(0,services.generations)
        assertEquals(attached.points.reversed(),session.state.value.selected!!.points)
        session.generate();session.showNearby();session.applyOptions(emptyList(),true,"loop")
        assertTrue(session.state.value.reverse)
        var result:AcceptedPlannerRoute?=null;session.accept({result=it})
        assertEquals(attached.points,result!!.candidate.points);assertTrue(result!!.reverse)
        session.close();scope.cancel()
    }
    @Test fun radiusIsCommittedIndependentlyAndRankingKeepsTheFullEligibleDeck() = runBlocking {
        val services=Services(listOf(route("first")))
        val scope=CoroutineScope(SupervisorJob()+Dispatchers.Unconfined)
        val session=RoutePlannerSession("fixture",PlannerActivity.RUNNING,5000.0,services,scope,mapFirst=true)
        assertEquals(10000.0,session.state.value.nearbyRadiusM,.01)
        session.edit(start=PlannerPlace(start));session.generateAutomatically()
        session.applyOptions(emptyList(),false,"loop",15000.0)
        assertEquals(15000.0,services.radius!!,.01);assertEquals(5000.0,session.state.value.targetDistanceM!!,.01)
        val routes=(0..30).map { route("r$it") } + route("edge",3500.0) + route("too-short",3499.0) + route("outer",5000.0,.12)
        assertEquals(32,rankNearbyPlannerRoutes(routes,start,PlannerActivity.RUNNING,5000.0).size)
        assertEquals(33,rankNearbyPlannerRoutes(routes,start,PlannerActivity.RUNNING,5000.0,15000.0).size)
        session.close();scope.cancel()
    }
    @Test fun generationRetainsReadOnlySelectedPreviewUntilSettled() = runBlocking {
        val services=Services(listOf(route("first"),route("second")))
        val scope=CoroutineScope(SupervisorJob()+Dispatchers.Unconfined)
        val session=RoutePlannerSession("fixture",PlannerActivity.RUNNING,5000.0,services,scope,mapFirst=true)
        session.edit(start=PlannerPlace(start));session.generateAutomatically();session.select(services.nearby[1])
        services.gate=CompletableDeferred();session.generate()
        assertTrue(session.state.value.busy);assertEquals("second",session.state.value.selected?.id)
        assertFalse(session.canUse(services.nearby[1]));session.select(services.nearby[0]);assertEquals("second",session.state.value.selected?.id)
        services.gate!!.complete(Unit);yield();assertFalse(session.state.value.busy)
        session.showNearby();assertEquals("second",session.state.value.selected?.id);assertTrue(session.canUse(services.nearby[1]))
        session.close();scope.cancel()
    }
    @Test fun currentLocationRetainsReadOnlyPreviewAndRecoversAfterAcquisitionOrReplacement() = runBlocking {
        val services=Services(listOf(route("first"),route("second")))
        val scope=CoroutineScope(SupervisorJob()+Dispatchers.Unconfined)
        val session=RoutePlannerSession("fixture",PlannerActivity.RUNNING,5000.0,services,scope,mapFirst=true)
        session.edit(start=PlannerPlace(start));session.generateAutomatically();session.select(services.nearby[1])
        services.locationGate=CompletableDeferred();session.locate()
        assertTrue(session.state.value.locating);assertEquals("second",session.state.value.selected?.id)
        assertFalse(session.canUse(services.nearby[1]))
        services.locationGate!!.complete(null);yield()
        assertTrue(session.state.value.locationUnavailable);assertTrue(session.canUse(services.nearby[1]))
        services.locationGate=CompletableDeferred();services.nearbyGate=CompletableDeferred();session.locate()
        services.locationGate!!.complete(PlannerPlace(start.copy(latitude=start.latitude+.001)));yield()
        assertTrue(session.state.value.busy);assertFalse(session.state.value.resultsCurrent)
        assertEquals("second",session.state.value.selected?.id);assertFalse(session.canUse(services.nearby[1]))
        services.nearbyGate!!.complete(Unit);yield()
        assertFalse(session.state.value.busy);assertEquals("second",session.state.value.selected?.id)
        assertTrue(session.canUse(services.nearby[1]));assertEquals(0,services.generations)
        session.close();scope.cancel()
    }
    @Test fun invalidGenerateCannotLeaveNearby() = runBlocking {
        val scope=CoroutineScope(SupervisorJob()+Dispatchers.Unconfined)
        val services=Services(emptyList())
        val session=RoutePlannerSession("fixture",PlannerActivity.RUNNING,5000.0,services,scope,mapFirst=true)
        session.generate();assertTrue(session.state.value.nearbyMode);assertEquals(0,services.generations)
        session.close();scope.cancel()
    }
}
