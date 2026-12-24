package com.plainstride.outbound

import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.background
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import android.content.Intent
import android.net.Uri
import androidx.test.core.app.ActivityScenario
import androidx.test.platform.app.InstrumentationRegistry
import androidx.compose.ui.test.*
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.rememberNavController
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.junit4.createEmptyComposeRule
import com.plainstride.outbound.core.auth.*
import com.plainstride.outbound.core.database.*
import com.plainstride.outbound.core.network.PlainstrideJson
import com.plainstride.outbound.core.network.AccessTokenProvider
import com.plainstride.outbound.core.network.AccountRequestContext
import com.plainstride.outbound.feature.social.*
import com.plainstride.outbound.feature.social.R as SocialR
import com.plainstride.outbound.feature.community.*
import com.plainstride.outbound.feature.community.planning.AcceptedPlannerRoute
import com.plainstride.outbound.feature.community.planning.PlannerActivity
import com.plainstride.outbound.feature.community.planning.PlannerCandidate
import com.plainstride.outbound.feature.community.planning.PlannerCoordinate
import com.plainstride.outbound.feature.community.planning.PlannerPlace
import com.plainstride.outbound.feature.community.planning.PlannerRequest
import com.plainstride.outbound.feature.community.planning.PlannerResults
import com.plainstride.outbound.feature.community.planning.PlannerServices
import com.plainstride.outbound.feature.community.planning.PlannerSource
import com.plainstride.outbound.feature.community.planning.RoutePlannerScreen
import com.plainstride.outbound.feature.community.planning.RoutePlannerViewModel
import com.plainstride.outbound.feature.safety.*
import com.plainstride.outbound.core.data.ActivityRepository
import com.plainstride.outbound.core.designsystem.EventDistanceInput
import com.plainstride.outbound.core.designsystem.EventTargetInput
import com.plainstride.outbound.core.designsystem.PlainstrideTheme
import com.plainstride.outbound.core.model.activity.SavedActivity
import com.plainstride.outbound.core.model.activity.ActivityType
import com.plainstride.outbound.core.model.activity.MeasurementUnitSystem
import dagger.hilt.android.EntryPointAccessors
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.async
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.withTimeout
import kotlinx.coroutines.delay
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.first
import androidx.lifecycle.lifecycleScope
import kotlinx.coroutines.launch
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import androidx.lifecycle.ViewModelProvider
import androidx.room.withTransaction
import okhttp3.mockwebserver.*
import org.junit.*
import java.net.InetAddress
import java.time.Instant
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/** Real app callbacks, navigation graph, Room and HTTP; synthetic account in an isolated APK. */
class NavigationInteractionTest {
    @get:Rule val ui = createEmptyComposeRule()
    private val context get() = InstrumentationRegistry.getInstrumentation().targetContext
    private lateinit var server: MockWebServer
    private var scenario: ActivityScenario<MainActivity>? = null
    private var launchIntent: Intent? = null
    private val requests = ConcurrentHashMap.newKeySet<String>()
    private val requestBodies = ConcurrentHashMap<String, String>()
    private val authorizedRequestCounts = ConcurrentHashMap<Pair<String?, String>, Int>()
    private val authorizedRequestBodies = ConcurrentHashMap<Pair<String?, String>, String>()
    private val authorizedStatuses = ConcurrentHashMap<Pair<String?, String>, Int>()
    private val requestCounts = ConcurrentHashMap<String, Int>()
    private val statuses = ConcurrentHashMap<String, Int>()
    private val responses = ConcurrentHashMap<String, String>()
    private var gate: CountDownLatch? = null
    private var gatedPath: String? = null
    private var gatedAuthorization: String? = null
    private var onFixtureRequest: ((String, String?) -> Unit)? = null
    private val person = SocialPerson("fixture-person", "Fixture Contact", username = "fixture_contact")
    private val post = SocialPost("fixture-post", person, FeedActivity("fixture-activity", "Fixture Morning Run", startedAt = "2026-10-30T08:00:00Z", distanceM = 5000.0, durationSecs = 1800))
    private val home get() = SocialHome(posts = listOf(post))

    private val dependencies get() = EntryPointAccessors.fromApplication(context.applicationContext, NavigationFixtureDependencies::class.java)

    // ActivityScenario waits for first draw before returning. Its host clock cannot
    // advance the composited startup frame during that wait. This test-only listener
    // releases MainActivity's window hold; PlainstrideApp still owns readiness/UI.
    private val fixtureDrawGate = object : android.app.Application.ActivityLifecycleCallbacks {
        override fun onActivityPostCreated(activity: android.app.Activity, state: android.os.Bundle?) {
            if (activity is MainActivity) {
                val field = MainActivity::class.java.getDeclaredField("launchReady").apply { isAccessible = true }
                activity.window.decorView.viewTreeObserver.addOnPreDrawListener {
                    field.setBoolean(activity, true)
                    true
                }
            }
        }
        override fun onActivityCreated(activity: android.app.Activity, state: android.os.Bundle?) {}
        override fun onActivityStarted(activity: android.app.Activity) {}
        override fun onActivityResumed(activity: android.app.Activity) {}
        override fun onActivityPaused(activity: android.app.Activity) {}
        override fun onActivityStopped(activity: android.app.Activity) {}
        override fun onActivitySaveInstanceState(activity: android.app.Activity, state: android.os.Bundle) {}
        override fun onActivityDestroyed(activity: android.app.Activity) {}
    }

    @Before fun prepare() {
        ui.mainClock.autoAdvance = false
        check(context.packageName.endsWith(".navigationtest"))
        check(BuildConfig.API_BASE_URL == "http://127.0.0.1:18787/")
        (context.applicationContext as android.app.Application).registerActivityLifecycleCallbacks(fixtureDrawGate)
        responses["/v1/auth/me"] = """{"id":"fixture-self","displayName":"Fixture Self","onboardingCompleted":true,"onboardingStatus":"completed"}"""
        responses["/v1/social/home"] = PlainstrideJson.encodeToString(home)
        responses["/v1/social/connections"] = PlainstrideJson.encodeToString(ConnectionsResponse(listOf(ConnectionDto("fixture-connection", "accepted", "outgoing", SocialPerson("roster-person", "Roster Contact")))))
        responses["/v1/social/people/search"] = PlainstrideJson.encodeToString(PeopleResponse(listOf(person)))
        responses["/v1/social/users/fixture-person/profile"] = PlainstrideJson.encodeToString(ProfileResponse(person))
        responses["/v1/social/notifications"] = """{"notifications":[]}"""
        responses["/v1/social/groups"] = """{"groups":[]}"""
        responses["/v1/social/groups/invitations/inbox"] = """{"invitations":[]}"""
        responses["/v1/social/posts/fixture-post/photos"] = """{"photos":[]}"""
        responses["/v1/social/activity-events/open-room"] = """{"room":null}"""
        responses["/v1/safety/live-shares/invited"] = """{"sessions":[]}"""
        server = MockWebServer().apply {
            dispatcher = object : Dispatcher() {
                override fun dispatch(request: RecordedRequest): MockResponse {
                    val path = request.requestUrl!!.encodedPath
                    val authorization = request.getHeader("Authorization")
                    val authorizedPath = authorization to path
                    request.body.clone().readUtf8().takeIf { it.isNotEmpty() }?.let {
                        requestBodies[path] = it
                        authorizedRequestBodies[authorizedPath] = it
                    }
                    onFixtureRequest?.invoke(path, requestBodies[path])
                    requests.add(path)
                    requestCounts.merge(path, 1) { count, increment -> count + increment }
                    authorizedRequestCounts.merge(authorizedPath, 1) { count, increment -> count + increment }
                    if (path == gatedPath && (gatedAuthorization == null || authorization == gatedAuthorization)) gate?.await(20, TimeUnit.SECONDS)
                    return (responses[request.path] ?: responses[path])?.let { MockResponse().setResponseCode(authorizedStatuses[authorizedPath] ?: statuses[path] ?: 200).setHeader("Content-Type", "application/json").setBody(it) }
                        ?: MockResponse().setResponseCode(404).setHeader("Content-Type", "application/json").setBody("{}")
                }
            }
        }
        server.start(InetAddress.getByName("127.0.0.1"), 18787)
        context.getSharedPreferences("fox_companion_attention", 0).edit().clear().commit()
        context.getSharedPreferences("notification_permission", 0).edit().putBoolean("primer_shown", true).putBoolean("requested", true).commit()
        context.getSharedPreferences("motion_permission", 0).edit().putBoolean("requested", true).commit()
        runBlocking {
            dependencies.database().clearAllTables()
            dependencies.session().install(SessionCredentials("fixture-access", Long.MAX_VALUE, "fixture-refresh", Long.MAX_VALUE, SessionAccount("fixture-self", true, "completed")))
        }
    }
    @After fun finish() {
        gate?.countDown()
        try {
            // MainActivity.setIntent updates warm-link data; ActivityScenario filters lifecycle
            // callbacks by the original intent, so restore that filter before closing it.
            scenario?.onActivity { activity -> launchIntent?.let { activity.intent = Intent(it) } }
            scenario?.close()
        } finally {
            (context.applicationContext as android.app.Application).unregisterActivityLifecycleCallbacks(fixtureDrawGate)
            if (::server.isInitialized) server.shutdown()
        }
    }
    private fun launch(link: String? = null, sharedText: String? = null) {
        val intent = Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK)
        if (link != null) intent.data = Uri.parse(link)
        if (sharedText != null) intent.setAction(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, sharedText)
        launchIntent = Intent(intent)
        // ActivityScenario awaits the first draw; allow Compose to resolve the
        // production launch gate before switching back to the controlled clock.
        ui.mainClock.autoAdvance = true
        android.util.Log.i("NavigationFixture", "launch_before_scenario")
        scenario = ActivityScenario.launch(intent)
        scenario!!.onActivity { activity ->
            val launch = ViewModelProvider(activity)[LaunchReadinessViewModel::class.java]
            val settings = ViewModelProvider(activity)[com.plainstride.outbound.feature.settings.SettingsViewModel::class.java]
            android.util.Log.i("NavigationFixture", "launch_after_scenario snapshotReady=${launch.state.value != null} settingsReady=${settings.state.value.readyAccountId != null}")
        }
        ui.mainClock.autoAdvance = false
    }
    private fun shown(text: String) {
        ui.waitUntil(20_000) { ui.mainClock.advanceTimeBy(500); ui.onAllNodesWithText(text, substring = false).fetchSemanticsNodes().isNotEmpty() }
    }
    private fun click(text: String) { shown(text); ui.onAllNodesWithText(text)[0].performClick() }
    private fun me() {
        ui.waitUntil(20_000) { ui.mainClock.advanceTimeBy(500); ui.onAllNodesWithContentDescription("Me").fetchSemanticsNodes().isNotEmpty() }
        ui.onNodeWithContentDescription("Me").performClick(); shown("Me")
    }
    private fun back() { InstrumentationRegistry.getInstrumentation().sendKeyDownUpSync(android.view.KeyEvent.KEYCODE_BACK); ui.mainClock.advanceTimeBy(1000); ui.waitForIdle() }
    private fun reopenEvent(eventId: String) {
        back()
        context.startActivity(Intent(context, MainActivity::class.java)
            .setData(Uri.parse("plainstride://notification/event?id=$eventId"))
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP))
    }

    private fun captureEventAttendance(name: String, anchor: String? = null) {
        anchor?.let { ui.onNodeWithText(it).performScrollTo().assertIsDisplayed() }
        ui.mainClock.advanceTimeBy(350)
        ui.waitForIdle()
        val screenshot = requireNotNull(InstrumentationRegistry.getInstrumentation().uiAutomation.takeScreenshot())
        java.io.File(context.getExternalFilesDir(null), "event-attendance-$name.png").outputStream().use {
            screenshot.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, it)
        }
        screenshot.recycle()
    }

    private val companionInboxFixture get() = """{"notifications":[""" +
        """{"id":"fixture-companion-request","type":"connectionRequest","objectId":"fixture-connection","message":"Fixture Contact wants to connect.","readAt":null,"createdAt":"${Instant.now().minusSeconds(300)}","actor":null},""" +
        """{"id":"fixture-companion-cheer","type":"cheer","objectId":"fixture-post","message":"Roster Contact cheered your activity.","readAt":null,"createdAt":"${Instant.now().minusSeconds(600)}","actor":null}""" +
        "]}"

    private fun waitForTag(tag: String, timeout: Long = 20_000) =
        ui.waitUntil(timeout) { ui.mainClock.advanceTimeBy(500); ui.onAllNodesWithTag(tag).fetchSemanticsNodes().isNotEmpty() }

    private fun publicRouteFixture(enabled: Boolean = true, capabilityBody: String? = null) {
        responses["/v1/routes/capabilities"] = capabilityBody ?: """{"publicRoutesEnabled":$enabled,"hybridEnabled":false,"enrichmentEnabled":false}"""
        responses["/v1/routes/public-routes"] = """{"coverage":"available","trails":[{"id":"fixture-public","name":"Fixture Public Trail","points":[{"latitude":47.67,"longitude":-122.10},{"latitude":47.68,"longitude":-122.11},{"latitude":47.69,"longitude":-122.12}],"distanceM":2700,"attribution":"OpenStreetMap contributors","start":{"latitude":47.67,"longitude":-122.10},"accessOffsetM":120,"section":true}]}"""
    }
    private fun launchPublicLibrary(onSelect: (CommunityRoute?,Boolean) -> Unit = { _,_ -> }) {
        // Use the existing DEBUG scene to release MainActivity's startup draw gate;
        // the production route screen below owns this fixture's real UI.
        val intent = Intent(context, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK)
            .putExtra("debug_session_effort", true)
        launchIntent = Intent(intent)
        scenario = ActivityScenario.launch(intent)
        scenario!!.onActivity { activity -> activity.setContent {
            com.plainstride.outbound.core.designsystem.PlainstrideTheme {
                CommunityRouteScreen("fixture-self",{},RouteLibrary(),RouteScope.NEARBY,{}, {null},{},
                    selectionMode=true,embeddedSelection=true,
                    publicRoutesStart=com.plainstride.outbound.feature.community.planning.PlannerCoordinate(47.67,-122.10),
                    onSelectRoute=onSelect)
            }
        } }
    }

    private fun publicScreenshot(name: String) {
        ui.mainClock.advanceTimeBy(1000)
        ui.waitForIdle()
        InstrumentationRegistry.getInstrumentation().uiAutomation.waitForIdle(500, 3000)
        val screenshot = InstrumentationRegistry.getInstrumentation().uiAutomation.takeScreenshot()
        java.io.File(context.getExternalFilesDir(null),"public-routes-$name.png").outputStream().use {
            screenshot.compress(android.graphics.Bitmap.CompressFormat.PNG,100,it)
        }
        screenshot.recycle()
    }

    @Test fun raceUnitChoicesReopenIndependentlyWithoutChangingTargets() {
        val preferences = context.getSharedPreferences("event_goal_units", 0)
        check(preferences.edit().clear().commit())
        try {
            launch()
            val open = mutableStateOf(true)
            val defaults = mutableStateOf(MeasurementUnitSystem.imperial)
            val distance = mutableStateOf<Double?>(10_000.0)
            val finishTime = mutableStateOf<Int?>(3_600)
            scenario!!.onActivity { activity ->
                activity.setContent {
                    PlainstrideTheme {
                        Column(Modifier.fillMaxSize().padding(16.dp).verticalScroll(rememberScrollState())) {
                            if (open.value) {
                                EventDistanceInput(
                                    distance.value, defaults.value,
                                    onChange = { distance.value = it },
                                    onUnitSelected = {},
                                )
                                EventTargetInput(
                                    finishTime.value, distance.value ?: 0.0, defaults.value,
                                    onUnitSelected = {},
                                ) {
                                    finishTime.value = it
                                }
                            }
                        }
                    }
                }
            }
            fun showPaceUnits() {
                click("Pace")
                ui.mainClock.advanceTimeBy(500)
                ui.waitForIdle()
            }
            val perMile = ui.onNodeWithContentDescription("Minutes per mile")
            val perKilometer = ui.onNodeWithContentDescription("Minutes per kilometer")
            val kilometers = ui.onNodeWithContentDescription("Kilometers")
            showPaceUnits()
            ui.onNodeWithContentDescription("Miles").assertIsSelected()
            perMile.assertIsSelected()
            kilometers.performClick()
            perKilometer.performClick()
            ui.mainClock.advanceTimeBy(500)
            perKilometer.assertIsSelected()
            perMile.performClick()
            ui.mainClock.advanceTimeBy(500)
            perMile.assertIsSelected()
            val screenshot = requireNotNull(InstrumentationRegistry.getInstrumentation().uiAutomation.takeScreenshot())
            java.io.File(context.getExternalFilesDir(null), "race-unit-choices.png").outputStream().use {
                screenshot.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, it)
            }
            screenshot.recycle()

            fun reopen(units: MeasurementUnitSystem) {
                ui.runOnIdle { open.value = false }
                ui.mainClock.advanceTimeBy(500)
                ui.runOnIdle { defaults.value = units; open.value = true }
                showPaceUnits()
                kilometers.assertIsSelected()
                perMile.assertIsSelected()
                ui.runOnIdle {
                    Assert.assertEquals(10_000.0, requireNotNull(distance.value), 0.0)
                    Assert.assertEquals(3_600, finishTime.value)
                }
            }
            reopen(MeasurementUnitSystem.metric)
            reopen(MeasurementUnitSystem.imperial)
        } finally {
            check(preferences.edit().clear().commit())
        }
    }

    @Test fun activityPostMapVisibilityCancelsAndSaves() {
        val owned = post.copy(isCurrentUser = true, hideRouteEndpoints = true)
        val path = "/v1/social/posts/fixture-post/map-visibility"
        responses["/v1/social/home"] = PlainstrideJson.encodeToString(SocialHome(posts = listOf(owned)))
        responses[path] = PlainstrideJson.encodeToString(owned.copy(hideRouteEndpoints = false))
        launch()
        me()
        ui.onNodeWithContentDescription("Social").performClick()
        click("Feed")
        shown("Fixture Morning Run")
        val results = java.util.Collections.synchronizedList(mutableListOf<SocialMessage>())
        scenario!!.onActivity { activity ->
            val social = ViewModelProvider(activity)["shared_social_fixture-self", SocialViewModel::class.java]
            activity.lifecycleScope.launch { social.messages.collect { results.add(it) } }
        }

        fun openVisibility() {
            ui.onNodeWithContentDescription("Post actions").performClick()
            click("Map visibility")
        }

        openVisibility()
        shown("Show full route")
        publicScreenshot("post-map-hidden")
        click("Cancel")
        Assert.assertFalse(requests.contains(path))
        statuses[path] = 503
        openVisibility()
        click("Show full route")
        ui.waitUntil(10_000) { results.contains(SocialMessage.MAP_VISIBILITY_FAILED) }
        publicScreenshot("post-map-save-failed")
        statuses.remove(path)
        openVisibility()
        click("Show full route")
        ui.waitUntil(10_000) { requestBodies[path]?.contains("false") == true }
        ui.waitUntil(10_000) {
            ui.mainClock.advanceTimeBy(500)
            runBlocking {
                (dependencies.social().observeHome("fixture-self", context.resources.configuration.locales[0].toLanguageTag())
                    .first() as? CachedSocialHome.Available)?.value?.posts?.firstOrNull()?.hideRouteEndpoints == false
            }
        }
        openVisibility()
        shown("Hide start and end")
        publicScreenshot("post-map-visible")
    }

    @Test fun workoutCandidateCoverageReusesFreshEmptyReadsAndFencesRefreshes() = runBlocking {
        val coverageToken = "fixture-workout-coverage-access"
        val authorization = "Bearer $coverageToken"
        gatedAuthorization = authorization
        val clock = java.util.concurrent.atomic.AtomicReference(Instant.now())
        val owner = java.util.concurrent.atomic.AtomicReference(com.plainstride.outbound.core.network.AccountRequestContext("fixture-self", 1))
        val tokens = object : com.plainstride.outbound.core.network.AccessTokenProvider {
            override suspend fun validAccessToken() = coverageToken
            override fun captureAccount(accountId: String) = owner.get().takeIf { it.accountId == accountId }
            override fun isCurrent(context: com.plainstride.outbound.core.network.AccountRequestContext) = owner.get() == context
        }
        val repository = com.plainstride.outbound.core.data.OfflineFirstActivityRepository(dependencies.database(), dependencies.activitiesApi(), tokens,
            dependencies.activityMediaStore(), dependencies.activityPhotos(), dependencies.analytics(), { owner.get().accountId }, clock::get)
        val sport = com.plainstride.outbound.core.model.Modality.run
        val path = "/v1/activities"
        responses[path] = "{\"activities\":[],\"hasMore\":false}"
        fun calls() = authorizedRequestCounts[authorization to path] ?: 0
        suspend fun read() = repository.completionCandidates(owner.get().accountId, sport)
        suspend fun requestArrives(previous: Int) = withTimeout(10_000) { while (calls() <= previous) delay(10) }
        fun stale() { clock.set(clock.get().plusSeconds(60)) }
        val initial = calls()
        Assert.assertTrue(read().isEmpty())
        Assert.assertTrue(read().isEmpty())
        repository.completionCandidates(owner.get().accountId, com.plainstride.outbound.core.model.Modality.walk)
        Assert.assertEquals(initial + 1, calls()) // Empty coverage and other sports share the same successful read.
        clock.set(clock.get().plusSeconds(59))
        read(); Assert.assertEquals(initial + 1, calls())
        clock.set(clock.get().plusSeconds(1))
        read(); Assert.assertEquals(initial + 2, calls()) // The 60-second boundary is deterministic.

        stale(); gatedPath = path; gate = CountDownLatch(1)
        val previous = calls()
        val first = async(Dispatchers.IO) { read() }
        requestArrives(previous)
        val waiter = async(Dispatchers.IO, start = kotlinx.coroutines.CoroutineStart.UNDISPATCHED) { read() }
        waiter.cancelAndJoin() // A dismissed waiter does not cancel the active shared read.
        gate!!.countDown(); first.await(); gatedPath = null
        Assert.assertEquals(previous + 1, calls())
        read(); Assert.assertEquals(previous + 1, calls())

        stale(); authorizedStatuses[authorization to path] = 503
        val failedBefore = calls()
        repeat(2) {
            try { read(); Assert.fail("Expected candidate read failure") }
            catch (_: java.io.IOException) { /* Failed coverage must be retried immediately. */ }
        }
        Assert.assertEquals(failedBefore + 2, calls())
        authorizedStatuses.remove(authorization to path); read()
        val beforeInvalidation = calls()
        repository.invalidateCompletionCandidate(owner.get().accountId, "fixture-accepted-link")
        read(); Assert.assertEquals(beforeInvalidation + 1, calls())

        // An accepted link while an older read is held cannot let that read establish fresh coverage.
        stale(); gatedPath = path; gate = CountDownLatch(1)
        val beforeRace = calls()
        val race = async(Dispatchers.IO) { read() }
        requestArrives(beforeRace)
        repository.invalidateCompletionCandidate(owner.get().accountId, "fixture-racing-link")
        val afterLink = async(Dispatchers.IO, start = kotlinx.coroutines.CoroutineStart.UNDISPATCHED) { read() }
        gate!!.countDown(); race.await(); afterLink.await(); gatedPath = null
        read(); Assert.assertEquals(beforeRace + 2, calls())

        // Credential generation and account changes fence both freshness and writes from old reads.
        val beforeCredential = calls()
        owner.set(owner.get().copy(generation = 2))
        read(); Assert.assertEquals(beforeCredential + 1, calls())
        stale(); gatedPath = path; gate = CountDownLatch(1)
        val beforeAccount = calls()
        val oldAccount = owner.get().accountId
        val oldRead = async(Dispatchers.IO) { repository.completionCandidates(oldAccount, sport) }
        requestArrives(beforeAccount)
        owner.set(com.plainstride.outbound.core.network.AccountRequestContext("fixture-other", 3))
        gate!!.countDown()
        try { oldRead.await(); Assert.fail("Expected stale owner cancellation") }
        catch (_: kotlinx.coroutines.CancellationException) { /* Stale work cannot checkpoint coverage. */ }
        gatedPath = null
        read(); Assert.assertEquals(beforeAccount + 2, calls())
        read(); Assert.assertEquals(beforeAccount + 2, calls())

        // Cancelled leaders do not establish freshness; the next intent starts a new request.
        stale(); gatedPath = path; gate = CountDownLatch(1)
        val beforeCancel = calls()
        val cancelled = async(Dispatchers.IO) { read() }
        requestArrives(beforeCancel)
        cancelled.cancelAndJoin(); gate!!.countDown(); gatedPath = null
        read(); Assert.assertEquals(beforeCancel + 2, calls())
        Assert.assertNull(authorizedRequestBodies[authorization to path]) // Coverage lookup never uploads activity bodies.
    }

    @Test fun workoutCandidatesUseExistingSyncedRoomHistoryAndCurrentRemotePolicy() = runBlocking {
        val account = "fixture-self"
        val repository = dependencies.activities()
        val database = dependencies.database()
        val time = Instant.now().minusSeconds(600).toString()
        fun local(id: String) = SavedActivity(id, account, serverActivityId = "server-$id", type = ActivityType.running,
            title = "Existing $id", createdAt = time, startedAt = time, endedAt = time,
            durationSecs = 600, distanceM = 1000.0, localUpdatedAt = time, serverUpdatedAt = time)
        val receipt = com.plainstride.outbound.core.model.PerformedWorkoutReference("issued-workout-v1", "issuance", "revision", "slot", "version", true)
        database.withTransaction {
            val history = listOf(local("eligible"), local("pending"), local("deleted"), local("linked"),
                local("performed").copy(performedWorkoutReference = receipt))
            history.forEach { repository.save(it) }
            // Seed previously synced rows and a deferred mutation without triggering a fixture upload.
            database.syncOutboxDao().deleteForAccount(account)
            val now = Instant.now()
            database.syncOutboxDao().enqueue(SyncOutboxEntity(
                operationId = "fixture-pending", accountId = account, aggregateType = "activity",
                aggregateId = "pending", operationType = "upsert", idempotencyKey = "fixture-pending",
                payloadJson = "{}", createdAtEpochMs = now.toEpochMilli(),
                nextAttemptAtEpochMs = now.plusSeconds(3600).toEpochMilli(),
            ))
            database.activityDao().tombstone(account, "deleted", now.toEpochMilli())
            database.accountProjectionDao().upsertCompletion(ActivityCompletionEntity(account, "linked", 0, "slot", null, "confirmed", "{}"))
        }
        Assert.assertTrue(database.accountCacheDao().entries(account, "workout-link-summary-v1").isEmpty())
        val callsBefore = requestCounts["/v1/activities"] ?: 0
        Assert.assertEquals(listOf("server-eligible"), repository.cachedCompletionCandidates(account, com.plainstride.outbound.core.model.Modality.run).map { it.id })
        Assert.assertEquals(callsBefore, requestCounts["/v1/activities"] ?: 0)

        val remote = com.plainstride.outbound.core.network.RemoteActivityDto("server-eligible", clientActivityId = "eligible",
            clientData = kotlinx.serialization.json.JsonObject(emptyMap()), activityType = "running", title = "Current server summary", startedAt = time,
            endedAt = time, durationSecs = 600, distanceM = 1000.0, createdAt = time, updatedAt = time, completionPolicyVersion = "manual-completion-v1")
        suspend fun overlay(row: com.plainstride.outbound.core.network.RemoteActivityDto) {
            database.accountCacheDao().upsert(AccountCacheEntity(account, "workout-link-summary-v1", row.id, "und",
                PlainstrideJson.encodeToString(row), null, Instant.parse(row.updatedAt).toEpochMilli(), Instant.now().plusSeconds(86400).toEpochMilli()))
        }
        overlay(remote.copy(completionPolicyVersion = null))
        Assert.assertTrue(repository.cachedCompletionCandidates(account, com.plainstride.outbound.core.model.Modality.run).isEmpty())
        overlay(remote.copy(updatedAt = Instant.parse(time).minusSeconds(60).toString(), completionPolicyVersion = null))
        Assert.assertEquals("Existing eligible", repository.cachedCompletionCandidates(account, com.plainstride.outbound.core.model.Modality.run).single().title)
        overlay(remote)
        Assert.assertEquals("Current server summary", repository.cachedCompletionCandidates(account, com.plainstride.outbound.core.model.Modality.run).single().title)
        repository.invalidateCompletionCandidate(account, remote.id)
        Assert.assertTrue(repository.cachedCompletionCandidates(account, com.plainstride.outbound.core.model.Modality.run).isEmpty())
        responses["/v1/activities"] = PlainstrideJson.encodeToString(com.plainstride.outbound.core.network.ActivityListResponse(listOf(remote), false))
        Assert.assertEquals(remote.id, repository.completionCandidates(account, com.plainstride.outbound.core.model.Modality.run).single().id)
        repository.invalidateCompletionCandidate(account, "fixture-force-coverage-refresh")
        statuses["/v1/activities"] = 503
        try { repository.completionCandidates(account, com.plainstride.outbound.core.model.Modality.run); Assert.fail("Expected failed read") }
        catch (_: java.io.IOException) { /* A failed refresh retains the useful warm projection. */ }
        Assert.assertEquals(remote.id, repository.cachedCompletionCandidates(account, com.plainstride.outbound.core.model.Modality.run).single().id)
        Assert.assertNull(requestBodies["/v1/activities"])
    }

    @Test fun workoutDetailCompletionLookupFailureRetryAndManualConfirmation() {
        val day = java.time.LocalDate.now(java.time.ZoneOffset.UTC)
        val started = day.atTime(8, 0).toInstant(java.time.ZoneOffset.UTC).toString()
        val workout = com.plainstride.outbound.core.model.PlannedWorkout(
            id = "fixture-workout", scheduledDate = day.toString(), modality = com.plainstride.outbound.core.model.Modality.run,
            stimulus = com.plainstride.outbound.core.model.TrainingStimulus.easyAerobic, title = "Fixture easy run", durationSeconds = 1800,
            isKeyWorkout = false, status = "planned")
        val planning = com.plainstride.outbound.core.model.PlanningState(revision = 1,
            plan = com.plainstride.outbound.core.model.TrainingPlan("fixture-plan", "base", "template"),
            workouts = listOf(workout), planningStatus = com.plainstride.outbound.core.model.PlanningStatus.stable)
        responses["/v1/planning/state"] = PlainstrideJson.encodeToString(planning)
        val candidate = com.plainstride.outbound.core.network.RemoteActivityDto(id = "candidate-run", clientData = kotlinx.serialization.json.JsonObject(emptyMap()),
            activityType = "running", title = "Fixture recorded run", startedAt = started, endedAt = started, durationSecs = 1800,
            distanceM = 5000.0, createdAt = started, updatedAt = started, completionPolicyVersion = "manual-completion-v1")
        responses["/v1/activities"] = PlainstrideJson.encodeToString(com.plainstride.outbound.core.network.ActivityListResponse(listOf(candidate), false))
        statuses["/v1/activities"] = 503
        val intent = Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK).putExtra("debug_session_effort", true)
        launchIntent = Intent(intent)
        scenario = ActivityScenario.launch(intent)
        scenario!!.onActivity { activity ->
            val model = ViewModelProvider(activity)[com.plainstride.outbound.feature.today.TodayViewModel::class.java]
            activity.setContent {
                com.plainstride.outbound.core.designsystem.PlainstrideTheme {
                    com.plainstride.outbound.feature.today.PlanTabRoute("fixture-self", "en", com.plainstride.outbound.core.model.activity.MeasurementUnitSystem.metric,
                        model, {}, {}, {})
                }
            }
        }
        shown("Fixture easy run"); ui.onAllNodesWithText("Fixture easy run")[0].performScrollTo().performClick(); shown("Complete")
        ui.onAllNodesWithText("Undo completion").assertCountEquals(0)
        publicScreenshot("workout-detail")
        click("Complete"); publicScreenshot("workout-menu"); click("Link activity")
        ui.waitUntil(10_000) { requests.contains("/v1/activities") }
        // The cold lookup fails without opening an empty picker or changing the workout.
        ui.mainClock.advanceTimeBy(1000); ui.waitForIdle()
        ui.onAllNodesWithText("Choose an activity from the same day as this workout.", substring = true).assertCountEquals(0)
        ui.waitUntil(10_000) {
            ui.mainClock.advanceTimeBy(500)
            ui.onAllNodesWithText("Complete").fetchSemanticsNodes().firstOrNull()?.config?.contains(SemanticsProperties.Disabled) == false
        }
        publicScreenshot("workout-cold-failure")
        statuses.remove("/v1/activities")
        click("Complete"); click("Link activity"); shown("Fixture recorded run")
        publicScreenshot("workout-candidates")
        back(); shown("Complete")
        // Reopening fresh coverage does not issue a second HTTP lookup.
        val freshRequests = requestCounts["/v1/activities"] ?: 0
        click("Complete"); click("Link activity"); shown("Fixture recorded run")
        ui.mainClock.advanceTimeBy(1000); ui.waitForIdle()
        Assert.assertEquals(freshRequests, requestCounts["/v1/activities"] ?: 0)
        back(); shown("Complete")
        runBlocking { dependencies.activities().invalidateCompletionCandidate("fixture-self", "fixture-force-coverage-refresh") }
        statuses["/v1/activities"] = 503
        gatedPath = "/v1/activities"; gate = CountDownLatch(1)
        val previousRequests = requestCounts["/v1/activities"] ?: 0
        click("Complete"); click("Link activity"); shown("Fixture recorded run")
        ui.waitUntil(10_000) { (requestCounts["/v1/activities"] ?: 0) > previousRequests }
        // Cached policy-valid summaries appear while the read refresh is still held.
        publicScreenshot("workout-warm-candidates")
        gate!!.countDown()
        ui.mainClock.advanceTimeBy(1000); ui.waitForIdle()
        shown("Fixture recorded run")
        publicScreenshot("workout-warm-failure")
        statuses.remove("/v1/activities"); gatedPath = null
        back(); shown("Complete")
        click("Complete"); click("Complete without activity"); shown("Mark this workout completed?")
        publicScreenshot("workout-confirmation")
        click("Cancel"); shown("Complete")
        val completed = planning.copy(revision = 2, workouts = listOf(workout.copy(status = "completed", completionMode = "manual_unrecorded")))
        responses["/v1/planning/workouts/fixture-workout/complete"] = PlainstrideJson.encodeToString(completed)
        onFixtureRequest = { path, _ ->
            if (path == "/v1/planning/workouts/fixture-workout/complete") responses["/v1/planning/state"] = responses.getValue(path)
        }
        responses["/v1/activities"] = "{\"activities\":[],\"hasMore\":false}"
        click("Complete"); click("Complete without activity"); click("Mark completed without recording")
        shown("Completed without a recording"); shown("Link activity")
        publicScreenshot("workout-unrecorded")
        Assert.assertTrue(requests.contains("/v1/planning/workouts/fixture-workout/complete"))
        val recorded = completed.copy(revision = 3, workouts = listOf(workout.copy(status = "completed", completionMode = "manual_recorded")))
        responses["/v1/planning/workouts/fixture-workout/complete"] = PlainstrideJson.encodeToString(recorded)
        responses["/v1/activities"] = PlainstrideJson.encodeToString(com.plainstride.outbound.core.network.ActivityListResponse(listOf(candidate), false))
        click("Link activity"); shown("Fixture recorded run"); click("Fixture recorded run")
        shown("The linked activity is not available on this device yet.")
        ui.onNodeWithContentDescription("View completed activity").assertIsNotEnabled()
        ui.onAllNodesWithText("Link activity").assertCountEquals(0)
        Assert.assertTrue(requestBodies["/v1/planning/workouts/fixture-workout/complete"]!!.contains("candidate-run"))
        publicScreenshot("workout-recorded-unavailable")
        ui.onAllNodesWithText("Undo completion").assertCountEquals(0)
    }

    private class NamesakePlaces : PlannerServices {
        val california = PlannerPlace(PlannerCoordinate(33.7701, -118.1937), "Long Beach", "California, United States")
        val washington = PlannerPlace(PlannerCoordinate(46.3523, -124.0549), "Long Beach", "Washington, United States")
        var failures = 0
        var generations = 0

        override fun accountGuard(accountId: String): () -> Boolean = { accountId == "fixture-self" }
        override suspend fun search(query: String): List<PlannerPlace> {
            if (failures > 0) {
                failures--
                throw java.io.IOException("fixture place provider failed")
            }
            return listOf(california, washington).filter { it.name?.contains(query, ignoreCase = true) == true }
        }
        override suspend fun currentLocation(): PlannerPlace = california
        override suspend fun candidates(accountId: String, request: PlannerRequest, onExisting: (List<PlannerCandidate>) -> Unit): PlannerResults {
            generations++
            return PlannerResults(emptyList())
        }
        override suspend fun accept(accountId: String, candidate: PlannerCandidate) = AcceptedPlannerRoute(accountId, candidate)
        override fun event(result: String, activity: PlannerActivity, source: PlannerSource?) = Unit
    }

    @Test fun findNearNamesakePreservesQueryAndFilterAcrossCancelSelectAndClear() {
        val places = NamesakePlaces()
        val route = FindRouteSummary("fixture-route", "community", "Beach path", "running", isSaved = true)
        val path = "/v1/routes/find"
        responses[path] = PlainstrideJson.encodeToString(FindRoutesResponse(listOf(route)))
        val tokens = object : AccessTokenProvider { override suspend fun validAccessToken() = "fixture-access" }
        val dao = dependencies.database().accountCacheDao()
        val repository = FindRouteRepository(dependencies.routesApi(), tokens, dao, dependencies.routes())
        val viewModel = FindRoutesViewModel(repository, places, dependencies.analytics())
        launch()
        scenario!!.onActivity { activity -> activity.setContent {
            PlainstrideTheme {
                FindRoutesContent("fixture-self", PlannerActivity.RUNNING, MeasurementUnitSystem.metric, RouteFinderEntry.TODAY, {}, { false },
                    initialFilter = RouteFindFilter.SAVED, viewModel = viewModel)
            }
        } }
        val routeSearch = "find.routes.search"
        val nearSearch = "find.routes.near.search"
        waitForTag(routeSearch)
        ui.onNodeWithTag(routeSearch).performTextInput("beach")
        fun waitForRequest(near: FindRoutesNear?) {
            ui.waitUntil(20_000) {
                val request = requestBodies[path]?.let { PlainstrideJson.decodeFromString<FindRoutesRequest>(it) }
                request?.q == "beach" && request.savedOnly && request.near == near
            }
        }
        waitForRequest(null)
        click("Near")
        waitForTag(nearSearch)
        ui.onNodeWithTag(nearSearch).performTextInput("Long Beach")
        shown("Washington, United States")
        click("Cancel")
        waitForTag(routeSearch)
        ui.onNodeWithTag(routeSearch).assertTextContains("beach")
        Assert.assertNull(viewModel.state.value.destination)

        places.failures = 1
        click("Near")
        waitForTag(nearSearch)
        ui.onNodeWithTag(nearSearch).performTextInput("Long Beach")
        shown("Places could not be loaded. Try again.")
        publicScreenshot("find-near-retry")
        click(context.getString(com.plainstride.outbound.feature.community.R.string.planner_retry))
        shown("California, United States")
        shown("Washington, United States")
        ui.onAllNodesWithText("Long Beach").filter(
            SemanticsMatcher.expectValue(SemanticsProperties.Role, androidx.compose.ui.semantics.Role.Button),
        ).assertCountEquals(2)
        publicScreenshot("find-near-namesakes")
        click("Washington, United States")
        waitForRequest(FindRoutesNear(places.washington.coordinate.latitude, places.washington.coordinate.longitude, 10.0))
        waitForTag(routeSearch)
        shown("Washington, United States")
        ui.onNodeWithTag(routeSearch).assertTextContains("beach")
        Assert.assertEquals(RouteFindFilter.SAVED, viewModel.state.value.filter)
        Assert.assertEquals(places.washington.coordinate, viewModel.state.value.destination?.place?.coordinate)
        publicScreenshot("find-near-selected")
        ui.onNodeWithContentDescription("Clear destination").performClick()
        shown("Near")
        ui.onNodeWithTag(routeSearch).assertTextContains("beach")
        Assert.assertEquals(RouteFindFilter.SAVED, viewModel.state.value.filter)
        Assert.assertNull(viewModel.state.value.destination)
    }

    @Test fun createStartAndWaypointUseExactSelectedNamesakesWithoutTypingGeneration() {
        val places = NamesakePlaces()
        val viewModel = RoutePlannerViewModel(places)
        launch()
        scenario!!.onActivity { activity -> activity.setContent {
            PlainstrideTheme {
                RoutePlannerScreen("fixture-self", PlannerActivity.RUNNING, 5_000.0, MeasurementUnitSystem.metric,
                    onAccepted = { false }, onCancel = {}, embedded = true, mapFirst = true, viewModel = viewModel,
                    initialStart = places.california)
            }
        } }
        click("Create")
        val start = "route.planner.start.search"
        waitForTag(start)
        ui.onNodeWithTag(start).performTextInput("Long Beach")
        shown("California, United States")
        shown("Washington, United States")
        val session = viewModel.session("fixture-self", PlannerActivity.RUNNING, 5_000.0, null, mapFirst = true)
        Assert.assertEquals(places.california.coordinate, session.state.value.start?.coordinate)
        Assert.assertEquals(0, places.generations)
        ui.onNodeWithText("Washington, United States").performScrollTo().assertIsDisplayed()
        publicScreenshot("create-start-namesakes")
        click("Washington, United States")
        Assert.assertEquals(places.washington.coordinate, session.state.value.start?.coordinate)

        click("Add waypoint")
        val waypoint = "route.planner.place.search"
        waitForTag(waypoint)
        ui.onNodeWithTag(waypoint).performTextInput("Long Beach")
        shown("California, United States")
        shown("Washington, United States")
        Assert.assertTrue(session.state.value.waypoints.isEmpty())
        ui.onNodeWithText("California, United States").performScrollTo().assertIsDisplayed()
        publicScreenshot("create-waypoint-namesakes")
        click("California, United States")
        click("Done")
        Assert.assertEquals(listOf(places.california.coordinate), session.state.value.waypoints.map { it.coordinate })
        Assert.assertEquals(0, places.generations)
    }

    @Test fun findNamedRacePreviewUseKeepsWorkoutTarget() {
        publicRouteFixture(capabilityBody="""{"mapFirstRouteFinderEnabled":true}""")
        val summary=FindRouteSummary("fixture-half","race_course","Seattle Half Marathon","running",21097.5,
            race=RaceCourseMetadata(2025,"half_marathon","Seattle","fixture-revision","https://example.org/course","Fixture organizer","verified_public",true))
        val saved = FindRouteSummary("fixture-saved", "community", "Saved fixture path", "running", 5100.0, isSaved = true)
        responses["/v1/routes/find"] = PlainstrideJson.encodeToString(FindRoutesResponse.serializer(), FindRoutesResponse(listOf(summary, saved)))
        responses["/v1/routes/race-courses/fixture-half"]=PlainstrideJson.encodeToString(FindRouteSummary.serializer(),summary.copy(points=listOf(GeneratedRouteCoordinate(47.6,-122.3,22.0), GeneratedRouteCoordinate(47.64,-122.24,81.0), GeneratedRouteCoordinate(47.7,-122.2,34.0)),routeShape="point_to_point"))
        responses["/v1/routes/race-courses/fixture-half/bookmark"]="""{"ok":true}"""
        responses["/v1/routes/nearby"]="""{"routes":[]}""";responses["/v1/routes/mine"]="""{"routes":[]}"""
        var accepted:com.plainstride.outbound.feature.community.planning.AcceptedPlannerRoute?=null
        launch()
        scenario!!.onActivity { activity->activity.setContent {
            com.plainstride.outbound.core.designsystem.PlainstrideTheme {
                val point=com.plainstride.outbound.feature.community.planning.PlannerCoordinate(47.67,-122.1)
                val initial=com.plainstride.outbound.feature.community.planning.PlannerCandidate("fixture-initial",com.plainstride.outbound.feature.community.planning.PlannerSource.COMMUNITY,"Initial route",com.plainstride.outbound.feature.community.planning.PlannerActivity.RUNNING,listOf(point,point.copy(latitude=47.68)),5000.0,null,null,point)
                com.plainstride.outbound.feature.community.planning.RoutePlannerScreen("fixture-self",com.plainstride.outbound.feature.community.planning.PlannerActivity.RUNNING,5000.0,com.plainstride.outbound.core.model.activity.MeasurementUnitSystem.metric,
                    onAccepted={accepted=it; true},onCancel={},mapFirst=true,embedded=true,initialAccepted=com.plainstride.outbound.feature.community.planning.AcceptedPlannerRoute("fixture-self",initial))
            }
        } }
        shown("Find")
        // Material's dialog can expose its semantics before the opening animation brings it onscreen.
        ui.mainClock.autoAdvance = true
        click("Search routes")
        try {
            ui.waitUntil(20_000) { ui.onNodeWithTag("find.routes.search").isDisplayed() }
        } catch (error: ComposeTimeoutException) {
            publicScreenshot("find-search-sheet-not-visible")
            throw error
        }
        shown("All")
        shown("Seattle Half Marathon")
        shown("Saved fixture path")
        val emptyBody = requestBodies.getValue("/v1/routes/find")
        Assert.assertFalse(emptyBody.contains("near"))
        Assert.assertFalse(emptyBody.contains("targetDistance"))
        ui.onNodeWithTag("find.routes.search").performTextInput("Seattle half 2025")
        ui.waitUntil(20_000) { ui.mainClock.advanceTimeBy(500); requestBodies["/v1/routes/find"]?.contains("Seattle half 2025") == true }
        shown("Seattle Half Marathon")
        publicScreenshot("find-named-race-results")
        click("Seattle Half Marathon"); shown("Verified public route"); shown("Fixture organizer")
        ui.onNodeWithText("Customize").assertDoesNotExist()
        ui.onNodeWithText("Save route").assertDoesNotExist()
        ui.waitUntil(10_000) { ui.onAllNodesWithTag("route.elevation_profile").fetchSemanticsNodes().isNotEmpty() }
        ui.onNodeWithTag("route.elevation_profile").performScrollTo().assertIsDisplayed()
        val routePreviewUse = hasText("Use") and hasAnyAncestor(hasTestTag("find.routes.sheet")) and isEnabled()
        ui.waitUntil(20_000) { ui.onAllNodes(routePreviewUse).fetchSemanticsNodes().isNotEmpty() }
        publicScreenshot("find-named-race-preview")
        back()
        ui.onNodeWithTag("find.routes.search").assertIsDisplayed().assertTextContains("Seattle half 2025")
        click("Seattle Half Marathon")
        ui.waitUntil(20_000) { ui.onAllNodes(routePreviewUse).fetchSemanticsNodes().isNotEmpty() }
        ui.onNode(routePreviewUse).performScrollTo().performClick()
        ui.waitUntil(10_000) { ui.mainClock.advanceTimeBy(500); accepted != null }
        Assert.assertEquals(com.plainstride.outbound.feature.community.planning.PlannerSource.RACE_COURSE, accepted!!.candidate.source)
        Assert.assertEquals(5000.0, accepted!!.plannerTargetDistanceM!!, .01)
        Assert.assertEquals(21097.5, accepted!!.candidate.distanceM, .01)
        Assert.assertFalse(requests.contains("/v1/routes/race-courses/fixture-half/bookmark"))
        Assert.assertFalse(requests.contains("/v1/routes/generate"))
    }

    @Test fun plannedActivityRouteImportPreviewsBeforeSaveAndAttachesOnlyOnUse() {
        publicRouteFixture(capabilityBody = """{"mapFirstRouteFinderEnabled":false,"publicRoutesEnabled":false}""")
        responses["/v1/routes/find"] = """{"routes":[]}"""
        responses["/v1/routes/mine"] = """{"routes":[]}"""
        responses["/v1/routes/nearby"] = """{"routes":[]}"""
        val file = java.io.File(context.cacheDir, "activity_exports/Fixture imported trail.gpx").apply {
            parentFile!!.mkdirs()
            writeText("""<gpx><trk><trkseg><trkpt lat="47.67" lon="-122.10"><ele>20</ele></trkpt><trkpt lon="-122.11" lat="47.68"><ele>30</ele></trkpt></trkseg></trk></gpx>""")
        }
        val uri = androidx.core.content.FileProvider.getUriForFile(context, "${context.packageName}.activityphotos", file)
        val registry = object : androidx.activity.result.ActivityResultRegistry() {
            override fun <I, O> onLaunch(requestCode: Int, contract: androidx.activity.result.contract.ActivityResultContract<I, O>,
                input: I, options: androidx.core.app.ActivityOptionsCompat?) {
                Assert.assertEquals(Intent.ACTION_OPEN_DOCUMENT, contract.createIntent(context, input).action)
                dispatchResult(requestCode, android.app.Activity.RESULT_OK, Intent().setData(uri))
            }
        }
        val registryOwner = object : androidx.activity.result.ActivityResultRegistryOwner {
            override val activityResultRegistry = registry
        }
        var selected: ActivityEventRoute? = null
        val event = SocialEvent(id = "fixture-event", name = "Sunday run",
            startsAt = Instant.now().plusSeconds(86400).toString(), activityType = "running",
            group = SocialGroup("fixture-group", "Fixture Group"))
        val intent = Intent(context, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK)
            .putExtra("debug_session_effort", true)
        launchIntent = Intent(intent)
        scenario = ActivityScenario.launch(intent)
        ui.mainClock.autoAdvance = true
        scenario!!.onActivity { activity -> activity.setContent {
            com.plainstride.outbound.core.designsystem.PlainstrideTheme {
                GroupActivityComposer(close = {}, locationSelected = {}, mapOpened = {}, editingEvent = event,
                    routePicker = { request, complete, close ->
                        androidx.compose.runtime.CompositionLocalProvider(
                            androidx.activity.compose.LocalActivityResultRegistryOwner provides registryOwner,
                        ) {
                            GroupEventRoutePicker("fixture-self", request.copy(latitude = 47.67, longitude = -122.10),
                                com.plainstride.outbound.core.model.activity.MeasurementUnitSystem.metric,
                                onSelect = { route -> selected = route; complete(route) }, onCancel = close,
                            )
                        }
                    }) { _, complete -> complete(false) }
            }
        } }
        fun importCache() = runBlocking {
            dependencies.database().accountCacheDao().get("fixture-self", "routes.imported.v2", "library", "und")
        }
        ui.onNodeWithTag("group.activity.route.choose").performScrollTo().performClick()
        ui.waitUntil(20_000) { requests.contains("/v1/routes/capabilities") }
        ui.onNodeWithTag("route.planner.map").assertDoesNotExist()
        shown("Search routes")
        click("Import")
        shown("Fixture imported trail"); shown("Save route")
        Assert.assertNull(importCache())
        Assert.assertNull(selected)
        publicScreenshot("planned-route-import-preview")
        ui.onNode(hasText("Back") and hasAnyAncestor(hasTestTag("find.routes.sheet"))).performClick()
        Assert.assertNull(importCache())
        ui.onNode(hasText("Import") and hasAnyAncestor(hasTestTag("find.routes.sheet"))).performClick()
        shown("Save route"); click("Save route")
        ui.waitUntil(10_000) { importCache() != null }
        shown("Fixture imported trail")
        Assert.assertNull(selected)
        publicScreenshot("planned-route-import-saved")
        click("Fixture imported trail"); shown("Route preview"); click("Use")
        ui.waitUntil(10_000) { selected != null }
        Assert.assertEquals("Fixture imported trail", selected?.name)
        Assert.assertEquals(listOf(EventRoutePoint(47.67, -122.10, 20.0), EventRoutePoint(47.68, -122.11, 30.0)), selected?.points)
        shown("Fixture imported trail")
    }

    @Test fun sharedMapsAndGpxOverLoopPlannerPreserveSearchAndQueueOrder() {
        fixtureMapsRebuild(loop = false)
        publicRouteFixture(capabilityBody = """{"mapFirstRouteFinderEnabled":true,"publicRoutesEnabled":false}""")
        responses["/v1/routes/find"] = """{"routes":[]}"""
        responses["/v1/routes/mine"] = """{"routes":[]}"""
        InstrumentationRegistry.getInstrumentation().uiAutomation.grantRuntimePermission(context.packageName, android.Manifest.permission.ACCESS_FINE_LOCATION)
        launch(); me()
        ui.onNode(hasScrollAction() and SemanticsMatcher.keyIsDefined(SemanticsProperties.VerticalScrollAxisRange))
            .performScrollToNode(hasText("My Routes"))
        click("My Routes")
        shown("Explore routes")
        ui.onNodeWithText("Explore routes").performSemanticsAction(SemanticsActions.OnClick)
        ui.waitUntil(10_000) { ui.mainClock.advanceTimeBy(500); requests.contains("/v1/routes/capabilities") }
        waitForTag("route.planner.map")
        click("Search routes")
        waitForTag("find.routes.search")
        ui.onNodeWithTag("find.routes.search").performTextInput("Retained search")
        publicScreenshot("shared-route-finder-original")

        sendGpx("First shared route")
        waitForTag("shared.route.preview")
        shown("First shared route")
        publicScreenshot("shared-route-over-finder")
        sharedRouteButton("Close").performClick()
        ui.onNodeWithTag("find.routes.search").assertIsDisplayed().assertTextContains("Retained search")
        publicScreenshot("shared-route-finder-restored")
        Assert.assertNull(runBlocking { dependencies.database().accountCacheDao().get("fixture-self", "routes.imported.v2", "library", "und") })

        val google = "https://www.google.com/maps/dir/?api=1&origin=47.67,-122.10&destination=47.68,-122.11&travelmode=walking"
        sendMaps(google)
        shown("Rebuilt from the stops in your link. The path may differ from the original.")
        publicScreenshot("maps-share-over-loop-finder")
        sendMaps(google)
        sendGpx("Second shared route")
        shown("Test routing provider")
        sharedRouteButton("Close").performClick()
        shown("Second shared route")
        Assert.assertEquals(1, requestCounts["/v1/routes/rebuild"])
        Assert.assertNull(sharedRouteCache())
        sharedRouteButton("Save route").performClick()
        shown("Use")
        publicScreenshot("shared-route-saved")
        sharedRouteButton("Use").performClick()
        ui.waitUntil(20_000) {
            ui.mainClock.advanceTimeBy(500)
            ui.onAllNodesWithTag("shared.route.preview").fetchSemanticsNodes().isEmpty() &&
                ui.onAllNodesWithTag("find.routes.search").fetchSemanticsNodes().isEmpty() &&
                ui.onAllNodesWithText("Activity").fetchSemanticsNodes().isNotEmpty()
        }
        scenario!!.onActivity {
            val model = ViewModelProvider(it)[com.plainstride.outbound.feature.recording.RecordingViewModel::class.java]
            Assert.assertEquals(com.plainstride.outbound.feature.recording.RecordingStatus.IDLE, model.snapshot.value.status)
            Assert.assertEquals("Second shared route", model.state.value.launch.followedRoute?.name)
        }
        publicScreenshot("shared-route-workout-setup")
        back()
        ui.waitUntil(20_000) {
            ui.mainClock.advanceTimeBy(500)
            ui.onAllNodes(hasContentDescription("Start") and isSelected()).fetchSemanticsNodes().isNotEmpty()
        }
        ui.onNodeWithTag("find.routes.search").assertDoesNotExist()
    }

    @Test fun sharedGpxWaitsForInvitationAndDrainsInOrderWithoutRepeating() {
        directRunFixture()
        launch(); me()
        context.startActivity(Intent(context, MainActivity::class.java)
            .setData(Uri.parse("https://plainstride.ai/invite/activity/fixture-direct-token"))
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        shown("Join and share live map")
        sendGpx("Queued first route")
        sendGpx("Queued first route")
        sendGpx("Queued second route")
        ui.mainClock.advanceTimeBy(1000)
        ui.onNodeWithText("Join and share live map").assertIsDisplayed()
        ui.onNodeWithTag("shared.route.preview").assertDoesNotExist()
        publicScreenshot("shared-route-invitation-priority")
        click("Decline")
        shown("Queued first route")
        sharedRouteButton("Close").performClick()
        shown("Queued second route")
        publicScreenshot("shared-route-invitation-queue-settled")
        back()
        ui.waitUntil(10_000) {
            ui.mainClock.advanceTimeBy(500)
            ui.onAllNodesWithTag("shared.route.preview").fetchSemanticsNodes().isEmpty()
        }
        ui.onNodeWithContentDescription("Settings").assertIsDisplayed()
    }

    @Test fun sharedMapsColdPreviewPreservesOrderedStopsAndSavesOnlyOnTap() {
        fixtureMapsRebuild()
        context.getSharedPreferences("route_share", 0).edit().clear().commit()
        InstrumentationRegistry.getInstrumentation().uiAutomation.grantRuntimePermission(context.packageName, android.Manifest.permission.ACCESS_FINE_LOCATION)
        launch(sharedText = "Weekend route (https://www.google.com/maps/dir/?api=1&origin=47.67,-122.10&waypoints=47.68,-122.11&destination=47.67,-122.10&travelmode=driving).")
        shown("This driving route was rebuilt for walking.")
        Assert.assertEquals(RebuildRouteRequest(listOf(
            RoutePlanningRequestCoordinate(47.67, -122.10),
            RoutePlanningRequestCoordinate(47.68, -122.11),
            RoutePlanningRequestCoordinate(47.67, -122.10),
        ), "walking"), PlainstrideJson.decodeFromString<RebuildRouteRequest>(requestBodies.getValue("/v1/routes/rebuild")))
        Assert.assertTrue(authorizedRequestCounts.containsKey("Bearer fixture-access" to "/v1/routes/rebuild"))
        Assert.assertNull(sharedRouteCache())
        publicScreenshot("maps-share-preview")

        sharedRouteButton("Save route").performClick()
        shown("Use")
        shown("Share faster next time")
        publicScreenshot("maps-share-saved")
        Assert.assertNotNull(sharedRouteCache())
        sharedRouteButton("Dismiss").performScrollTo().performClick()
        ui.waitUntil(10_000) {
            ui.mainClock.advanceTimeBy(500)
            ui.onAllNodesWithText("Share faster next time").fetchSemanticsNodes().isEmpty()
        }
        sharedRouteButton("Use").performScrollTo().performClick()
        ui.waitUntil(20_000) {
            ui.mainClock.advanceTimeBy(500)
            ui.onAllNodesWithTag("shared.route.preview").fetchSemanticsNodes().isEmpty() &&
                ui.onAllNodesWithText("Activity").fetchSemanticsNodes().isNotEmpty()
        }
        scenario!!.onActivity {
            val model = ViewModelProvider(it)[com.plainstride.outbound.feature.recording.RecordingViewModel::class.java]
            Assert.assertEquals(com.plainstride.outbound.feature.recording.RecordingStatus.IDLE, model.snapshot.value.status)
            Assert.assertEquals(3, model.state.value.launch.followedRoute?.points?.size)
            Assert.assertEquals(com.plainstride.outbound.feature.recording.ActivityKind.WALKING, model.state.value.launch.activityKind)
            Assert.assertFalse(model.state.value.launch.startImmediately)
        }
        publicScreenshot("maps-share-workout-setup")
    }

    @Test fun sharedApplePlaceRequestsStartAndRetriesWithoutSavingOnClose() {
        fixtureMapsRebuild(loop = false)
        statuses["/v1/routes/rebuild"] = 503
        launch(); me()
        val text = "https://maps.apple.com/place?name=Fixture%20Park&coordinate=47.68,-122.11"
        sendMaps(text)
        shown("Start point")
        Assert.assertFalse(requests.contains("/v1/routes/rebuild"))
        publicScreenshot("maps-share-start")
        ui.onNodeWithTag("shared.route.start").performTextInput("47.67,-122.10")
        sharedRouteButton("Preview").performClick()
        shown("Route preview is temporarily unavailable. Try again.")
        publicScreenshot("maps-share-retry")
        statuses["/v1/routes/rebuild"] = 422
        sharedRouteButton("Try again").performClick()
        shown("Couldn’t build a route from here. Try a different start point.")
        ui.onNodeWithTag("shared.route.start").assertTextContains("47.67,-122.10")
        publicScreenshot("maps-share-edit-start")

        statuses["/v1/routes/rebuild"] = 200
        ui.onNodeWithTag("shared.route.start").performTextReplacement("47.66,-122.09")
        sharedRouteButton("Preview").performClick()
        shown("Save route")
        Assert.assertEquals(RebuildRouteRequest(listOf(
            RoutePlanningRequestCoordinate(47.66, -122.09), RoutePlanningRequestCoordinate(47.68, -122.11),
        ), "walking"), PlainstrideJson.decodeFromString<RebuildRouteRequest>(requestBodies.getValue("/v1/routes/rebuild")))
        sharedRouteButton("Close").performClick()
        shown("Me")
        ui.onNodeWithTag("shared.route.preview").assertDoesNotExist()
        Assert.assertNull(sharedRouteCache())
    }

    @Test fun sharedMapsRebuildAndQueuedFilesAreDiscardedAfterAccountSwitch() {
        fixtureMapsRebuild(loop = false)
        launch(); me()
        gate = CountDownLatch(1)
        gatedPath = "/v1/routes/rebuild"
        sendMaps("https://www.google.com/maps/dir/?api=1&origin=47.67,-122.10&destination=47.68,-122.11&travelmode=walking")
        waitForTag("shared.route.preview")
        ui.waitUntil(10_000) { requests.contains("/v1/routes/rebuild") }
        val queuedFile = sharedGpxUri("Old account queued file")
        lateinit var shares: SharedRouteViewModel
        scenario!!.onActivity {
            shares = ViewModelProvider(it)[SharedRouteViewModel::class.java]
            Assert.assertEquals(SharedRouteContent.Loading, shares.preview.value?.content)
            shares.receive(SharedRouteInput.Document(queuedFile, SharedRouteFileType.GPX))
        }

        responses["/v1/auth/me"] = """{"id":"fixture-new","displayName":"Fixture New","onboardingCompleted":true,"onboardingStatus":"completed"}"""
        runBlocking {
            dependencies.session().install(SessionCredentials(
                "new-fixture-access", Long.MAX_VALUE, "new-fixture-refresh", Long.MAX_VALUE,
                SessionAccount("fixture-new", true, "completed"),
            ))
        }
        gate!!.countDown()
        ui.waitUntil(20_000) {
            ui.mainClock.advanceTimeBy(500)
            shares.preview.value == null && ui.onAllNodesWithTag("shared.route.preview").fetchSemanticsNodes().isEmpty()
        }
        sendGpx("New account shared file")
        shown("New account shared file")
        Assert.assertEquals("fixture-new", shares.preview.value?.owner?.accountId)
        sharedRouteButton("Close").performClick()
        Assert.assertNull(sharedRouteCache())
        Assert.assertNull(runBlocking {
            dependencies.database().accountCacheDao().get("fixture-new", "routes.imported.v2", "library", "und")
        })
    }

    private fun sendMaps(text: String) {
        context.startActivity(Intent(Intent.ACTION_SEND).setPackage(context.packageName).setType("text/plain")
            .putExtra(Intent.EXTRA_TEXT, text).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    @Test fun sharedGeoJsonViewUsesTheFilePreviewWithoutSavingOnBack() {
        launch(); me()
        val file = java.io.File(context.cacheDir, "activity_exports/Fixture shared GeoJSON.geojson").apply {
            parentFile!!.mkdirs()
            writeText("""{"type":"LineString","coordinates":[[-122.10,47.67],[-122.11,47.68]]}""")
        }
        val uri = androidx.core.content.FileProvider.getUriForFile(context, "${context.packageName}.activityphotos", file)
        context.startActivity(Intent(Intent.ACTION_VIEW).setPackage(context.packageName).setDataAndType(uri, "application/geo+json")
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_GRANT_READ_URI_PERMISSION))
        shown("Fixture shared GeoJSON")
        shown("Save route")
        publicScreenshot("shared-geojson-preview")
        back()
        ui.waitUntil(10_000) {
            ui.mainClock.advanceTimeBy(500)
            ui.onAllNodesWithTag("shared.route.preview").fetchSemanticsNodes().isEmpty()
        }
        ui.onNodeWithContentDescription("Settings").assertIsDisplayed()
        Assert.assertNull(sharedRouteCache())
        Assert.assertFalse(requests.contains("/v1/routes/rebuild"))
    }

    private fun fixtureMapsRebuild(loop: Boolean = true) {
        val start = GeneratedRouteCoordinate(47.67, -122.10)
        val end = GeneratedRouteCoordinate(47.68, -122.11)
        responses["/v1/routes/rebuild"] = PlainstrideJson.encodeToString(RebuiltRouteResponse(
            if (loop) listOf(start, end, start) else listOf(start, end),
            if (loop) 3100.0 else 1550.0,
            "Test routing provider",
        ))
    }

    private fun sharedRouteCache() = runBlocking {
        dependencies.database().accountCacheDao().get("fixture-self", "routes.imported.v2", "library", "und")
    }

    private fun sharedRouteButton(label: String) =
        ui.onNode(hasText(label) and hasAnyAncestor(hasTestTag("shared.route.preview")))

    private fun sharedGpxUri(name: String): Uri {
        val file = java.io.File(context.cacheDir, "activity_exports/$name.gpx").apply {
            parentFile!!.mkdirs()
            writeText("""<gpx><trk><trkseg><trkpt lat="47.67" lon="-122.10"/><trkpt lat="47.68" lon="-122.11"/></trkseg></trk></gpx>""")
        }
        return androidx.core.content.FileProvider.getUriForFile(context, "${context.packageName}.activityphotos", file)
    }

    private fun sendGpx(name: String) {
        context.startActivity(Intent(Intent.ACTION_SEND).setPackage(context.packageName).setType("application/gpx+xml")
            .putExtra(Intent.EXTRA_STREAM, sharedGpxUri(name))
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_GRANT_READ_URI_PERMISSION))
    }

    @Test fun sharedFinderSocialEntryKeepsModesAndDraftActionsAboveDock() {
        publicRouteFixture(capabilityBody="""{"mapFirstRouteFinderEnabled":true,"publicRoutesEnabled":true}""")
        responses["/v1/routes/mine"] = """{"routes":[]}"""
        InstrumentationRegistry.getInstrumentation().uiAutomation.grantRuntimePermission(
            context.packageName, android.Manifest.permission.ACCESS_COARSE_LOCATION,
        )
        launch()
        ui.waitUntil(20_000) { ui.mainClock.advanceTimeBy(500); ui.onAllNodesWithContentDescription("Social").fetchSemanticsNodes().isNotEmpty() }
        ui.onNodeWithContentDescription("Social").performClick();click("Routes")
        ui.waitUntil(20_000) {
            ui.mainClock.advanceTimeBy(500)
            runCatching { ui.onAllNodesWithTag("route.planner.toolbar").fetchSemanticsNodes().isNotEmpty() }.getOrDefault(false)
        }
        click("Create");shown("Add waypoint")
        ui.onNodeWithText("Add waypoint").assertIsDisplayed()
        publicScreenshot("shared-finder-social-entry-create")
        click("Find");click("Search routes");click("Saved");shown("No saved routes yet. Create a route or import one.")
        ui.onNode(hasText("Saved") and hasAnyAncestor(hasTestTag("find.routes.sheet")) and
            SemanticsMatcher.expectValue(SemanticsProperties.Selected, true)).assertExists()
        publicScreenshot("shared-finder-social-entry-saved")
        Assert.assertFalse(requests.contains("/v1/routes/generate"))
    }

    @Test fun legacyNearDoesNotDiscardKnownSavedRouteStart() = runBlocking {
        val account = "fixture-self"
        val tokens = object : AccessTokenProvider {
            override suspend fun validAccessToken() = "saved-fixture"
        }
        val api = dependencies.routesApi()
        val database = dependencies.database()
        val dao = database.accountCacheDao()
        val community = CommunityRouteRepository(api, tokens, dao, dependencies.analytics(), context, database)
        fun finder() = FindRouteRepository(api, tokens, dao, community)

        val start = RoutePlanningRequestCoordinate(47.67, -122.10)
        val saved = FindRouteSummary("legacy-near-saved", "community", "Saved route", "running",
            start = start, isSaved = true)
        responses["/v1/routes/find"] = PlainstrideJson.encodeToString(FindRoutesResponse(listOf(saved)))
        Assert.assertEquals(listOf(saved), finder().find(account, FindRoutesRequest(savedOnly = true)).routes)

        val legacy = CommunityRoute(saved.id, saved.name, activityType = "running", distanceM = 4800.0,
            routeShape = "loop", isBookmarked = true, owner = RouteOwner("fixture-other", "Fixture owner"),
            distanceFromSearchM = 100.0)
        val near = FindRoutesRequest(near = FindRoutesNear(start.latitude, start.longitude))
        statuses["/v1/routes/find"] = 404
        responses["/v1/routes/nearby"] = PlainstrideJson.encodeToString(RoutesResponse(listOf(legacy)))
        Assert.assertEquals(saved.id, finder().find(account, near).routes.single().id)

        statuses["/v1/routes/find"] = 503
        val offline = finder().find(account, near)
        Assert.assertTrue(offline.refreshFailed)
        Assert.assertEquals(start, offline.routes.single().start)
    }

    @Test fun findSavedFallbackSurvivesOfflineReopenAndConfirmedRemoval() = runBlocking {
        val account = "fixture-self"
        val tokens = object : com.plainstride.outbound.core.network.AccessTokenProvider {
            override suspend fun validAccessToken() = "saved-fixture"
        }
        val dao = dependencies.database().accountCacheDao()
        val legacy = CommunityRouteRepository(dependencies.routesApi(), tokens, dao, dependencies.analytics(), context, dependencies.database())
        fun finder() = FindRouteRepository(dependencies.routesApi(), tokens, dao, legacy)
        val first = FindRouteSummary("fixture-bridge", "community", "Bridge return", "running", isSaved = true)
        val second = first.copy(id = "fixture-green", name = "Bridge to the green")
        val expired = CommunityRoute("fixture-bridge", "Bridge return", activityType = "running", distanceM = 5000.0,
            routeShape = "loop", isBookmarked = true, owner = RouteOwner("fixture-other", "Fixture route owner"))
        dao.upsert(AccountCacheEntity(account, "routes", RouteScope.MINE.name, "en",
            PlainstrideJson.encodeToString(RoutesResponse(listOf(expired))), null, 1L, 2L))
        val filter = FindRoutesRequest(q = "bridge", savedOnly = true)
        responses["/v1/routes/find"] = PlainstrideJson.encodeToString(FindRoutesResponse(listOf(first, second)))
        Assert.assertEquals(listOf(first, second), finder().find(account, filter).routes)
        statuses["/v1/routes/find"] = 503
        val cold = finder().find(account, filter)
        Assert.assertTrue(cold.refreshFailed)
        Assert.assertEquals(setOf(first, second), cold.routes.toSet())
        responses["/v1/routes/fixture-bridge/bookmark"] = """{"ok":true}"""
        finder().removeBookmark(account, first)
        val afterRemoval = finder().find(account, filter)
        Assert.assertTrue(afterRemoval.refreshFailed)
        Assert.assertEquals(listOf(second), afterRemoval.routes)
    }

    @Test fun savedRaceKeepsPinnedRevisionAcrossAllAndLegacyFallback() = runBlocking {
        val account = "fixture-self"
        val tokens = object : com.plainstride.outbound.core.network.AccessTokenProvider {
            override suspend fun validAccessToken() = "saved-fixture"
        }
        val dao = dependencies.database().accountCacheDao()
        val api = dependencies.routesApi()
        val community = CommunityRouteRepository(api, tokens, dao, dependencies.analytics(), context, dependencies.database())
        fun finder() = FindRouteRepository(api, tokens, dao, community)
        val pinned = FindRouteSummary("fixture-race", "race_course", "Fixture race", "running", isSaved = true,
            race = RaceCourseMetadata(2026, "marathon", "Seattle", "pinned-edition", "https://example.org/course",
                access = "verified_public", hasGeometry = true))
        val published = pinned.copy(race = pinned.race!!.copy(revisionId = "published-edition"))
        val saved = FindRoutesRequest(savedOnly = true)
        responses["/v1/routes/find"] = PlainstrideJson.encodeToString(FindRoutesResponse(listOf(pinned)))
        Assert.assertEquals(listOf(pinned), finder().find(account, saved).routes)

        responses["/v1/routes/find"] = PlainstrideJson.encodeToString(FindRoutesResponse(listOf(published)))
        Assert.assertEquals(listOf(published), finder().find(account, FindRoutesRequest()).routes)
        Assert.assertEquals(listOf(published), finder().find(account, FindRoutesRequest(raceOnly = true)).routes)
        Assert.assertEquals(listOf(pinned), finder().cachedSaved(account, saved))

        statuses["/v1/routes/find"] = 404
        responses["/v1/routes/mine"] = PlainstrideJson.encodeToString(RoutesResponse(emptyList()))
        Assert.assertEquals(listOf(pinned), finder().find(account, saved).routes)
        statuses["/v1/routes/find"] = 503
        Assert.assertEquals(listOf(pinned), finder().find(account, saved).routes)
    }

    @Test fun savedRouteReadsBindCredentialsAndRejectDepartedAccountBeforeWrites() = runBlocking {
        val captured = com.plainstride.outbound.core.network.AccountRequestContext("fixture-self",1)
        val owner = java.util.concurrent.atomic.AtomicReference(captured)
        val tokens = object : com.plainstride.outbound.core.network.AccessTokenProvider {
            override suspend fun validAccessToken(): String? = error("unscoped authentication is forbidden")
            override suspend fun validAccessToken(context: com.plainstride.outbound.core.network.AccountRequestContext): String? = if (isCurrent(context)) "saved-owner-token" else null
            override fun isCurrent(context: com.plainstride.outbound.core.network.AccountRequestContext) = owner.get() == context
        }
        val cache=dependencies.database().accountCacheDao()
        val repository=CommunityRouteRepository(dependencies.routesApi(),tokens,cache,dependencies.analytics(),context,dependencies.database())
        responses["/v1/routes/mine"]="""{"routes":[]}"""
        Assert.assertTrue(repository.savedRoutes(captured,"en").isEmpty())
        Assert.assertEquals(1,authorizedRequestCounts["Bearer saved-owner-token" to "/v1/routes/mine"])
        cache.delete("fixture-self","routes","MINE","en")
        gate=CountDownLatch(1);gatedPath="/v1/routes/mine"
        val pending=async(Dispatchers.IO) { runCatching { repository.savedRoutes(captured,"en") } }
        withTimeout(10_000) { while ((requestCounts["/v1/routes/mine"] ?: 0)<2) delay(10) }
        owner.set(com.plainstride.outbound.core.network.AccountRequestContext("other-fixture",2))
        gate!!.countDown()
        Assert.assertTrue(pending.await().exceptionOrNull() is kotlinx.coroutines.CancellationException)
        Assert.assertNull(cache.get("fixture-self","routes","MINE","en"))
        Assert.assertNull(cache.get("other-fixture","routes","MINE","en"))
        Assert.assertTrue(runCatching { repository.detail(captured,"stale") }.exceptionOrNull() is kotlinx.coroutines.CancellationException)
        Assert.assertTrue(runCatching { repository.bookmark(captured,"stale") }.exceptionOrNull() is kotlinx.coroutines.CancellationException)
        Assert.assertFalse(requests.contains("/v1/routes/stale"))
        Assert.assertFalse(requests.contains("/v1/routes/stale/bookmark"))
    }

    @Test fun sharedRouteSaveRollsBackOnAccountChangeWithoutDeletingPriorImport() = runBlocking {
        val captured = AccountRequestContext("fixture-self", 1)
        val database = dependencies.database()
        val persistentCache = database.accountCacheDao()
        var current = captured
        val tokens = object : AccessTokenProvider {
            override suspend fun validAccessToken(): String? = null
            override fun isCurrent(context: AccountRequestContext) = context == current
        }
        val accountSwitchOnWrite = object : AccountCacheDao by persistentCache {
            override suspend fun upsert(entity: AccountCacheEntity) {
                persistentCache.upsert(entity)
                current = AccountRequestContext("other-fixture", 2)
            }
        }
        val store = CommunityRouteRepository(dependencies.routesApi(), tokens, accountSwitchOnWrite, dependencies.analytics(), context, database)
        val previous = guidanceRoute("import:existing", "Previously imported route").copy(source = CommunityRouteSource.IMPORTED)
        dependencies.routes().saveImport(captured.accountId, previous)
        val before = requireNotNull(store.cachedDetail(captured.accountId, previous.id))
        val incoming = previous.copy(id = "import:incoming", name = "New shared route")
        val result = runCatching { store.saveImport(captured, incoming) }
        Assert.assertTrue(result.exceptionOrNull() is kotlinx.coroutines.CancellationException)
        Assert.assertEquals(before, store.cachedDetail(captured.accountId, previous.id))
        Assert.assertNull(store.cachedDetail(captured.accountId, incoming.id))
    }

    @Test fun mapFirstNearbyGenerateReturnAndExplicitUse() {
        publicRouteFixture(capabilityBody="""{"mapFirstRouteFinderEnabled":true,"publicRoutesEnabled":true}""")
        responses["/v1/routes/public-routes"] = responses.getValue("/v1/routes/public-routes")
            .replace("\"section\":true", "\"section\":false")
            .replace("\"distanceM\":2700", "\"distanceM\":4700,\"elevationGainM\":49")
            .replace("\"latitude\":47.67,\"longitude\":-122.10", "\"latitude\":47.67,\"longitude\":-122.10,\"altitude\":24")
            .replace("\"latitude\":47.68,\"longitude\":-122.11", "\"latitude\":47.68,\"longitude\":-122.11,\"altitude\":73")
            .replace("\"latitude\":47.69,\"longitude\":-122.12", "\"latitude\":47.71,\"longitude\":-122.12,\"altitude\":38")
        responses["/v1/routes/nearby"] = """{"routes":[]}"""
        responses["/v1/routes/mine"] = """{"routes":[]}"""
        responses["/v1/routes/generate"] = """{"candidates":[]}"""
        var accepted: com.plainstride.outbound.feature.community.planning.AcceptedPlannerRoute? = null
        val intent = Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK).putExtra("debug_session_effort",true)
        launchIntent=Intent(intent);scenario=ActivityScenario.launch(intent)
        scenario!!.onActivity { activity -> activity.setContent {
            com.plainstride.outbound.core.designsystem.PlainstrideTheme {
                val point=com.plainstride.outbound.feature.community.planning.PlannerCoordinate(47.67,-122.10)
                val initial=com.plainstride.outbound.feature.community.planning.PlannerCandidate("fixture-initial",com.plainstride.outbound.feature.community.planning.PlannerSource.COMMUNITY,"Initial route",com.plainstride.outbound.feature.community.planning.PlannerActivity.RUNNING,listOf(point,point.copy(latitude=47.68)),5000.0,null,null,point)
                com.plainstride.outbound.feature.community.planning.RoutePlannerScreen("fixture-self",com.plainstride.outbound.feature.community.planning.PlannerActivity.RUNNING,5000.0,com.plainstride.outbound.core.model.activity.MeasurementUnitSystem.metric,
                    onAccepted={accepted=it; true},onCancel={},mapFirst=true,embedded=true,initialAccepted=com.plainstride.outbound.feature.community.planning.AcceptedPlannerRoute("fixture-self",initial))
            }
        } }
        shown("Initial route")
        ui.onNodeWithText("Details").assertDoesNotExist()
        ui.onNodeWithTag("route.elevation_profile").assertDoesNotExist()
        ui.onNodeWithContentDescription("Use").assertIsDisplayed()
        ui.waitUntil(20_000) { ui.mainClock.advanceTimeBy(500); ui.onAllNodes(hasContentDescription("1 of 2")).fetchSemanticsNodes().isNotEmpty() }
        ui.onNodeWithContentDescription("Previous route").assertDoesNotExist()
        ui.onNodeWithContentDescription("Next route").assertDoesNotExist()
        val searchBeforeSwipe = ui.onNodeWithText("Search routes").fetchSemanticsNode().boundsInRoot
        ui.onNodeWithTag("route.planner.candidates").performTouchInput {
            down(center)
            moveTo(center.copy(x = center.x - width * .15f), delayMillis = 400)
        }
        ui.onNodeWithContentDescription("Use").assertDoesNotExist()
        ui.onNodeWithTag("route.planner.candidates").performTouchInput { cancel() }
        shown("Initial route")
        ui.onNodeWithContentDescription("1 of 2").assertExists()
        ui.onNodeWithTag("route.planner.candidates").performTouchInput { swipeLeft() }
        shown("Fixture Public Trail")
        Assert.assertEquals(searchBeforeSwipe, ui.onNodeWithText("Search routes").fetchSemanticsNode().boundsInRoot)
        ui.onNode(hasContentDescription("2 of 2") and hasAnyAncestor(hasTestTag("route.planner.card.1"))).assertExists()
        ui.onNodeWithContentDescription("2 of 2").assertExists()
        ui.onNodeWithTag("route.planner.candidates").performTouchInput { swipeRight() }
        shown("Initial route")
        ui.onNodeWithContentDescription("1 of 2").assertExists()
        ui.onNodeWithTag("route.planner.candidates").performTouchInput { swipeLeft() }
        shown("Fixture Public Trail")
        Assert.assertNull(accepted)
        Assert.assertFalse(requests.contains("/v1/routes/generate"))
        ui.onNodeWithText("More routes").assertDoesNotExist()
        ui.waitUntil(10_000) { ui.mainClock.advanceTimeBy(100); ui.onNodeWithTag("route.elevation_profile").isDisplayed() }
        ui.onNodeWithTag("route.map_attribution").assertIsDisplayed()
        ui.onNode(hasTestTag("route.map_attribution") and hasAnyAncestor(hasTestTag("route.planner.card.1"))).assertDoesNotExist()
        publicScreenshot("map-first-nearby")
        ui.onNodeWithContentDescription("Choose a start point").performClick()
        ui.waitUntil(20_000) {
            ui.mainClock.advanceTimeBy(100)
            ui.onNode(hasSetTextAction()).isDisplayed()
        }
        publicScreenshot("map-first-start-search")
        click("Close")
        ui.onNodeWithContentDescription("Route options").performClick();shown("Nearby radius")
        ui.onNodeWithText("10 km").assertIsSelected()
        click("15 km"); publicScreenshot("map-first-radius-draft"); click("Cancel")
        ui.onNodeWithContentDescription("Route options").performClick();shown("Nearby radius")
        ui.onNodeWithText("10 km").assertIsSelected()
        click("15 km");click("Done")
        ui.onNodeWithContentDescription("Route options").performClick();shown("Nearby radius")
        ui.onNodeWithText("15 km").assertIsSelected();click("Cancel")
        click("Create"); shown("Add waypoint")
        ui.onNode(hasSetTextAction()).performClick().performTextInput("Fixture start draft")
        publicScreenshot("map-first-keyboard")
        back();ui.onNodeWithText("Fixture start draft").assertExists()
        publicScreenshot("map-first-keyboard-dismissed")
        click("Find");click("Search routes");click("Saved");shown("No saved routes yet. Create a route or import one.")
        ui.onNode(hasText("Saved") and hasAnyAncestor(hasTestTag("find.routes.sheet")) and
            SemanticsMatcher.expectValue(SemanticsProperties.Selected, true)).assertExists()
        publicScreenshot("shared-finder-saved-empty")
        back()
        shown("Fixture Public Trail")
        ui.onNodeWithText("Customize").assertDoesNotExist()
        click("Create");shown("Add waypoint")
        Assert.assertFalse(requests.contains("/v1/routes/generate"))
        publicScreenshot("shared-finder-create-draft")
        val createMap = ui.onNodeWithTag("route.planner.map").fetchSemanticsNode().boundsInRoot
        Assert.assertTrue("Empty Create must devote most of the viewport to the map", createMap.height > ui.onRoot().fetchSemanticsNode().boundsInRoot.height * .5f)
        click("Add waypoint");shown("Choose on map")
        publicScreenshot("shared-finder-waypoint-picker")
        click("Choose on map")
        ui.waitUntil(10_000) {
            ui.mainClock.advanceTimeBy(100)
            ui.onAllNodesWithTag("route.planner.toolbar").fetchSemanticsNodes().isEmpty()
        }
        val placementMap = ui.onNodeWithTag("route.planner.map").fetchSemanticsNode().boundsInRoot
        Assert.assertEquals("Placement keeps the full-screen map", createMap, placementMap)
        ui.onNodeWithTag("route.planner.toolbar").assertDoesNotExist()
        val placementPanel = ui.onNodeWithTag("route.planner.bottom_panel").fetchSemanticsNode().boundsInRoot
        Assert.assertTrue("Placement leaves most of the map unobscured", placementPanel.top - placementMap.top > placementMap.height * .5f)
        ui.onNode(hasSetTextAction()).assertDoesNotExist()
        ui.onNodeWithContentDescription("Route options").assertDoesNotExist()
        publicScreenshot("shared-finder-map-placement")
        click("Cancel");shown("Add waypoint")
        Assert.assertFalse(requests.contains("/v1/routes/generate"))
        Assert.assertNull(accepted)
        publicScreenshot("shared-finder-placement-cancelled")
        click("Find");shown("Fixture Public Trail")
        click("Create");shown("Add waypoint")
        Assert.assertFalse(requests.contains("/v1/routes/generate"))
        gate=CountDownLatch(1);gatedPath="/v1/routes/generate"
        click("Generate")
        ui.waitUntil(10_000) { ui.mainClock.advanceTimeBy(500); requests.contains("/v1/routes/generate") }
        ui.onNodeWithContentDescription("Use").assertDoesNotExist()
        publicScreenshot("map-first-generated-pending")
        gate!!.countDown()
        shown("No matching loops found. Try another start or distance.")
        publicScreenshot("map-first-generated-empty")
        responses["/v1/routes/generate"] = """{"candidates":[{
            "id":"fixture-loop","name":"Fixture Hill Loop","distanceM":5220,"elevationGainM":58,
            "attribution":"© openrouteservice by HeiGIT | © OpenStreetMap contributors",
            "requestedStart":{"latitude":47.67,"longitude":-122.10},
            "snappedStart":{"latitude":47.67,"longitude":-122.10},
            "points":[{"latitude":47.67,"longitude":-122.10,"altitude":20},
                      {"latitude":47.68,"longitude":-122.10,"altitude":45},
                      {"latitude":47.68,"longitude":-122.12,"altitude":78},
                      {"latitude":47.67,"longitude":-122.12,"altitude":43},
                      {"latitude":47.67,"longitude":-122.10,"altitude":20}]}]}"""
        click("Generate")
        shown("Loop 1")
        ui.waitUntil(10_000) { ui.mainClock.advanceTimeBy(100); ui.onNodeWithTag("route.elevation_profile").isDisplayed() }
        val saveRoute = ui.onNodeWithContentDescription("Save route")
        saveRoute.assertIsDisplayed().assertIsEnabled()
        ui.onNodeWithText("Save route").assertDoesNotExist()
        ui.onNodeWithContentDescription("Use").assertIsDisplayed().assertIsEnabled()
        ui.onNodeWithTag("route.map_attribution").assertIsDisplayed()
        publicScreenshot("map-first-generated-elevation")
        saveRoute.performClick()
        ui.waitUntil(10_000) { ui.mainClock.advanceTimeBy(100); !saveRoute.isDisplayed() }
        ui.onNodeWithContentDescription("Use").assertIsEnabled()
        Assert.assertNull(accepted)
        click("Find");shown("Fixture Public Trail")
        ui.onNodeWithContentDescription("Use").performClick()
        ui.waitUntil(10_000) { ui.mainClock.advanceTimeBy(500); accepted!=null }
        Assert.assertEquals("Fixture Public Trail",accepted!!.candidate.name)
        Assert.assertEquals(3,accepted!!.candidate.points.size)
        Assert.assertEquals(5000.0,accepted!!.plannerTargetDistanceM!!,.01)
    }

    @Test fun publicRoutesDisabledAndMissingCapabilityHideEntryAndDoNotFetch() {
        publicRouteFixture(capabilityBody="{}")
        launchPublicLibrary()
        ui.waitUntil(10_000) { ui.mainClock.advanceTimeBy(500); requests.contains("/v1/routes/capabilities") }
        ui.mainClock.advanceTimeBy(1000); ui.waitForIdle()
        ui.onNodeWithText("Public routes").assertDoesNotExist()
        Assert.assertFalse(requests.contains("/v1/routes/public-routes"))
        publicScreenshot("off")
    }
    @Test fun publicRoutesExplicitlyDisabledDoesNotFetch() {
        publicRouteFixture(enabled=false)
        launchPublicLibrary()
        ui.waitUntil(10_000) { ui.mainClock.advanceTimeBy(500); requests.contains("/v1/routes/capabilities") }
        ui.mainClock.advanceTimeBy(1000); ui.waitForIdle()
        ui.onNodeWithText("Public routes").assertDoesNotExist()
        Assert.assertFalse(requests.contains("/v1/routes/public-routes"))
    }
    @Test fun publicRoutesPreviewCancelAndExplicitUseKeepGenerationSeparate() {
        publicRouteFixture()
        var selected: CommunityRoute? = null
        launchPublicLibrary { route,_ -> selected=route }
        click("Public routes"); shown("Section of Fixture Public Trail")
        publicScreenshot("list")
        click("Section of Fixture Public Trail"); shown("Use This Route")
        Assert.assertNull(selected)
        publicScreenshot("preview")
        back(); shown("Section of Fixture Public Trail")
        back(); shown("Find routes near me")
        Assert.assertNull(selected)
        click("Public routes"); click("Section of Fixture Public Trail"); click("Use This Route")
        ui.waitUntil(10_000) { ui.mainClock.advanceTimeBy(500); selected!=null }
        Assert.assertEquals("generated:fixture-public",selected!!.id)
        Assert.assertEquals(3,selected!!.guidancePoints().size)
        Assert.assertFalse(requests.contains("/v1/routes/generate"))
        Assert.assertFalse(requests.contains("/v1/routes/nearby-trails"))
        Assert.assertFalse(requests.contains("/v1/routes/assess"))
    }
    @Test fun publicRoutesCoverageFailureAndServerDisableAreDistinct() {
        publicRouteFixture()
        responses["/v1/routes/public-routes"]="""{"coverage":"unavailable","trails":[]}"""
        launchPublicLibrary(); click("Public routes"); shown("Public routes aren’t available in this area yet.")
        publicScreenshot("coverage")
        back()
        statuses["/v1/routes/public-routes"]=503
        click("Public routes"); shown("Public routes couldn’t load. Try again.")
        publicScreenshot("failure")
        statuses["/v1/routes/public-routes"]=404
        click("Try Again")
        ui.waitUntil(10_000) { ui.mainClock.advanceTimeBy(500); ui.onAllNodesWithText("Public routes").fetchSemanticsNodes().isEmpty() }
        shown("Find routes near me")
    }

    @Test fun pausedPlanBadgeFreesTodayAndKeepsPlanNavigation() = planStatusFixture(true)
    @Test fun restDayBadgeFreesTodayAndKeepsPlanNavigation() = planStatusFixture(false)

    private fun planStatusFixture(paused: Boolean) {
        val now = Instant.now()
        val date = java.time.LocalDate.now(java.time.ZoneOffset.UTC).toString()
        val planning = com.plainstride.outbound.core.model.PlanningState(
            goal = com.plainstride.outbound.core.model.TrainingGoal("fixture-goal", "consistency", listOf(com.plainstride.outbound.core.model.Modality.run),
                constraints = com.plainstride.outbound.core.model.PlanGoalConstraints(com.plainstride.outbound.core.model.PlanAvailability(paused, date))),
            plan = com.plainstride.outbound.core.model.TrainingPlan("fixture-status-plan", "base", "template"),
            workouts = emptyList(), planningStatus = com.plainstride.outbound.core.model.PlanningStatus.stable)
        val suggestion = com.plainstride.outbound.core.model.ActivitySuggestionEnvelope(
            "restRecommended", "plan", "planned", guideLine = "Fixture rest", planningStatus = com.plainstride.outbound.core.model.PlanningStatus.stable,
            generatedAt = now.minusSeconds(30).toString(), validForDate = date, validUntil = now.plusSeconds(3600).toString(),
            planContext = com.plainstride.outbound.core.model.SuggestionPlanContext("fixture-status-plan"),
            activityWatermark = com.plainstride.outbound.core.model.ActivityWatermark(),
            decision = com.plainstride.outbound.core.model.SuggestionDecision("v1", listOf(if (paused) "plan_paused" else "scheduled_rest_day"), emptyList()))
        responses["/v1/planning/state"] = PlainstrideJson.encodeToString(planning)
        responses["/v1/planning/activity-suggestion"] = PlainstrideJson.encodeToString(suggestion)
        launch()
        val label = if (paused) "Plan, paused" else "Plan, rest day"
        ui.waitUntil(20_000) { ui.mainClock.advanceTimeBy(500); ui.onAllNodesWithContentDescription(label).fetchSemanticsNodes().size == 1 }
        ui.onAllNodesWithText("Your plan is paused.", substring = true).assertCountEquals(0)
        ui.onAllNodesWithText("Rest day", substring = false).assertCountEquals(0)
        publicScreenshot(if (paused) "paused-today" else "rest-today")
        ui.onNodeWithContentDescription(label).performClick()
        shown("Adjust")
        publicScreenshot(if (paused) "paused-plan" else "rest-plan")
        ui.onNodeWithContentDescription("Today").performClick()
        ui.onNodeWithContentDescription(label).assertExists()
    }

    @Test fun todaySportTipAnchorsWithoutMovingGoal() {
        val storage = context.getSharedPreferences("today_sport_selector_tip_v1", 0)
        val original = storage.all.toMap()
        val launchStores = listOf("guest", "fixture-self").map { context.getSharedPreferences("activity_launch_setup_v1_$it", 0) }
        val oldSports = launchStores.map { it.getString("lastSport", null) }
        try {
            storage.edit().clear().commit()
            launchStores.forEach { it.edit().putString("lastSport", "RUN").commit() }
            val obscured = androidx.compose.runtime.mutableStateOf(true)
            val intent = Intent(context, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK)
                .putExtra("debug_session_effort", true)
            scenario = ActivityScenario.launch(intent)
            scenario!!.onActivity { activity -> activity.setContent {
                com.plainstride.outbound.core.designsystem.PlainstrideTheme {
                    com.plainstride.outbound.feature.today.TodayScreen(
                        state = com.plainstride.outbound.feature.today.TodayUiState(),
                        weather = null, onRefresh = {}, onStart = { _, _, _ -> },
                        onStartFreestyle = {}, onReturnToSession = {}, onSetUpPlan = {}, onBuildPlan = {},
                        onSubmitConstraint = { _, _, _, _ -> }, onDecideAdjustment = { _, _ -> },
                        externalRailObscured = obscured.value,
                    )
                }
            } }
            waitForTag("today.sport.selector")
            val goal = ui.onNodeWithTag("today.goal.pill").fetchSemanticsNode().boundsInRoot
            ui.runOnIdle { obscured.value = false }
            waitForTag("activity.sport.tip")
            fun assertAnchoredTip() {
                val tip = ui.onNodeWithTag("activity.sport.tip").fetchSemanticsNode()
                val selector = ui.onNodeWithTag("today.sport.selector").fetchSemanticsNode()
                // Popup and dock use different windows, so compare absolute coordinates.
                Assert.assertEquals(
                    selector.positionOnScreen.x + selector.size.width / 2f,
                    tip.positionOnScreen.x + tip.size.width / 2f,
                    2f,
                )
                Assert.assertTrue(tip.positionOnScreen.y + tip.size.height < selector.positionOnScreen.y)
            }
            assertAnchoredTip()
            Assert.assertEquals(goal, ui.onNodeWithTag("today.goal.pill").fetchSemanticsNode().boundsInRoot)
            publicScreenshot("sport-tip")
            ui.onNodeWithContentDescription("Run").performTouchInput { click() }
            shown("Walk")
            ui.onNodeWithTag("activity.sport.tip").assertDoesNotExist()
            click("Walk")
            ui.mainClock.advanceTimeBy(500)
            ui.onNodeWithText("Walk").assertDoesNotExist()
            ui.onNode(hasContentDescription("Walk") and hasAnyAncestor(hasTestTag("today.sport.selector"))).assertExists()
            Assert.assertEquals(1, storage.getInt("presentations", 0))
            ui.runOnIdle { obscured.value = true }
            ui.runOnIdle { obscured.value = false }
            ui.mainClock.advanceTimeBy(2_000)
            ui.onNodeWithTag("activity.sport.tip").assertDoesNotExist()
        } finally {
            scenario?.close(); scenario = null
            storage.edit().clear().apply {
                original.forEach { (key, value) -> when (value) {
                    is String -> putString(key, value)
                    is Int -> putInt(key, value)
                } }
            }.commit()
            launchStores.zip(oldSports).forEach { (prefs, oldSport) ->
                prefs.edit().apply { if (oldSport == null) remove("lastSport") else putString("lastSport", oldSport) }.commit()
            }
        }
    }

    @Test fun todayRailStaysVisibleAcrossDockPopups() {
        val preferenceNames = listOf("today_action_rail_v1_fixture-self",
            "activity_launch_setup_v1_fixture-self", "activity_launch_setup_v1_guest")
        val originals = preferenceNames.associateWith { context.getSharedPreferences(it, 0).all.toMap() }
        try {
            preferenceNames.forEach { name -> context.getSharedPreferences(name, 0).edit().clear()
                .putString("lastSport", "RUN").putBoolean("expanded", true).commit() }
            // Release the existing startup draw gate, then render the real Today
            // screen without unrelated startup/network completion requirements.
            val intent = Intent(context, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK)
                .putExtra("debug_session_effort", true)
            launchIntent = Intent(intent)
            scenario = ActivityScenario.launch(intent)
            scenario!!.onActivity { activity -> activity.setContent {
                com.plainstride.outbound.core.designsystem.PlainstrideTheme {
                    val selectedShoe = androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf("fixture-shoe-a") }
                    com.plainstride.outbound.feature.today.TodayScreen(
                        state = com.plainstride.outbound.feature.today.TodayUiState(),
                        shoes = listOf(
                            com.plainstride.outbound.feature.today.TodayShoeOption("fixture-shoe-a", "Daily trainers"),
                            com.plainstride.outbound.feature.today.TodayShoeOption("fixture-shoe-b", "Race shoes"),
                        ),
                        selectedShoeId = selectedShoe.value,
                        onSelectShoe = { selectedShoe.value = it.id },
                        weather = null, onRefresh = {}, onStart = { _, _, _ -> },
                        onStartFreestyle = {}, onReturnToSession = {}, onSetUpPlan = {}, onBuildPlan = {},
                        onSubmitConstraint = { _, _, _, _ -> }, onDecideAdjustment = { _, _ -> },
                        railAccountId = "fixture-self",
                    )
                }
            } }
            waitForTag("today.action_rail.photo")
            val photo = ui.onNodeWithTag("today.action_rail.photo")
            val toggle = ui.onNodeWithTag("today.action_rail.toggle")
            val initialBounds = photo.fetchSemanticsNode().boundsInRoot
            fun assertRail() {
                photo.assertIsDisplayed()
                toggle.assertIsDisplayed()
                Assert.assertEquals(initialBounds, photo.fetchSemanticsNode().boundsInRoot)
            }
            ui.onNodeWithContentDescription("Run").performClick()
            shown("Walk")
            assertRail()
            publicScreenshot("rail-activity-popup")
            back()
            assertRail()
            ui.onNodeWithContentDescription("More setup options").performClick()
            shown("Outdoor")
            assertRail()
            publicScreenshot("rail-more-popup")
            ui.mainClock.autoAdvance = true
            click("Outdoor")
            shown("Back")
            ui.onNodeWithText("Outdoor").assertIsSelected()
            ui.onNodeWithText("Indoor").assertIsNotSelected()
            publicScreenshot("more-environment")
            click("Back")
            shown("Shoes")
            shown("Outdoor")
            click("Outdoor")
            click("Indoor")
            shown("Shoes")
            shown("Indoor")
            click("Indoor")
            shown("Back")
            ui.onNodeWithText("Indoor").assertIsSelected()
            click("Indoor") // Selecting the current value also returns to root.
            shown("Shoes")
            click("Shoes")
            shown("Back")
            ui.onNodeWithText("Daily trainers").assertIsSelected()
            publicScreenshot("more-shoes")
            click("Race shoes")
            shown("Shoes")
            shown("Race shoes")
            publicScreenshot("more-root-updated")
            click("Shoes")
            shown("Back")
            ui.onNodeWithText("Race shoes").assertIsSelected()
            click("Race shoes")
            shown("Shoes")
            click("Shoes")
            click("Back")
            shown("Race shoes")
            click("Indoor")
            back() // Native dismissal closes the popup and reopening resets root.
            ui.onNodeWithContentDescription("More setup options").performClick()
            shown("Shoes")
            ui.onNodeWithText("Back").assertDoesNotExist()
            click("Indoor")
            val touchTime = android.os.SystemClock.uptimeMillis()
            listOf(android.view.MotionEvent.ACTION_DOWN, android.view.MotionEvent.ACTION_UP).forEach { action ->
                val touch = android.view.MotionEvent.obtain(touchTime, touchTime, action, 10f, 500f, 0)
                InstrumentationRegistry.getInstrumentation().sendPointerSync(touch)
                touch.recycle()
            }
            ui.mainClock.advanceTimeBy(500)
            ui.onNodeWithText("Back").assertDoesNotExist()
            ui.onNodeWithContentDescription("More setup options").performClick()
            shown("Shoes")
            ui.onNodeWithText("Back").assertDoesNotExist()
            back()
            assertRail()
            ui.onNodeWithContentDescription("Run").performClick()
            click("Walk")
            ui.mainClock.advanceTimeBy(500) // Recompose the dock for the new sport before opening More.
            ui.onNodeWithContentDescription("Walk").assertIsDisplayed()
            ui.onNodeWithContentDescription("More setup options").performClick()
            shown("Shoes")
            ui.onNodeWithText("Back").assertDoesNotExist()
            publicScreenshot("more-walk-direct-before")
            click("Indoor") // Walk keeps the existing immediate toggle/dismiss action.
            ui.waitUntil(5_000) {
                ui.mainClock.advanceTimeBy(100)
                ui.onAllNodesWithText("Shoes").fetchSemanticsNodes().isEmpty()
            }
            publicScreenshot("more-walk-direct-after")
            ui.onNodeWithContentDescription("More setup options").performClick()
            shown("Outdoor")
            back()
            ui.mainClock.autoAdvance = false
            assertRail()
            toggle.performClick()
            ui.mainClock.advanceTimeBy(500)
            photo.assertDoesNotExist()
            toggle.performClick()
            ui.mainClock.advanceTimeBy(500)
            photo.assertIsDisplayed()
            publicScreenshot("rail-returned-expanded")
        } finally {
            scenario?.close()
            scenario = null
            originals.forEach { (name, values) ->
                val editor = context.getSharedPreferences(name, 0).edit().clear()
                values.forEach { (key, value) -> when (value) {
                    is String -> editor.putString(key, value)
                    is Boolean -> editor.putBoolean(key, value)
                    is Int -> editor.putInt(key, value)
                    is Long -> editor.putLong(key, value)
                    is Float -> editor.putFloat(key, value)
                    is Set<*> -> editor.putStringSet(key, value.filterIsInstance<String>().toSet())
                } }
                editor.commit()
            }
        }
    }

    @Test fun companionLauncherIsOneControlAndPreviewOpensRealDestination() {
        responses["/v1/social/notifications"] = companionInboxFixture
        launch(); waitForTag("fox-companion-launcher")
        Assert.assertEquals(1, ui.onAllNodesWithTag("fox-companion-launcher").fetchSemanticsNodes().size)
        waitForTag("fox-companion-envelope")
        waitForTag("fox-companion-preview")
        // The actionable connection request outranks the newer-than-nothing cheer.
        ui.onNodeWithTag("fox-companion-preview-open").assertTextContains("Fixture Contact wants to connect.")
        Assert.assertEquals(1, ui.onAllNodesWithTag("fox-companion-launcher").fetchSemanticsNodes().size)
        ui.onNodeWithTag("fox-companion-preview-open").performClick()
        shown("Connections")
        // The shell intentionally renders the dock only on exact primary routes, so a
        // detail destination has no launcher; it returns with the caller.
        Assert.assertTrue(ui.onAllNodesWithTag("fox-companion-launcher").fetchSemanticsNodes().isEmpty())
        back(); waitForTag("fox-companion-launcher")
    }

    @Test fun companionEnvelopeOpensExistingInbox() {
        responses["/v1/social/notifications"] = companionInboxFixture
        launch(); waitForTag("fox-companion-envelope")
        ui.onNodeWithTag("fox-companion-envelope").performClick()
        ui.waitUntil(20_000) { ui.mainClock.advanceTimeBy(500); ui.onAllNodesWithText("Fixture Contact wants to connect.", substring = false).fetchSemanticsNodes().isNotEmpty() }
    }

    @Test fun dismissedCompanionPreviewStaysDismissedAfterRecreate() {
        responses["/v1/social/notifications"] = companionInboxFixture
        launch(); waitForTag("fox-companion-preview")
        ui.onNodeWithTag("fox-companion-preview-dismiss").performClick()
        ui.waitUntil(10_000) { ui.mainClock.advanceTimeBy(500); ui.onAllNodesWithTag("fox-companion-preview").fetchSemanticsNodes().isEmpty() }
        scenario!!.recreate()
        waitForTag("fox-companion-launcher")
        ui.mainClock.advanceTimeBy(5_000); ui.waitForIdle()
        Assert.assertTrue(
            "A dismissed preview must not replay after process recreation",
            ui.onAllNodesWithTag("fox-companion-preview").fetchSemanticsNodes().isEmpty(),
        )
        // The durable inbox item and its separate envelope control remain reachable.
        waitForTag("fox-companion-envelope")
    }

    @Test fun meConnectionsBackKeepsTabsResponsive() {
        launch(); me(); click("All"); shown("Connections")
        back(); shown("Roster")
        ui.onNodeWithContentDescription("Social").performClick(); shown("Feed")
        me(); click("All"); shown("Connections")
        click("Done"); shown("Roster")
    }

    @Test fun shellNavigationRejectsStaleEntriesAndRepairsMissingRoot() {
        ui.mainClock.autoAdvance = true
        val intent = Intent(context, MainActivity::class.java).putExtra("debug_session_effort", true)
        launchIntent = Intent(intent)
        scenario = ActivityScenario.launch(intent)
        lateinit var controller: androidx.navigation.NavHostController
        scenario!!.onActivity { activity -> activity.setContent {
            controller = rememberNavController()
            NavHost(controller, startDestination = APP_SHELL_ROUTE) {
                composable(APP_SHELL_ROUTE) { }
                composable("assistant") { }
                composable("recording") { }
                composable("picker") { }
            }
        } }
        ui.waitForIdle()
        ui.runOnIdle {
            controller.navigate("picker")
            val oldPicker = controller.currentBackStackEntry!!
            Assert.assertTrue(controller.popAppDetail(oldPicker))
            Assert.assertFalse(controller.popAppDetail(oldPicker))
            Assert.assertFalse(controller.popAppDetail(controller.currentBackStackEntry!!))
            controller.navigate("picker")
            Assert.assertFalse(controller.popAppDetail(oldPicker))
            Assert.assertEquals("picker", controller.currentDestination?.route)
            val newerPicker = controller.currentBackStackEntry!!
            Assert.assertFalse(controller.replaceAppDetail(oldPicker, "assistant"))
            Assert.assertSame(newerPicker, controller.currentBackStackEntry)
            Assert.assertTrue(controller.replaceAppDetail(newerPicker, "assistant"))
            Assert.assertEquals("assistant", controller.currentDestination?.route)
            controller.returnToAppShell()
            // Reproduce the pre-fix blank graph, then exercise explicit tab repair.
            controller.popBackStack()
            Assert.assertNull(controller.currentDestination)
            controller.returnToAppShell()
            Assert.assertEquals(APP_SHELL_ROUTE, controller.currentDestination?.route)
            // An orphaned restored destination must gain a shell before a page
            // that reads the shell-scoped Today model can be composed.
            controller.navigate("picker") { popUpTo(APP_SHELL_ROUTE) { inclusive = true } }
            controller.navigateWithAppShell("assistant")
            Assert.assertNotNull(controller.getBackStackEntry(APP_SHELL_ROUTE))
            Assert.assertEquals("assistant", controller.currentDestination?.route)
            controller.popAppDetail(controller.currentBackStackEntry!!)
            controller.popBackStack()
            controller.navigateWithAppShell("recording")
            Assert.assertNotNull(controller.getBackStackEntry(APP_SHELL_ROUTE))
            Assert.assertEquals("recording", controller.currentDestination?.route)
            controller.returnToAppShell()
            Assert.assertNull(controller.previousBackStackEntry)
        }
    }

    @Test fun syntheticActiveSessionAllowsCompanionAndExplicitReturnWithoutDuplicateRecording() {
        ui.mainClock.autoAdvance = true
        val intent = Intent(context, MainActivity::class.java).putExtra("debug_session_effort", true)
        launchIntent = Intent(intent)
        scenario = ActivityScenario.launch(intent)
        lateinit var controller: androidx.navigation.NavHostController
        val active = androidx.compose.runtime.mutableStateOf<String?>(null)
        val currentAccount = androidx.compose.runtime.mutableStateOf("fixture-self")
        scenario!!.onActivity { activity -> activity.setContent {
            controller = rememberNavController()
            RecoverRecordingSession(controller, currentAccount.value, active.value, false) {}
            NavHost(controller, startDestination = APP_SHELL_ROUTE) {
                composable(APP_SHELL_ROUTE) { androidx.compose.material3.Text("Synthetic shell") }
                composable("assistant") { androidx.compose.material3.Text("Synthetic Companion") }
                composable("recording") { androidx.compose.material3.Text("Synthetic recording") }
            }
        } }
        ui.waitForIdle()
        ui.runOnIdle { active.value = "fixture-self" }
        ui.waitForIdle()
        ui.runOnIdle {
            Assert.assertEquals("recording", controller.currentDestination?.route)
            controller.navigateWithAppShell("assistant")
        }
        ui.waitForIdle()
        ui.onNodeWithText("Synthetic Companion").assertIsDisplayed()
        ui.runOnIdle {
            Assert.assertEquals("assistant", controller.currentDestination?.route)
            Assert.assertTrue(controller.popAppDetail(controller.currentBackStackEntry!!))
            Assert.assertEquals("recording", controller.currentDestination?.route)
            Assert.assertEquals(APP_SHELL_ROUTE, controller.previousBackStackEntry?.destination?.route)
            controller.returnToAppShell()
        }
        ui.waitForIdle()
        ui.runOnIdle {
            Assert.assertEquals(APP_SHELL_ROUTE, controller.currentDestination?.route)
            currentAccount.value = "fixture-other"
        }
        ui.waitForIdle()
        ui.runOnIdle {
            Assert.assertEquals(APP_SHELL_ROUTE, controller.currentDestination?.route)
            var denied = false
            val foreign = com.plainstride.outbound.feature.recording.RecordingSnapshot(
                sessionId = "fixture-foreign", accountId = "fixture-self",
                status = com.plainstride.outbound.feature.recording.RecordingStatus.PAUSED)
            if (controller.allowRecordingAccount(currentAccount.value, foreign, "fixture-self") { denied = true }) {
                controller.navigateWithAppShell("recording")
            }
            Assert.assertTrue(denied)
            Assert.assertEquals(APP_SHELL_ROUTE, controller.currentDestination?.route)
            controller.navigateWithAppShell("recording")
            Assert.assertFalse(controller.allowRecordingAccount(currentAccount.value, foreign, "fixture-self") {})
            Assert.assertEquals(APP_SHELL_ROUTE, controller.currentDestination?.route)
            Assert.assertNull(controller.previousBackStackEntry)
        }
    }

    @Test fun freshPendingOwnerRestoresLargeCyclingRouteAndExactPlannedPrescriptionWithBoundedSavedState() = runBlocking {
        val suggestion = com.plainstride.outbound.core.model.ActivitySuggestion(
            "fixture-prescription", "Fixture prescribed ride", com.plainstride.outbound.core.model.Modality.bike,
            com.plainstride.outbound.core.model.TrainingStimulus.easyAerobic, 45, effortLabel = "Easy",
            intensityModel = "easy", why = "Fixture", steps = listOf("Ride easy"), startLabel = "Start",
            plannedWorkoutId = "fixture-planned", optional = false,
        )
        val route = com.plainstride.outbound.feature.recording.FollowedRouteConfiguration(
            "fixture-large-route", "Fixture route", com.plainstride.outbound.feature.recording.FollowedRouteSource.GENERATED,
            reverse = true, points = List(40_000) { index ->
                com.plainstride.outbound.feature.recording.RecordingRoutePoint(47.0 + index / 1_000_000.0, -122.0, 15.0)
            },
        )
        val launch = com.plainstride.outbound.feature.recording.RecordingLaunchConfiguration(
            activityKind = com.plainstride.outbound.feature.recording.ActivityKind.CYCLING,
            entrySource = "today_planned", plannedWorkoutId = suggestion.plannedWorkoutId,
            goal = com.plainstride.outbound.feature.recording.RecordingGoal(
                com.plainstride.outbound.feature.recording.RecordingGoalType.TIME, targetDurationSeconds = 2700),
            followedRoute = route, indoor = false, startImmediately = false,
        )
        val saved = androidx.lifecycle.SavedStateHandle()
        val store = androidx.lifecycle.ViewModelStore()
        fun owner(modelStore: androidx.lifecycle.ViewModelStore, handle: androidx.lifecycle.SavedStateHandle): PendingRecordingLaunchViewModel =
            ViewModelProvider(modelStore, object : androidx.lifecycle.ViewModelProvider.Factory {
                override fun <T : androidx.lifecycle.ViewModel> create(modelClass: Class<T>): T {
                    @Suppress("UNCHECKED_CAST")
                    return PendingRecordingLaunchViewModel(context, handle) as T
                }
            })[PendingRecordingLaunchViewModel::class.java]
        kotlinx.coroutines.withContext(Dispatchers.Main) {
            val original = owner(store, saved)
            original.load("fixture-self")
            Assert.assertTrue(original.prepare(PendingRecordingLaunch("fixture-self", launch, suggestion, true)))
            val identity = saved.get<String>(PendingRecordingLaunchViewModel.KEY)!!
            val bundle = android.os.Bundle().apply { putString(PendingRecordingLaunchViewModel.KEY, identity) }
            val parcel = android.os.Parcel.obtain()
            bundle.writeToParcel(parcel, 0)
            Assert.assertTrue("Saved state must not contain route geometry", parcel.dataSize() < 512)
            parcel.recycle()
            store.clear()
            val freshStore = androidx.lifecycle.ViewModelStore()
            val restored = owner(freshStore, androidx.lifecycle.SavedStateHandle(mapOf(PendingRecordingLaunchViewModel.KEY to identity)))
            // Force cancellation at the initial IO boundary, then retry the same
            // owner. A cancelled read must never cache a false empty result.
            val interruptedRead = async(start = kotlinx.coroutines.CoroutineStart.UNDISPATCHED) { restored.load("fixture-self") }
            interruptedRead.cancelAndJoin()
            val recovered = restored.load("fixture-self")!!
            Assert.assertEquals(launch, recovered.launch)
            Assert.assertEquals(suggestion, recovered.expectedSuggestion)
            Assert.assertNotEquals(suggestion.copy(durationMinutes = 30), recovered.expectedSuggestion)
            Assert.assertEquals("today_planned", restored.takeWorkoutStartSource())
            Assert.assertNull(restored.takeWorkoutStartSource())
            val wrongAccountStore = androidx.lifecycle.ViewModelStore()
            val wrongAccount = owner(wrongAccountStore, androidx.lifecycle.SavedStateHandle(mapOf(PendingRecordingLaunchViewModel.KEY to identity)))
            Assert.assertNull(wrongAccount.load("fixture-other"))
            Assert.assertNull(wrongAccount.pending)
            wrongAccount.clearPending()
            freshStore.clear(); wrongAccountStore.clear()
        }
    }

    @Test fun obsoletePreparationCannotReplaceCurrentSnapshotAfterDiskWrite() = runBlocking {
        kotlinx.coroutines.withContext(Dispatchers.Main) {
            val handle = androidx.lifecycle.SavedStateHandle()
            val owner = PendingRecordingLaunchViewModel(context, handle)
            val current = PendingRecordingLaunch("fixture-self", com.plainstride.outbound.feature.recording.RecordingLaunchConfiguration(
                activityKind = com.plainstride.outbound.feature.recording.ActivityKind.CYCLING, entrySource = "assistant"))
            owner.load("fixture-self")
            Assert.assertTrue(owner.prepare(current))
            val identity = handle.get<String>(PendingRecordingLaunchViewModel.KEY)
            var checks = 0
            Assert.assertFalse(owner.prepare(current.copy(launch = current.launch.copy(title = "Obsolete"))) { ++checks == 1 })
            Assert.assertEquals(current, owner.pending)
            Assert.assertEquals(identity, handle.get<String>(PendingRecordingLaunchViewModel.KEY))
            val fresh = PendingRecordingLaunchViewModel(context, androidx.lifecycle.SavedStateHandle(mapOf(PendingRecordingLaunchViewModel.KEY to identity)))
            Assert.assertEquals(current, fresh.load("fixture-self"))
            fresh.clearPending()
        }
    }

    @Test fun freshCanonicalTodayModelRejectsSameIdChangedRestAndMutatingPrescriptions() {
        ui.mainClock.autoAdvance = true
        val intent = Intent(context, MainActivity::class.java).putExtra("debug_session_effort", true)
        launchIntent = Intent(intent); scenario = ActivityScenario.launch(intent)
        val suggestion = com.plainstride.outbound.core.model.ActivitySuggestion(
            "fixture-exact", "Fixture easy run", com.plainstride.outbound.core.model.Modality.run,
            com.plainstride.outbound.core.model.TrainingStimulus.easyAerobic, 30, effortLabel = "Easy", intensityModel = "easy",
            why = "Fixture", steps = listOf("Run easy"), startLabel = "Start", optional = false,
        )
        val now = Instant.now()
        val envelope = com.plainstride.outbound.core.model.ActivitySuggestionEnvelope(
            "ready", "plan", "planned", suggestion, guideLine = "Easy", planningStatus = com.plainstride.outbound.core.model.PlanningStatus.stable,
            generatedAt = now.toString(), validForDate = java.time.LocalDate.now(java.time.ZoneOffset.UTC).toString(),
            validUntil = now.plusSeconds(86_400).toString(), activityWatermark = com.plainstride.outbound.core.model.ActivityWatermark(),
            decision = com.plainstride.outbound.core.model.SuggestionDecision("fixture", emptyList(), emptyList()),
        )
        val resource = com.plainstride.outbound.feature.today.CachedResource.Available(envelope, false, now.toEpochMilli())
        scenario!!.onActivity { activity ->
            val model = ViewModelProvider(activity)["fresh_canonical_fixture", com.plainstride.outbound.feature.today.TodayViewModel::class.java]
            model.configure("fixture-self", "en", com.plainstride.outbound.feature.today.TodayUiState(suggestion = resource))
            Assert.assertTrue(model.canLaunch(suggestion))
            Assert.assertFalse(model.canLaunch(suggestion.copy(durationMinutes = 20)))
            model.configure("fixture-self", "zh", com.plainstride.outbound.feature.today.TodayUiState(suggestion = resource, mutationInFlight = true))
            Assert.assertFalse(model.canLaunch(suggestion))
            model.configure("fixture-self", "en-GB", com.plainstride.outbound.feature.today.TodayUiState(suggestion = resource.copy(value = envelope.copy(status = "restRecommended"))))
            Assert.assertFalse(model.canLaunch(suggestion))
        }
    }

    @Test fun meTabsRemainResponsiveAfterRepeatedCompanionDismissal() {
        launch(); me()
        repeat(2) { index ->
            waitForTag("fox-companion-launcher")
            ui.onNodeWithTag("fox-companion-launcher").performClick(); shown("Companion")
            if (index == 0) back() else click("Close")
            shown("Me")
            ui.onNodeWithContentDescription("Social").performClick()
            ui.waitUntil(10_000) { ui.mainClock.advanceTimeBy(500); ui.onAllNodesWithText("Feed").fetchSemanticsNodes().isNotEmpty() }
            me()
        }
        publicScreenshot("navigation-me-responsive")
    }

    @Test fun blockedInviteCannotReplaceNewerWarmLink() {
        gatedPath = "/invite/group/fixture-delayed/consume"; gate = CountDownLatch(1)
        responses[gatedPath!!] = PlainstrideJson.encodeToString(GroupSummary("fixture-old-group", "Obsolete Group", "active"))
        responses["/v1/social/activity-events/fixture-new-event"] = PlainstrideJson.encodeToString(
            SocialEvent(id = "fixture-new-event", name = "Newer Warm Event", startsAt = "2026-12-05T08:00:00Z"))
        launch("https://plainstride.ai/invite/group/fixture-delayed")
        ui.waitUntil(10_000) { ui.mainClock.advanceTimeBy(500); requests.contains(gatedPath) }
        context.startActivity(Intent(context, MainActivity::class.java)
            .setData(Uri.parse("plainstride://notification/event?id=fixture-new-event"))
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP))
        shown("Newer Warm Event")
        gate!!.countDown()
        ui.mainClock.advanceTimeBy(2_000); ui.waitForIdle()
        shown("Newer Warm Event")
        ui.onNodeWithText("Obsolete Group").assertDoesNotExist()
        publicScreenshot("navigation-newer-warm-event")
    }

    @Test fun idleCompanionCyclingSetupSurvivesRecreationWithFreshModelsWithoutRecording() {
        launch(); waitForTag("fox-companion-launcher")
        ui.onNodeWithTag("fox-companion-launcher").performClick(); shown("Companion")
        ui.onNode(hasSetTextAction()).performTextInput("bike 12 km")
        ui.onNodeWithContentDescription("Send").performClick()
        lateinit var initial: com.plainstride.outbound.feature.recording.RecordingViewModel
        scenario!!.onActivity { initial = ViewModelProvider(it)[com.plainstride.outbound.feature.recording.RecordingViewModel::class.java] }
        ui.waitUntil(20_000) { ui.mainClock.advanceTimeBy(500)
            initial.state.value.launch.activityKind == com.plainstride.outbound.feature.recording.ActivityKind.CYCLING &&
                initial.state.value.launch.goal.targetDistanceMeters == 12_000.0 }
        Assert.assertFalse(initial.state.value.startRequested)
        Assert.assertEquals(com.plainstride.outbound.feature.recording.RecordingStatus.IDLE, initial.snapshot.value.status)
        val expected = initial.state.value.launch
        publicScreenshot("navigation-idle-cycling-before")
        // Clearing the entire Activity store also clears the NavController's shell
        // model store. This exercises saved-state + disk, not retained ViewModels.
        scenario!!.onActivity { it.viewModelStore.clear() }
        scenario!!.recreate()
        lateinit var fresh: com.plainstride.outbound.feature.recording.RecordingViewModel
        scenario!!.onActivity { fresh = ViewModelProvider(it)[com.plainstride.outbound.feature.recording.RecordingViewModel::class.java] }
        Assert.assertNotSame(initial, fresh)
        ui.waitUntil(20_000) { ui.mainClock.advanceTimeBy(500); fresh.state.value.launch == expected }
        Assert.assertFalse(fresh.state.value.startRequested)
        Assert.assertEquals(com.plainstride.outbound.feature.recording.RecordingStatus.IDLE, fresh.snapshot.value.status)
        publicScreenshot("navigation-idle-cycling-restored")
        back(); ui.onNodeWithContentDescription("Me").assertExists()
    }

    @Test fun pickerLoadingBackDoesNotTurnMeLibraryIntoSelectionMode() {
        gatedPath = "/v1/routes/capabilities"; gate = CountDownLatch(1)
        responses[gatedPath!!] = """{"publicRoutesEnabled":false,"hybridEnabled":false,"enrichmentEnabled":false}"""
        responses["/v1/routes/search"] = """{"routes":[]}"""
        launch()
        ui.waitUntil(10_000) { ui.mainClock.advanceTimeBy(500); ui.onAllNodesWithContentDescription("Route").fetchSemanticsNodes().isNotEmpty() }
        ui.onNodeWithContentDescription("Route").performClick()
        ui.waitUntil(10_000) { ui.mainClock.advanceTimeBy(500); requests.contains(gatedPath) }
        publicScreenshot("navigation-picker-loading")
        back(); me()
        ui.onNode(hasScrollAction() and SemanticsMatcher.keyIsDefined(SemanticsProperties.VerticalScrollAxisRange))
            .performScrollToNode(hasText("My Routes"))
        click("My Routes")
        shown("Routes")
        ui.onNodeWithText("Generate").assertDoesNotExist()
        publicScreenshot("navigation-browsing-after-picker-back")
        gate!!.countDown()
        back(); shown("Me")
    }

    @Test fun searchProfileUsesIdCacheThenNetworkAndReturnsToQuery() {
        launch(); me(); click("All"); shown("Connections")
        ui.onNode(hasSetTextAction()).performTextInput("fixture")
        shown("Fixture Contact")
        gatedPath = "/v1/social/users/fixture-person/profile"; gate = CountDownLatch(1)
        click("Fixture Contact")
        shown("Fixture Contact")
        ui.waitUntil(10_000) { ui.mainClock.advanceTimeBy(500); requests.contains(gatedPath) }
        responses[gatedPath!!] = PlainstrideJson.encodeToString(ProfileResponse(person.copy(displayName = "Refreshed Contact")))
        gate!!.countDown(); shown("Refreshed Contact")
        ui.onNode(hasScrollAction() and SemanticsMatcher.keyIsDefined(SemanticsProperties.VerticalScrollAxisRange)).performScrollToNode(hasText("Fixture Morning Run"))
        click("Fixture Morning Run"); shown("Fixture Morning Run")
        scenario!!.recreate(); shown("Fixture Morning Run")
        back(); shown("Refreshed Contact")
        back(); shown("Connections"); ui.onNode(hasSetTextAction()).assertTextContains("fixture")
        back(); shown("Roster")
    }

    @Test fun notificationPostLoadsWithoutSocialAnchorAndRestoresAfterRecreation() {
        launch("plainstride://notification/post?id=fixture-post")
        shown("Fixture Morning Run")
        scenario!!.recreate(); shown("Fixture Morning Run")
        back()
        ui.onNodeWithContentDescription("Me").assertExists()
        me()
    }

    @Test fun unavailablePostHasRetryAndReturnsToRealCaller() {
        launch("plainstride://notification/post?id=missing-post")
        shown("Try again")
        click("Try Again"); shown("Try again")
        back(); ui.onNodeWithContentDescription("Me").assertExists()
        me()
    }

    @Test fun connectionCodeLoadsIndependentlyThenBackReturnsToRoot() {
        responses["/v1/social/connection-links/abcd1234"] = PlainstrideJson.encodeToString(ConnectionLinkPreview(person, false))
        launch("https://plainstride.ai/connect/abcd1234")
        shown("Fixture Contact")
        Assert.assertTrue(requests.contains("/v1/social/connection-links/abcd1234"))
        scenario!!.recreate(); shown("Fixture Contact")
        back(); ui.onNodeWithContentDescription("Me").assertExists()
    }
    @Test fun scheduledAttendanceFinishesWithLeaveAvailable() {
        val base = "/v1/social/activity-events/fixture-attendance"
        val now = Instant.now()
        val arrivedAt = now.toString()
        val organizer = SocialPerson("fixture-organizer", "Fixture Organizer")
        val member = SocialPerson("fixture-member", "Fixture Member")
        val guest = SocialPerson("guest:fixture-guest", "Taylor Morgan", isGuest = true)
        val viewer = SocialPerson("fixture-self", "Fixture Self")
        val weeklyGuest = WeeklyRunGuest("fixture-weekly-guest", "Jordan Rivera")
        val weeklyGuestLabel = "${weeklyGuest.name} · Guest"
        val event = SocialEvent(
            id = "fixture-attendance", name = "Fixture attendance run", startsAt = now.minusSeconds(60).toString(),
            endsAt = now.plusSeconds(3600).toString(), joined = true, currentUserRole = "member",
            currentUserAttendanceMode = "in_person", attendeeCount = 9, arrivedCount = 6, finishedCount = 4,
            participants = listOf(
                SocialEventParticipant(person = organizer, startedAt = arrivedAt, outcome = "completed"),
                SocialEventParticipant(person = member, startedAt = arrivedAt, outcome = "no_recording"),
                SocialEventParticipant(person = guest, arrivedAt = arrivedAt, finishedAt = arrivedAt),
                SocialEventParticipant(person = viewer),
            ),
            weeklyGuests = WeeklyRunGuests(guestCount = 1, guests = listOf(weeklyGuest), seriesEligible = false),
        )
        var current = event
        responses[base] = PlainstrideJson.encodeToString(current)
        responses["$base/arrival"] = """{"ok":true}"""
        responses["$base/finish"] = """{"ok":true}"""
        responses["$base/rsvp"] = """{"ok":true}"""
        onFixtureRequest = { path, body ->
            when {
                path == "$base/arrival" && body == """{"arrived":true}""" -> {
                    current = current.copy(arrivedCount = 7, currentUserArrivedAt = arrivedAt,
                        participants = current.participants.map { if (it.person.id == viewer.id) it.copy(arrivedAt = arrivedAt) else it })
                    responses[base] = PlainstrideJson.encodeToString(current)
                }
                path == "$base/finish" && body == """{"finished":true}""" && statuses[path] == null -> {
                    current = current.copy(finishedCount = 5, currentUserFinishedAt = arrivedAt,
                        participants = current.participants.map { if (it.person.id == viewer.id) it.copy(finishedAt = arrivedAt) else it })
                    responses[base] = PlainstrideJson.encodeToString(current)
                    statuses[base] = 503
                }
                path == "$base/rsvp" -> {
                    current = current.copy(joined = false, attendeeCount = 8, currentUserAttendanceMode = null,
                        currentUserArrivedAt = null, currentUserFinishedAt = null, arrivedCount = 6, finishedCount = 4,
                        participants = current.participants.filterNot { it.person.id == viewer.id })
                    responses[base] = PlainstrideJson.encodeToString(current)
                    statuses[base] = 503
                }
            }
        }
        fun verifyTotals(arrived: Int, finished: Int) = shown(context.getString(SocialR.string.group_event_attendance_counts, 9, arrived, finished))
        fun waitForControl(label: String): SemanticsNodeInteraction {
            val control = hasText(label) and isEnabled() and hasClickAction()
            ui.waitUntil(20_000) { ui.onAllNodes(control).fetchSemanticsNodes().isNotEmpty() }
            return ui.onNode(control).performScrollTo()
        }

        launch("plainstride://notification/event?id=fixture-attendance")
        ui.mainClock.autoAdvance = true
        verifyTotals(arrived = 6, finished = 4)
        shown("Recorded")
        shown("No activity saved")
        ui.onNodeWithText("Finished").assertDoesNotExist()
        val sharingSwitch = ui.onNode(hasContentDescription("Share live location") and isToggleable())
        sharingSwitch.assertIsOff().assertIsEnabled()
        ui.onNodeWithText("Run options").assertDoesNotExist()
        ui.onNodeWithText("Attendees can see your location while you record.").assertDoesNotExist()
        waitForControl("I’m here").performClick()
        waitForControl("I’m done")
        verifyTotals(arrived = 7, finished = 4)
        ui.onNodeWithText("Undo check-in").assertDoesNotExist()
        shown(viewer.displayName)
        ui.onNodeWithText(guest.displayName).assertDoesNotExist()
        ui.onNodeWithText(weeklyGuestLabel).assertDoesNotExist()
        captureEventAttendance("collapsed", "More")

        waitForControl("More").performClick()
        shown("Guest · Finished")
        verifyTotals(arrived = 7, finished = 4)
        ui.onAllNodesWithText(guest.displayName).assertCountEquals(1)
        ui.onNodeWithText(guest.displayName).assertHasNoClickAction()
        ui.onNodeWithContentDescription("View ${guest.displayName}’s profile").assertDoesNotExist()
        ui.onNodeWithText(weeklyGuestLabel).assertHasNoClickAction()
        captureEventAttendance("expanded", "Less")
        waitForControl("Less").performClick()
        shown("More")
        ui.onNodeWithText(guest.displayName).assertDoesNotExist()
        ui.onNodeWithText(weeklyGuestLabel).assertDoesNotExist()

        statuses["$base/finish"] = 409
        waitForControl("I’m done").performClick()
        ui.waitUntil(20_000) { requestCounts["$base/finish"] == 1 }
        waitForControl("I’m done")
        verifyTotals(arrived = 7, finished = 4)
        val errorLabel = context.getString(SocialR.string.group_event_attendance_update_failed)
        shown(errorLabel)
        val startButton = ui.onNode(hasText("Start activity") and hasClickAction()).assertIsDisplayed()
        Assert.assertTrue(ui.onNodeWithText(errorLabel).assertIsDisplayed().getUnclippedBoundsInRoot().bottom <= startButton.getUnclippedBoundsInRoot().top)
        captureEventAttendance("finish-retry", "More")
        ui.onNodeWithText(errorLabel).assertIsDisplayed()
        statuses.remove("$base/finish")
        gatedPath = "$base/finish"
        gate = CountDownLatch(1)
        waitForControl("I’m done").performClick()
        ui.waitUntil(1_500) { ui.onAllNodesWithText(errorLabel).fetchSemanticsNodes().isEmpty() }
        ui.onNodeWithText("I’m done").assertIsNotEnabled()
        gate!!.countDown()
        gatedPath = null
        shown(context.getString(SocialR.string.group_event_attendance_refresh_failed))
        ui.onNodeWithText("I’m done").assertIsNotEnabled()
        verifyTotals(arrived = 7, finished = 4)
        captureEventAttendance("refresh-pending", "More")
        statuses.remove(base)
        shown("Finished")
        verifyTotals(arrived = 7, finished = 5)
        ui.onAllNodesWithText("Finished").assertCountEquals(2)
        ui.onAllNodesWithText("Finished")[0].assertHasNoClickAction()
        ui.onAllNodesWithText("Finished")[1].assertHasNoClickAction()
        ui.onNodeWithText("I’m here").assertDoesNotExist()
        ui.onNodeWithText("I’m done").assertDoesNotExist()
        ui.onNodeWithText("Undo check-in").assertDoesNotExist()
        ui.onNodeWithText("Undo finish").assertDoesNotExist()
        ui.onNodeWithText(errorLabel).assertDoesNotExist()
        captureEventAttendance("finished", "More")
        val homeReads = requestCounts["/v1/social/home"] ?: 0
        val checking = context.getString(SocialR.string.group_event_attendance_checking)
        waitForControl("Leave").performClick()
        // The home refresh starts after RSVP has attempted to read canonical detail.
        ui.waitUntil(20_000) { (requestCounts["/v1/social/home"] ?: 0) > homeReads }
        ui.onNodeWithText(checking).assertIsNotEnabled()
        ui.onNodeWithText("Join").assertDoesNotExist()
        startButton.assertIsNotEnabled()
        sharingSwitch.assertIsOff().assertIsNotEnabled()
        captureEventAttendance("rsvp-refresh-pending", checking)
        val detailReads = requestCounts[base] ?: 0
        reopenEvent(event.id)
        shown(event.name)
        ui.waitUntil(5_000) { (requestCounts[base] ?: 0) > detailReads }
        ui.onNodeWithText(checking).assertIsNotEnabled()
        startButton.assertIsNotEnabled()
        sharingSwitch.assertIsOff().assertIsNotEnabled()
        captureEventAttendance("rsvp-reopened-pending", checking)
        statuses.remove(base)
        waitForControl("Join")
        ui.onNodeWithText("Finished").assertDoesNotExist()
        // The three remaining participants and the weekly guest still need More.
        shown("More")
        ui.onNodeWithText(weeklyGuestLabel).assertDoesNotExist()
        Assert.assertEquals(1, requestCounts["$base/rsvp"])
        Assert.assertEquals(1, authorizedRequestCounts["Bearer fixture-access" to "$base/rsvp"])
        Assert.assertNull(requestBodies["$base/rsvp"])
        Assert.assertEquals("""{"arrived":true}""", requestBodies["$base/arrival"])
        Assert.assertEquals("""{"finished":true}""", requestBodies["$base/finish"])
        Assert.assertEquals(2, requestCounts["$base/finish"])
        Assert.assertFalse(requests.any { it.endsWith("/close") || it.endsWith("/no-recording") })
        ui.waitUntil(5_000) { runBlocking { dependencies.details().event("fixture-self", event.id)?.joined == false } }
        val cached = requireNotNull(runBlocking { dependencies.details().event("fixture-self", event.id) })
        Assert.assertNull(cached.weeklyGuests)
        Assert.assertEquals(listOf(organizer.id, member.id), cached.participants.map { it.person.id })
    }

    @Test fun uncertainEventRsvpReconcilesJoinAndLeave() {
        val eventId = "fixture-uncertain-rsvp"
        val base = "/v1/social/activity-events/$eventId"
        val rsvp = "$base/rsvp"
        val event = SocialEvent(id = eventId, name = "Uncertain RSVP run", startsAt = Instant.now().minusSeconds(60).toString(),
            status = "active", currentUserRole = "member", canParticipate = true)
        val joined = event.copy(joined = true, attendeeCount = 1, currentUserAttendanceMode = "in_person")
        responses[base] = PlainstrideJson.encodeToString(event)
        responses[rsvp] = """{"ok":true}"""
        statuses[rsvp] = 503
        onFixtureRequest = { path, _ ->
            if (path == rsvp) responses[base] = PlainstrideJson.encodeToString(if (requestCounts[rsvp] == null) joined else event)
        }
        launch("plainstride://notification/event?id=$eventId")
        ui.mainClock.autoAdvance = true
        val start = ui.onNode(hasText("Start activity") and hasClickAction())
        val share = ui.onNode(hasContentDescription("Share live location") and isToggleable())
        fun rsvpControl(label: String) = ui.onNode(hasText(label) and hasClickAction())
        fun awaitRsvp(label: String) {
            ui.waitUntil(20_000) { ui.onAllNodes(hasText(label) and hasClickAction() and isEnabled()).fetchSemanticsNodes().isNotEmpty() }
        }
        val checking = context.getString(SocialR.string.group_event_attendance_checking)
        fun checkPending(action: () -> Unit) {
            val detailReads = requestCounts[base] ?: 0
            statuses[base] = 503
            action()
            ui.waitUntil(4_000) { (requestCounts[base] ?: 0) > detailReads }
            rsvpControl(checking).assertIsNotEnabled()
            start.assertIsNotEnabled()
            share.assertIsOff().assertIsNotEnabled()
        }

        awaitRsvp("Join")
        rsvpControl("Join").performScrollTo().performClick()
        checkPending { click("Meet in person") }
        // Wait for the platform dialog to leave the window before taking the screenshot.
        ui.waitUntil(2_000) { ui.onAllNodesWithText("Meet in person").fetchSemanticsNodes().isEmpty() }
        captureEventAttendance("uncertain-join-pending", checking)
        statuses.remove(base)
        awaitRsvp("Leave")
        val joinedLabel = context.getString(com.plainstride.outbound.core.designsystem.R.string.group_activity_joined)
        shown(joinedLabel)
        Assert.assertTrue(ui.onNodeWithText(joinedLabel).assertIsDisplayed().getUnclippedBoundsInRoot().bottom <=
            rsvpControl("Leave").getUnclippedBoundsInRoot().top)
        captureEventAttendance("join-confirmed", "Leave")
        start.assertIsEnabled()
        share.assertIsOff().assertIsEnabled()

        checkPending { rsvpControl("Leave").performScrollTo().performClick() }
        ui.waitUntil(1_500) { ui.onAllNodesWithText(joinedLabel).fetchSemanticsNodes().isEmpty() }
        captureEventAttendance("uncertain-leave-pending", checking)
        reopenEvent(eventId)
        shown(checking)
        rsvpControl(checking).assertIsNotEnabled()
        captureEventAttendance("uncertain-reopened", checking)
        start.assertIsNotEnabled()
        share.assertIsOff().assertIsNotEnabled()
        statuses.remove(base)
        awaitRsvp("Join")
        start.assertIsEnabled()
        share.assertIsOff().assertIsEnabled()
        Assert.assertEquals(2, requestCounts[rsvp])

        // A third ambiguous write does not commit. Fresh detail must re-enable Join.
        rsvpControl("Join").performScrollTo().performClick()
        checkPending { click("Meet in person") }
        statuses.remove(base)
        awaitRsvp("Join")
        Assert.assertEquals(3, requestCounts[rsvp])
    }

    @Test fun eventPollClearsDeniedRosterButKeepsTransientContent() {
        val eventId = "fixture-private-roster"
        val base = "/v1/social/activity-events/$eventId"
        val guest = SocialPerson("guest:private-browser", "Fixture Browser Guest", isGuest = true)
        val weeklyGuest = WeeklyRunGuest("private-weekly", "Fixture Weekly Guest")
        val event = SocialEvent(id = eventId, name = "Private roster run", startsAt = Instant.now().minusSeconds(60).toString(),
            status = "active", joined = true, currentUserRole = "owner", attendeeCount = 7,
            participants = listOf(SocialEventParticipant(person = guest)),
            weeklyGuests = WeeklyRunGuests(guestCount = 1, guests = listOf(weeklyGuest), seriesEligible = false))
        val weeklyLabel = "${weeklyGuest.name} · Guest"
        val unavailable = context.getString(SocialR.string.group_event_attendance_unavailable)
        val genericUnavailable = context.getString(SocialR.string.social_destination_unavailable)
        responses[base] = PlainstrideJson.encodeToString(event)
        launch("plainstride://notification/event?id=$eventId")
        ui.mainClock.autoAdvance = true
        shown(weeklyLabel)
        shown(guest.displayName)
        statuses[base] = 503
        val detailReads = requestCounts[base] ?: 0
        ui.waitUntil(20_000) { (requestCounts[base] ?: 0) > detailReads }
        captureEventAttendance("private-roster-transient", weeklyLabel)
        shown(guest.displayName)

        statuses[base] = 404
        shown(unavailable)
        ui.onNodeWithText(weeklyLabel).assertDoesNotExist()
        ui.onNodeWithText(guest.displayName).assertDoesNotExist()
        ui.onNodeWithText(event.name).assertDoesNotExist()
        ui.onNodeWithText(genericUnavailable).assertDoesNotExist()
        ui.onNodeWithText(unavailable).assertIsDisplayed()
        captureEventAttendance("private-roster-unavailable")
        ui.waitUntil(5_000) { runBlocking { dependencies.details().event("fixture-self", eventId) == null } }

        statuses[base] = 503
        reopenEvent(eventId)
        shown(unavailable)
        ui.onNodeWithText(event.name).assertDoesNotExist()
        responses[base] = PlainstrideJson.encodeToString(event.copy(participants = emptyList(), weeklyGuests = null))
        statuses.remove(base)
        click(context.getString(SocialR.string.social_destination_retry))
        shown(event.name)
        ui.onNodeWithText(weeklyLabel).assertDoesNotExist()
        ui.onNodeWithText(guest.displayName).assertDoesNotExist()

        statuses[base] = 403
        reopenEvent(eventId)
        shown(unavailable)
        ui.onNodeWithText(genericUnavailable).assertDoesNotExist()
        ui.onNodeWithText(event.name).assertDoesNotExist()
    }

    @Test fun eventAttendanceRequestsKeepTheExpectedAccountDuringTokenLookup() = runBlocking {
        val original = AccountRequestContext("fixture-self", 1)
        var current = original
        val tokens = object : AccessTokenProvider {
            override fun captureAccount(accountId: String) = current.takeIf { it.accountId == accountId }
            override fun isCurrent(context: AccountRequestContext) = context == current
            override suspend fun validAccessToken(): String {
                current = AccountRequestContext("fixture-other", 2)
                return "fixture-other-access"
            }
        }
        val client = okhttp3.OkHttpClient()
        val repository = OfflineFirstSocialRepository(createSocialApi(server.url("/").toString(), client),
            tokens, dependencies.database().accountCacheDao(), dependencies.activityPhotos())
        val event = "account-bound-attendance"
        try {
            val requests = listOf<suspend () -> Unit>(
                { repository.event(original.accountId, event) },
                { repository.setEventArrival(original.accountId, event, arrived = true) },
                { repository.setEventFinish(original.accountId, event, finished = true) },
                { repository.setEventRsvp(original.accountId, event, going = true) },
                { repository.setEventRsvp(original.accountId, event, going = false) },
            )
            for (call in requests) {
                current = original
                Assert.assertTrue(runCatching { call() }.exceptionOrNull() is kotlinx.coroutines.CancellationException)
            }
            Assert.assertFalse(this@NavigationInteractionTest.requests.any { it.contains(event) })
        } finally {
            client.connectionPool.evictAll()
            client.dispatcher.executorService.shutdown()
        }
    }

    @Test fun eventShowsCacheBeforeHttpThenFreshDataAndBack() {
        val cached = SocialEvent(id = "fixture-event", name = "Cached Event", startsAt = "2026-11-10T08:00:00Z")
        runBlocking { dependencies.details().saveEvent("fixture-self", cached) }
        gatedPath = "/v1/social/activity-events/fixture-event"; gate = CountDownLatch(1)
        responses[gatedPath!!] = PlainstrideJson.encodeToString(cached.copy(name = "Fresh Event"))
        launch("plainstride://notification/event?id=fixture-event")
        shown("Cached Event")
        gate!!.countDown(); shown("Fresh Event")
        scenario!!.recreate(); shown("Fresh Event")
        back(); ui.onNodeWithContentDescription("Me").assertExists()
    }

    @Test fun uncachedGroupLinkResolvesOnceAndNestedEventBackRestoresGroup() {
        val event = SocialEvent(id = "fixture-event", name = "Nested Event", startsAt = "2026-11-10T08:00:00Z")
        val group = GroupSummary("fixture-group", "Fixture Group", "active", upcomingActivities = listOf(GroupActivitySummary(event.id, event.name, event.startsAt)))
        responses["/invite/group/fixture-token/consume"] = PlainstrideJson.encodeToString(group)
        responses["/v1/social/groups/fixture-group"] = PlainstrideJson.encodeToString(group)
        responses["/v1/social/activity-events/fixture-event"] = PlainstrideJson.encodeToString(event)
        launch("https://plainstride.ai/invite/group/fixture-token")
        shown("Fixture Group")
        ui.onNode(hasScrollAction() and SemanticsMatcher.keyIsDefined(SemanticsProperties.VerticalScrollAxisRange)).performScrollToNode(hasText("Nested Event"))
        click("Nested Event"); shown("Nested Event")
        scenario!!.recreate(); shown("Nested Event")
        back(); shown("Fixture Group")
        back(); ui.onNodeWithContentDescription("Me").assertExists()
    }

    @Test fun cachedGroupRefreshesByIdWithoutInvokingInviteResolver() {
        val group = GroupSummary("fixture-group", "Cached Group", "active")
        runBlocking { dependencies.details().saveGroup("fixture-self", group, null) }
        gatedPath = "/v1/social/groups/fixture-group"; gate = CountDownLatch(1)
        responses[gatedPath!!] = PlainstrideJson.encodeToString(group.copy(name = "Fresh Group"))
        launch("plainstride://notification/group?id=fixture-group")
        shown("Cached Group"); gate!!.countDown(); shown("Fresh Group")
        Assert.assertFalse(requests.any { it.startsWith("/invite/group/") })
        back(); ui.onNodeWithContentDescription("Me").assertExists()
    }

    @Test fun cachedLocalActivityByServerIdReturnsDirectlyToRoot() {
        val time = "2026-10-30T08:00:00Z"
        runBlocking {
            dependencies.activities().save(SavedActivity("fixture-local", "fixture-self", serverActivityId="fixture-server", type=ActivityType.running,
                title="Local Fixture Run", createdAt=time, startedAt=time, endedAt="2026-10-30T08:30:00Z", durationSecs=1800, distanceM=5000.0, localUpdatedAt=time))
        }
        gatedPath="/v1/activities"; gate=CountDownLatch(1)
        val remote=com.plainstride.outbound.core.network.RemoteActivityDto("fixture-server",clientData=kotlinx.serialization.json.JsonObject(emptyMap()),activityType="running",title="Updated Local Fixture Run",startedAt=time,endedAt="2026-10-30T08:30:00Z",durationSecs=1800,distanceM=5000.0,createdAt=time,updatedAt="2026-10-30T09:00:00Z")
        responses[gatedPath!!]=PlainstrideJson.encodeToString(com.plainstride.outbound.core.network.ActivityListResponse(listOf(remote),false))
        launch("plainstride://notification/activity?id=fixture-server")
        shown("Local Fixture Run"); gate!!.countDown(); shown("Updated Local Fixture Run")
        runBlocking {
            Assert.assertEquals("fixture-local", dependencies.activities().activity("fixture-self","fixture-server")?.id)
            Assert.assertEquals(1, dependencies.database().activityDao().activeCount("fixture-self"))
        }
        scenario!!.recreate(); shown("Updated Local Fixture Run")
        back(); ui.onNodeWithContentDescription("Me").assertExists()
    }

    @Test fun routeLibraryDetailUsesIdCacheThenNetworkAndReturnsToLibrary() {
        val route = CommunityRoute("fixture-route", "Cached Fixture Route", activityType="running", distanceM=5000.0, routeShape="loop", owner=RouteOwner("fixture-self", "Fixture Self"))
        runBlocking { dependencies.routes().cacheDetail("fixture-self", route) }
        responses["/v1/routes/mine"] = PlainstrideJson.encodeToString(RoutesResponse(listOf(route)))
        responses["/v1/routes/search"] = PlainstrideJson.encodeToString(RoutesResponse(listOf(route)))
        gatedPath = "/v1/routes/fixture-route"; gate=CountDownLatch(1)
        responses[gatedPath!!] = PlainstrideJson.encodeToString(route.copy(name="Fresh Fixture Route"))
        launch(); me()
        ui.onNode(hasScrollAction() and SemanticsMatcher.keyIsDefined(SemanticsProperties.VerticalScrollAxisRange)).performScrollToNode(hasText("My Routes")); click("My Routes")
        click("Cached Fixture Route"); shown("Cached Fixture Route")
        ui.waitUntil(10_000) { ui.mainClock.advanceTimeBy(500); requests.contains(gatedPath) }
        gate!!.countDown(); shown("Fresh Fixture Route")
        scenario!!.recreate(); shown("Fresh Fixture Route")
        back(); shown("Routes")
        back(); shown("Roster")
    }

    @Test fun informationalNotificationLoadsFromIdAndReturnsToInbox() {
        responses["/v1/social/notifications"] = PlainstrideJson.encodeToString(InboxResponse(listOf(InboxNotification("fixture-notice", "announcement", message="Fixture announcement", createdAt="2026-10-30T08:00:00Z"))))
        launch("plainstride://notification/inbox")
        click("Fixture announcement"); shown("Fixture announcement")
        scenario!!.recreate(); shown("Fixture announcement")
        ui.onNodeWithContentDescription("Back").performClick(); shown("Notification Center")
        back(); ui.onNodeWithContentDescription("Me").assertExists()
    }

    @Test fun liveAndGroupRunDetailsResolveWithoutSafetySettingsAnchor() {
        responses["/v1/live/group-runs/fixture-live-group"] = PlainstrideJson.encodeToString(GroupRun("fixture-live-group", "ended",locationAuthorizationVersion=1, activityEventId="fixture-event",activityEventKind="scheduled",capabilities=com.plainstride.outbound.feature.social.EventCapabilities(), title="Fixture Live Group", creatorUserId="fixture-self", currentUserId="fixture-self", startedAt="2026-10-30T08:00:00Z", expiresAt="2026-10-31T08:00:00Z"))
        launch("plainstride://notification/group_run?id=fixture-live-group")
        shown("Fixture Live Group")
        ui.onNodeWithText("Trusted contacts").assertDoesNotExist()
        scenario!!.recreate(); shown("Fixture Live Group")
        back(); ui.onNodeWithContentDescription("Me").assertExists()
    }

    @Test fun socialSnapshotsRemainIsolatedByAccountAndGroupInvitation() {
        runBlocking {
            val event=SocialEvent(id = "same-id", name = "Account Event", startsAt = "2026-11-10T08:00:00Z")
            val group=GroupSummary("same-id", "Invitation Group", "active")
            dependencies.details().saveEvent("fixture-self", event)
            dependencies.details().saveGroup("fixture-self", group, "invitation-one")
            Assert.assertEquals(event, dependencies.details().event("fixture-self", "same-id"))
            Assert.assertNull(dependencies.details().event("other-account", "same-id"))
            Assert.assertNull(dependencies.details().group("fixture-self", "same-id", null))
            Assert.assertEquals(group, dependencies.details().group("fixture-self", "same-id", "invitation-one"))
        }
    }

    @Test fun invitationCanOpenByIdWithOnlyCachedData() {
        val invitation = SocialInvitation("fixture-invitation", "event", "Cached Invitation", person, "fixture-event")
        runBlocking { dependencies.details().saveInvitation("fixture-self", invitation) }
        responses.remove("/v1/social/home")
        launch("plainstride://notification/invitation?id=fixture-invitation")
        shown("Cached Invitation")
        scenario!!.recreate(); shown("Cached Invitation")
        back(); ui.onNodeWithContentDescription("Me").assertExists()
    }

    @Test fun uncachedActivityFetchesByServerIdWithoutOpeningHistory() {
        val time="2026-10-30T08:00:00Z"
        val remote=com.plainstride.outbound.core.network.RemoteActivityDto("remote-fixture", clientData=kotlinx.serialization.json.JsonObject(emptyMap()), activityType="running", title="Network Fixture Run", startedAt=time, endedAt="2026-10-30T08:30:00Z", durationSecs=1800, distanceM=5000.0, createdAt=time, updatedAt=time)
        responses["/v1/activities"] = PlainstrideJson.encodeToString(com.plainstride.outbound.core.network.ActivityListResponse(listOf(remote),false))
        launch("plainstride://notification/activity?id=remote-fixture")
        shown("Network Fixture Run")
        back(); ui.onNodeWithContentDescription("Me").assertExists()
        runBlocking { Assert.assertNotNull(dependencies.activities().activity("fixture-self","remote-fixture")) }
    }

    @Test fun liveFollowerLoadsByIdAndBackReturnsDirectlyToRoot() {
        responses["/v1/safety/live-shares/invited/fixture-live"] = """{"id":"fixture-live","status":"ended","runner":{"id":"fixture-runner","displayName":"Fixture Runner"},"startedAt":"2026-10-30T08:00:00Z","expiresAt":"2026-10-31T08:00:00Z"}"""
        launch("plainstride://notification/live?id=fixture-live")
        shown("Cheer Fixture Runner on")
        scenario!!.recreate(); shown("Cheer Fixture Runner on")
        back(); ui.onNodeWithContentDescription("Me").assertExists()
    }

    @Test fun cachedPostRemainsReadableWhenNetworkIsUnavailable() {
        runBlocking { dependencies.details().savePost("fixture-self", post) }
        responses.remove("/v1/social/home")
        launch("plainstride://notification/post?id=fixture-post")
        shown("Fixture Morning Run")
        scenario!!.recreate(); shown("Fixture Morning Run")
        back(); ui.onNodeWithContentDescription("Me").assertExists()
    }

    @Test fun deniedEventDiscardsCachedContentAndKeepsBackAndRetry() {
        val event=SocialEvent(id = "fixture-event", name = "Revoked Event", startsAt = "2026-11-10T08:00:00Z")
        runBlocking { dependencies.details().saveEvent("fixture-self",event) }
        gatedPath="/v1/social/activity-events/fixture-event"; gate=CountDownLatch(1)
        responses[gatedPath!!]="{}"; statuses[gatedPath!!]=403
        launch("plainstride://notification/event?id=fixture-event")
        shown("Revoked Event"); gate!!.countDown(); shown("Try again")
        ui.onNodeWithText("Revoked Event").assertDoesNotExist()
        back(); ui.onNodeWithContentDescription("Me").assertExists()
    }

    private fun guidanceRoute(id: String, name: String, activityType: String = "cycling") = CommunityRoute(
        id, name, activityType = activityType, distanceM = 2500.0, routeShape = "point_to_point",
        owner = RouteOwner("fixture-self", "Fixture Self"),
        geometry = PlainstrideJson.parseToJsonElement(
            """{"type":"LineString","coordinates":[[-122.12,47.67,12],[-122.11,47.68,18],[-122.10,47.69,15]]}"""
        ) as kotlinx.serialization.json.JsonObject,
    )

    private fun openSocialRoute(route: CommunityRoute) {
        responses["/v1/routes/search"] = PlainstrideJson.encodeToString(RoutesResponse(listOf(route.copy(geometry = null))))
        responses["/v1/routes/${route.id}"] = PlainstrideJson.encodeToString(route)
        launch()
        ui.waitUntil(20_000) { ui.mainClock.advanceTimeBy(500); ui.onAllNodesWithContentDescription("Social").fetchSemanticsNodes().isNotEmpty() }
        ui.onNodeWithContentDescription("Social").performClick()
        click("Routes"); click(route.name)
        ui.waitUntil(20_000) {
            ui.mainClock.advanceTimeBy(500)
            requests.contains("/v1/routes/${route.id}") && ui.onAllNodesWithContentDescription("Social").fetchSemanticsNodes().isEmpty()
        }
        ui.onNode(hasScrollAction() and SemanticsMatcher.keyIsDefined(SemanticsProperties.VerticalScrollAxisRange))
            .performScrollToNode(hasText("Use route"))
        ui.waitUntil(20_000) {
            ui.mainClock.advanceTimeBy(500)
            ui.onAllNodes(hasText("Use route") and isEnabled()).fetchSemanticsNodes().isNotEmpty()
        }
    }

    private fun assertTodayRoute(name: String, reverse: Boolean) {
        ui.waitUntil(20_000) {
            ui.mainClock.advanceTimeBy(500)
            ui.onAllNodesWithContentDescription("Remove route").fetchSemanticsNodes().isNotEmpty() &&
                ui.onAllNodesWithText("Use route").fetchSemanticsNodes().isEmpty()
        }
        shown(name)
        ui.onNodeWithText("Change").assertExists()
        ui.onNodeWithContentDescription("Remove route").assertExists()
        ui.onNodeWithText(if (reverse) "Reverse" else "As saved").assertIsSelected()
        ui.onNodeWithText("Use route").assertDoesNotExist()
        ui.onNodeWithText("Start activity").assertDoesNotExist()
        ui.onNodeWithContentDescription("Me").assertExists()
    }

    @Test fun socialRouteUseOpensTodayInReverseAndOnlyStartConfiguresRecording() {
        val route = guidanceRoute("fixture-guidance", "Fixture Cycling Route")
        openSocialRoute(route)
        ui.onNode(isToggleable()).performScrollTo().performClick()
        ui.onNodeWithText("Use route").performScrollTo().performClick()
        assertTodayRoute(route.name, reverse = true)
        lateinit var recording: com.plainstride.outbound.feature.recording.RecordingViewModel
        scenario!!.onActivity { recording = ViewModelProvider(it)[com.plainstride.outbound.feature.recording.RecordingViewModel::class.java] }
        Assert.assertNull(recording.state.value.launch.followedRoute)
        // Route selection waits for the shell's explicit Start before configuring recording.
        ui.onNodeWithContentDescription("Start").performClick()
        ui.waitUntil(10_000) { ui.mainClock.advanceTimeBy(500); recording.state.value.launch.followedRoute != null }
        val launch = recording.state.value.launch
        Assert.assertEquals(com.plainstride.outbound.feature.recording.ActivityKind.CYCLING, launch.activityKind)
        Assert.assertEquals(route.id, launch.followedRoute!!.id)
        Assert.assertTrue(launch.followedRoute!!.reverse)
        Assert.assertEquals(listOf(47.67, 47.68, 47.69), launch.followedRoute!!.points.map { it.latitude })
        Assert.assertEquals(listOf(-122.12, -122.11, -122.10), launch.followedRoute!!.points.map { it.longitude })
    }

    @Test fun socialRouteUseOpensTodayForwardAndChangeCancelKeepsSelection() {
        val route = guidanceRoute("fixture-forward", "Fixture Forward Route")
        openSocialRoute(route)
        ui.onNodeWithText("Use route").performClick()
        assertTodayRoute(route.name, reverse = false)
        click("Change")
        ui.waitUntil(10_000) { ui.mainClock.advanceTimeBy(500); ui.onAllNodesWithContentDescription("Close").fetchSemanticsNodes().isNotEmpty() }
        ui.onNodeWithContentDescription("Close").performClick()
        assertTodayRoute(route.name, reverse = false)
        ui.onNodeWithContentDescription("Remove route").performClick()
        ui.waitUntil(10_000) { ui.mainClock.advanceTimeBy(500); ui.onAllNodesWithText(route.name).fetchSemanticsNodes().isEmpty() }
        ui.onNodeWithText(route.name).assertDoesNotExist()
        ui.onNodeWithContentDescription("Remove route").assertDoesNotExist()
    }

    @Test fun importedRouteUseOpensTodayAndRemovalKeepsLocalImport() {
        val route = guidanceRoute("import:guidance", "Fixture Imported Guidance", "hiking")
        runBlocking { dependencies.routes().saveImport("fixture-self", route) }
        launch(); me()
        ui.onNode(hasScrollAction() and SemanticsMatcher.keyIsDefined(SemanticsProperties.VerticalScrollAxisRange))
            .performScrollToNode(hasText("My Routes"))
        click("My Routes"); click(route.name); shown("Preview Route"); click("Use route")
        assertTodayRoute(route.name, reverse = false)
        ui.onNodeWithContentDescription("Remove route").performClick()
        ui.waitUntil(10_000) { ui.mainClock.advanceTimeBy(500); ui.onAllNodesWithText(route.name).fetchSemanticsNodes().isEmpty() }
        ui.onNodeWithText(route.name).assertDoesNotExist()
        runBlocking { Assert.assertNotNull(dependencies.routes().cachedDetail("fixture-self", route.id)) }
        Assert.assertFalse(requests.contains("/v1/routes/${route.id}"))
    }

    @Test fun importedRouteRestoresByIdAndDeletionReturnsToItsLibrary() {
        val route=CommunityRoute("import:fixture", "Imported Fixture Route", activityType="running",distanceM=5000.0,routeShape="loop",owner=RouteOwner("fixture-self","Fixture Self"))
        runBlocking { dependencies.routes().saveImport("fixture-self",route) }
        launch(); me()
        ui.onNode(hasScrollAction() and SemanticsMatcher.keyIsDefined(SemanticsProperties.VerticalScrollAxisRange)).performScrollToNode(hasText("My Routes"))
        click("My Routes"); click("Imported Fixture Route"); shown("Preview Route")
        scenario!!.recreate(); shown("Imported Fixture Route")
        click("Delete Imported Route"); shown("Delete imported route?")
        ui.onAllNodesWithText("Delete Imported Route")[1].performClick()
        shown("Routes")
        ui.waitUntil(10_000){ui.mainClock.advanceTimeBy(500);ui.onAllNodesWithText("Imported Fixture Route").fetchSemanticsNodes().isEmpty()}
        ui.onNodeWithText("Imported Fixture Route").assertDoesNotExist()
        runBlocking { Assert.assertNull(dependencies.routes().cachedDetail("fixture-self",route.id)) }
        back(); shown("Roster")
    }

    @Test fun warmEventNotificationPreservesMeAsItsActualCaller() {
        responses["/v1/social/activity-events/fixture-event"]=PlainstrideJson.encodeToString(SocialEvent(id = "fixture-event", name = "Warm Event", startsAt = "2026-11-10T08:00:00Z"))
        launch(); me()
        context.startActivity(Intent(context,MainActivity::class.java).setData(Uri.parse("plainstride://notification/event?id=fixture-event")).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP))
        shown("Warm Event"); back(); shown("Roster")
        ui.onNodeWithContentDescription("Settings").assertExists()
    }

    private fun directRunFixture(): String {
        val base = "/v1/social/activity-events/fixture-direct-run"
        val capabilities = EventCapabilities(canInvite = true, canClose = true, mapJoin = true, directInvite = true)
        val event = SocialEvent(id = "fixture-direct-run", name = "Run together", kind = "adhoc",
            startsAt = Instant.now().toString(), endsAt = Instant.now().plusSeconds(7200).toString(),
            joined = true, attendeeCount = 1, createdForAdhocRequest = true, capabilities = capabilities,
            participants = listOf(SocialEventParticipant(SocialPerson("fixture-self", "Fixture Self"))))
        responses["/v1/social/activity-events/adhoc"] = PlainstrideJson.encodeToString(event)
        responses[base] = PlainstrideJson.encodeToString(event)
        responses["/v1/social/invitations/token/fixture-direct-token"] = """{"kind":"adhoc","scope":"occurrence"}"""
        responses["$base/invitations"] = PlainstrideJson.encodeToString(EventInvitation("fixture-invite", "fixture-direct-token"))
        // Mirror production's optional string contract: omission is valid, null is not.
        onFixtureRequest = { path, body ->
            if(path=="/v1/social/activity-events/adhoc") responses["/v1/social/activity-events/open-room"]="""{"room":{"activityEventId":"fixture-direct-run","invitationURL":"https://plainstride.ai/invite/activity/fixture-direct-token"}}"""
            if (path == "$base/invitations") {
                val valid = runCatching {
                    val json = PlainstrideJson.parseToJsonElement(requireNotNull(body)) as JsonObject
                    val recipient = json["recipientUserId"]
                    recipient == null || (recipient is JsonPrimitive && recipient.isString)
                }.getOrDefault(false)
                statuses[path] = if (valid) 201 else 400
            }
        }
        responses["$base/close"] = "{}"
        val run = GroupRun("fixture-direct-map", "active",locationAuthorizationVersion=1, title = event.name, creatorUserId = "fixture-self",
            currentUserId = "fixture-self", startedAt = event.startsAt, expiresAt = requireNotNull(event.endsAt),
            activityEventId = event.id, activityEventKind = "adhoc", capabilities = capabilities,
            participants = listOf(GroupRunParticipant("fixture-direct-person", "fixture-self", "Fixture Self", "active")))
        responses["/v1/live/group-runs/activity-events/fixture-direct-run"] = PlainstrideJson.encodeToString(run)
        responses["/v1/live/group-runs/fixture-direct-map"] = PlainstrideJson.encodeToString(run)
        return base
    }

    private fun openDirectRunFromToday() {
        waitForTag("today.action_rail.group")
        ui.onNodeWithTag("today.action_rail.group").performClick()
    }

    private fun launchFullLiveRecordingFixture(withGroup:Boolean):com.plainstride.outbound.feature.recording.RecordingViewModel {
        runBlocking { dependencies.settings().setMeasurement(com.plainstride.outbound.feature.settings.MeasurementSystem.Metric) }
        val now=Instant.now()
        val eventId="fixture-direct-run"
        directRunFixture()
        val names=listOf("Fixture Runner","Alice Chen","Alice Lee","Maya Rivera","Jordan Park","Alex Li","Rina Test")
        val ids=names.indices.map { if(it==0)"fixture-self" else "fixture-runner-$it" }
        val capabilities=EventCapabilities(canInvite=true,canClose=true,mapJoin=true,directInvite=true)
        val event=SocialEvent(id=eventId,name="Recovery group run",kind="adhoc",status="active",startsAt=now.toString(),endsAt=now.plusSeconds(7200).toString(),joined=true,attendeeCount=7,startedCount=7,capabilities=capabilities,
            participants=names.mapIndexed { index,name -> SocialEventParticipant(SocialPerson(ids[index],name),startedAt=now.toString(),isRecording=true) })
        val run=GroupRun("fixture-direct-map","active",locationAuthorizationVersion=1,title=event.name,creatorUserId="fixture-self",currentUserId="fixture-self",startedAt=event.startsAt,expiresAt=requireNotNull(event.endsAt),activityEventId=eventId,activityEventKind="adhoc",capabilities=capabilities,
            participants=names.mapIndexed { index,name -> GroupRunParticipant("live-$index",ids[index],name,"active",now.toString(),GroupRunPoint(47.67+index*.001,-122.12,accuracyM=8.0)) })
        responses["/v1/social/activity-events/$eventId"]=PlainstrideJson.encodeToString(event)
        responses["/v1/live/group-runs/activity-events/$eventId"]=PlainstrideJson.encodeToString(run)
        responses["/v1/live/group-runs/${run.id}"]=PlainstrideJson.encodeToString(run)
        responses["/v1/live/group-runs/${run.id}/locations"]="{}"
        responses["/v1/voice/contexts/group/$eventId"]=PlainstrideJson.encodeToString(VoiceRoom("fixture-voice","group",now.plusSeconds(7200).toString(),true,true,names.drop(1).mapIndexed { index,name -> VoicePerson(ids[index+1],name) }))
        responses["/v1/voice/fixture-voice/messages"]="""{"messages":[],"sent":[],"completed":{"messageIds":[],"cheerIds":[]}}"""
        val sample=com.plainstride.outbound.feature.recording.RecordedLocationSample(47.67,-122.12,10.0,8.0,null,0.0,null,now.toEpochMilli(),android.os.SystemClock.elapsedRealtimeNanos())
        val snapshot=com.plainstride.outbound.feature.recording.RecordingSnapshot(sessionId="fixture-live-session",accountId="fixture-self",status=com.plainstride.outbound.feature.recording.RecordingStatus.PAUSED,startedAtEpochMilliseconds=now.toEpochMilli(),recordedAtEpochMilliseconds=now.toEpochMilli(),latestLocation=sample,track=listOf(sample))
        val launch=com.plainstride.outbound.feature.recording.RecordingLaunchConfiguration(activityEventId=eventId.takeIf{withGroup},activityEventTitle=event.name.takeIf{withGroup},voiceGuideEnabled=true,aiCoachEnabled=false)
        context.getSharedPreferences("recording_launch_fixture-self",0).edit().putString("session",snapshot.sessionId).putString("active",PlainstrideJson.encodeToString(launch)).commit()
        runBlocking { dependencies.recordingJournal().checkpoint(snapshot.copy(revision = 1), now.toEpochMilli()) }
        dependencies.liveShare().activateAccount(null);dependencies.liveShare().activateAccount("fixture-self")
        if(withGroup)runBlocking { dependencies.liveShare().joinActivityGroupRun(eventId).getOrThrow() }
        launch()
        ui.waitUntil(20_000){ui.mainClock.advanceTimeBy(250);ui.onAllNodesWithContentDescription("Resume").fetchSemanticsNodes().isNotEmpty()}
        lateinit var model:com.plainstride.outbound.feature.recording.RecordingViewModel
        scenario!!.onActivity { model=ViewModelProvider(it)[com.plainstride.outbound.feature.recording.RecordingViewModel::class.java] }
        ui.onNodeWithContentDescription("Resume").performClick()
        ui.waitUntil(10_000){ui.mainClock.advanceTimeBy(250);model.snapshot.value.status==com.plainstride.outbound.feature.recording.RecordingStatus.ACTIVE}
        return model
    }

    @Test fun fullLiveRecordingScreensPreserveSessionAcrossMapDashboardAndCamera() {
        val model=launchFullLiveRecordingFixture(withGroup=true)
        val session=model.snapshot.value.sessionId
        shown("Recovery group run")
        publicScreenshot("full-live-map-before")
        ui.onNodeWithContentDescription("Alice Chen").performClick()
        shown("Alice Chen")
        ui.waitUntil(10_000){ui.mainClock.advanceTimeBy(250);ui.onAllNodesWithContentDescription(context.getString(com.plainstride.outbound.feature.safety.R.string.voice_hold)).fetchSemanticsNodes().isNotEmpty()}
        if(context.resources.configuration.fontScale>=1.3f) {
            ui.mainClock.autoAdvance=true
            try { ui.onNodeWithContentDescription(context.getString(com.plainstride.outbound.feature.safety.R.string.voice_hold)).performScrollTo().assertIsDisplayed() }
            finally { ui.mainClock.autoAdvance=false }
        }
        publicScreenshot("full-live-participant-before")
        ui.mainClock.autoAdvance=true
        try { ui.onNodeWithContentDescription(context.getString(com.plainstride.outbound.feature.safety.R.string.voice_cancel)).performScrollTo().performClick() }
        finally { ui.mainClock.autoAdvance=false }
        ui.onNodeWithContentDescription("Activity in progress").performClick()
        publicScreenshot("full-live-expanded-before")
        ui.onNodeWithContentDescription("Activity in progress").performSemanticsAction(SemanticsActions.OnClick) { it() }
        ui.waitUntil(5_000){ui.mainClock.advanceTimeBy(250);ui.onAllNodesWithContentDescription("Show camera").fetchSemanticsNodes().isNotEmpty()}
        ui.onNodeWithContentDescription("Show camera").performClick()
        publicScreenshot("full-live-camera-before")
        ui.onNodeWithContentDescription("Show map").performClick()
        Assert.assertEquals(session,model.snapshot.value.sessionId)
        Assert.assertEquals(com.plainstride.outbound.feature.recording.RecordingStatus.ACTIVE,model.snapshot.value.status)
        ui.onNodeWithContentDescription("Hold to pause").performTouchInput { longClick(durationMillis=1100) }
        ui.waitUntil(5_000){ui.mainClock.advanceTimeBy(250);model.snapshot.value.status==com.plainstride.outbound.feature.recording.RecordingStatus.PAUSED}
        publicScreenshot("full-live-paused")
        ui.onNodeWithContentDescription("Activity in progress").performClick()
        publicScreenshot("full-live-paused-expanded")
        scenario!!.onActivity { it.lifecycleScope.launch { model.discard() } }
    }

    @Test fun acceptingRunInvitationDuringRecordingRetainsSessionAndLiveScreen() {
        val model=launchFullLiveRecordingFixture(withGroup=false)
        val session=model.snapshot.value.sessionId
        val started=model.snapshot.value.startedAtEpochMilliseconds
        val accept="/v1/social/invitations/token/fixture-direct-token/accept"
        responses[accept]=PlainstrideJson.encodeToString(AcceptedEventInvitation("fixture-direct-run"))
        context.startActivity(Intent(context,MainActivity::class.java).setData(Uri.parse("https://plainstride.ai/invite/activity/fixture-direct-token")).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP))
        shown("Join and share live map")
        ui.onNodeWithText("Review run invitation").assertDoesNotExist()
        Assert.assertFalse(requests.contains(accept))
        click("Join and share live map")
        ui.waitUntil(20_000){ui.mainClock.advanceTimeBy(250);model.state.value.launch.activityEventId=="fixture-direct-run"&&ui.onAllNodesWithContentDescription("Hold to pause").fetchSemanticsNodes().isNotEmpty()}
        Assert.assertEquals(session,model.snapshot.value.sessionId)
        Assert.assertEquals(started,model.snapshot.value.startedAtEpochMilliseconds)
        Assert.assertEquals(com.plainstride.outbound.feature.recording.RecordingStatus.ACTIVE,model.snapshot.value.status)
        Assert.assertEquals(1,requestCounts[accept])
        publicScreenshot("active-invite-accepted")
        scenario!!.onActivity { it.lifecycleScope.launch { model.discard() } }
    }

    @Test fun acceptingRunInvitationReturnsIdleRunnerToToday() {
        // A prior fixture run may have left a restored, active group share.
        dependencies.liveShare().activateAccount(null)
        dependencies.liveShare().activateAccount("fixture-self")
        directRunFixture()
        val accept = "/v1/social/invitations/token/fixture-direct-token/accept"
        val join = "/v1/live/group-runs/activity-events/fixture-direct-run"
        responses[accept] = PlainstrideJson.encodeToString(AcceptedEventInvitation("fixture-direct-run"))

        launch()
        me()
        context.startActivity(
            Intent(context, MainActivity::class.java)
                .setData(Uri.parse("https://plainstride.ai/invite/activity/fixture-direct-token"))
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP),
        )
        shown("Join and share live map")
        ui.onNodeWithText("Review run invitation").assertDoesNotExist()
        publicScreenshot("run-invitation-review")
        Assert.assertFalse(requests.contains(accept))
        Assert.assertFalse(requests.contains(join))

        click("Join and share live map")
        ui.waitUntil(20_000) {
            ui.mainClock.advanceTimeBy(500)
            ui.onAllNodes(hasContentDescription("Start") and isSelected()).fetchSemanticsNodes().isNotEmpty()
        }
        ui.onNodeWithText("Review run invitation").assertDoesNotExist()
        Assert.assertEquals(1, requestCounts[accept])
        Assert.assertEquals(1, requestCounts[join])
    }

    @Test fun scheduledInvitationOpensDetailAfterConsentAndBackReturnsToCaller() {
        // Each case owns an idle sharing coordinator, including repeated instrumentation runs.
        dependencies.liveShare().activateAccount(null)
        dependencies.liveShare().activateAccount("fixture-self")
        val base = directRunFixture()
        responses[base] = PlainstrideJson.encodeToString(SocialEvent(
            id = "fixture-direct-run", name = "Planned invitation fixture", kind = "scheduled",
            startsAt = Instant.now().plusSeconds(3600).toString(), endsAt = Instant.now().plusSeconds(7200).toString(),
            joined = true, attendeeCount = 1,
        ))
        val accept = "/v1/social/invitations/token/fixture-direct-token/accept"
        responses[accept] = PlainstrideJson.encodeToString(AcceptedEventInvitation("fixture-direct-run"))
        launch(); me()
        context.startActivity(Intent(context, MainActivity::class.java)
            .setData(Uri.parse("https://plainstride.ai/invite/activity/fixture-direct-token"))
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP))
        shown("Join and share live map")
        Assert.assertFalse(requests.contains(accept))
        ui.mainClock.autoAdvance = true
        ui.waitUntil(20_000) {
            ui.mainClock.advanceTimeBy(500)
            ui.onAllNodes(hasText("Join and share live map") and isEnabled()).fetchSemanticsNodes().isNotEmpty()
        }
        ui.onNode(hasText("Join and share live map") and isEnabled()).performClick()
        shown("Planned invitation fixture")
        ui.waitForIdle()
        Assert.assertEquals(1, requestCounts[accept])
        publicScreenshot("scheduled-invitation-detail")
        back(); shown("Me")
        ui.onNodeWithContentDescription("Settings").assertExists()
        ui.onNodeWithText("Planned invitation fixture").assertDoesNotExist()
        publicScreenshot("scheduled-invitation-back")
    }

    @Test fun weeklySeriesInvitationBindsReviewedOccurrenceWithoutMapConsent() {
        // Each case owns an idle sharing coordinator, including repeated instrumentation runs.
        dependencies.liveShare().activateAccount(null)
        dependencies.liveShare().activateAccount("fixture-self")
        val base = directRunFixture()
        val start = Instant.now().plusSeconds(3600).toString()
        val event = SocialEvent(id = "fixture-direct-run", name = "Weekly series fixture", kind = "scheduled",
            startsAt = start, endsAt = Instant.now().plusSeconds(7200).toString(), joined = true, attendeeCount = 1)
        responses[base] = PlainstrideJson.encodeToString(event)
        responses["/v1/social/invitations/token/fixture-direct-token"] = """{"kind":"scheduled","scope":"series","review":{"eventId":"fixture-direct-run","title":"Weekly series fixture","startsAt":"$start","groupName":"Fixture Run Club"}}"""
        val accept = "/v1/social/invitations/token/fixture-direct-token/accept"
        val map = "/v1/live/group-runs/activity-events/fixture-direct-run"
        responses[accept] = PlainstrideJson.encodeToString(AcceptedEventInvitation("fixture-direct-run"))
        launch(); me()
        context.startActivity(Intent(context, MainActivity::class.java)
            .setData(Uri.parse("https://plainstride.ai/invite/activity/fixture-direct-token/review"))
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP))
        shown("Fixture Run Club")
        shown("RSVP in browser")
        Assert.assertFalse(requests.contains(accept))
        Assert.assertFalse(requests.contains(map))
        publicScreenshot("weekly-series-review")
        ui.mainClock.autoAdvance = true
        ui.waitUntil(20_000) {
            ui.mainClock.advanceTimeBy(500)
            ui.onAllNodes(hasText("Join") and isEnabled()).fetchSemanticsNodes().isNotEmpty()
        }
        ui.onNode(hasText("Join") and isEnabled()).performClick()
        ui.waitUntil(20_000) {
            requestCounts[accept] == 1 && ui.onAllNodesWithText("RSVP in browser").fetchSemanticsNodes().isEmpty()
        }
        shown("Weekly series fixture")
        ui.waitForIdle()
        Assert.assertEquals(1, requestCounts[accept])
        val body = PlainstrideJson.parseToJsonElement(requireNotNull(requestBodies[accept])) as JsonObject
        Assert.assertEquals("fixture-direct-run", (body["eventId"] as? JsonPrimitive)?.content)
        Assert.assertEquals(start, (body["startsAt"] as? JsonPrimitive)?.content)
        Assert.assertFalse(requests.contains(map))
        publicScreenshot("weekly-series-exact-detail")
        back(); shown("Me")
    }

    @Test fun coldRunInvitationDeclineDoesNotJoinOrReopenAfterRecreation() {
        directRunFixture()
        launch("https://plainstride.ai/invite/activity/fixture-direct-token")
        shown("Join and share live map")
        ui.onNodeWithText("Review run invitation").assertDoesNotExist()
        Assert.assertFalse(requests.contains("/v1/social/invitations/token/fixture-direct-token/accept"))
        click("Decline")
        ui.mainClock.autoAdvance = true
        scenario!!.recreate()
        ui.mainClock.autoAdvance = false
        waitForTag("today.action_rail.group")
        ui.onNodeWithText("Join and share live map").assertDoesNotExist()
        ui.onNodeWithText("Review run invitation").assertDoesNotExist()
        Assert.assertFalse(requests.contains("/v1/social/invitations/token/fixture-direct-token/accept"))
        Assert.assertFalse(requests.contains("/v1/live/group-runs/activity-events/fixture-direct-run"))
    }

    @Test fun todayPlannedGroupKeepsWorkoutThroughControlsAndSavesBothReferences() {
        val now = Instant.now()
        val day = java.time.LocalDate.now(java.time.ZoneOffset.UTC).toString()
        val reference = com.plainstride.outbound.core.model.PerformedWorkoutReference(
            "fixture-v1", "fixture-issuance", "1", "fixture-workout", "fixture-version", true)
        val workout = com.plainstride.outbound.core.model.PlannedWorkout(
            "fixture-workout", day, com.plainstride.outbound.core.model.Modality.run,
            com.plainstride.outbound.core.model.TrainingStimulus.easyAerobic, "Fixture easy run", 1800, isKeyWorkout = false, status = "planned")
        val planning = com.plainstride.outbound.core.model.PlanningState(revision = 1,
            plan = com.plainstride.outbound.core.model.TrainingPlan("fixture-plan", "base", "template"),
            workouts = listOf(workout), planningStatus = com.plainstride.outbound.core.model.PlanningStatus.stable)
        val suggestion = com.plainstride.outbound.core.model.ActivitySuggestion(
            "fixture-exact", "Fixture easy run", com.plainstride.outbound.core.model.Modality.run,
            com.plainstride.outbound.core.model.TrainingStimulus.easyAerobic, 30, effortLabel = "Easy", intensityModel = "easy",
            why = "Fixture", steps = listOf("Run easy"), startLabel = "Start", optional = false,
            plannedWorkoutId = workout.id, performedWorkoutReference = reference)
        val envelope = com.plainstride.outbound.core.model.ActivitySuggestionEnvelope(
            "ready", "plan", "planned", suggestion, guideLine = "Easy", planningStatus = com.plainstride.outbound.core.model.PlanningStatus.stable,
            generatedAt = now.toString(), validForDate = day, validUntil = now.plusSeconds(86400).toString(),
            activityWatermark = com.plainstride.outbound.core.model.ActivityWatermark(),
            decision = com.plainstride.outbound.core.model.SuggestionDecision("fixture", emptyList(), emptyList()))
        val event = SocialEvent(id = "fixture-scheduled", name = "Recovery group run", startsAt = now.toString(),
            joined = true, canParticipate = true, status = "scheduled")
        responses["/v1/planning/state"] = PlainstrideJson.encodeToString(planning)
        responses["/v1/planning/activity-suggestion"] = PlainstrideJson.encodeToString(envelope)
        responses["/v1/social/home"] = PlainstrideJson.encodeToString(SocialHome(upcomingRuns = listOf(event)))
        responses["/v1/social/activity-events/${event.id}"] = PlainstrideJson.encodeToString(event)
        // Consent is intentionally off; merely opening group controls must not enable sharing.
        context.getSharedPreferences("group_recording_fixture-self", 0).edit().clear()
            .putBoolean("share_default_applied_${event.id}", true).commit()
        launch()
        fun chip(joined: Boolean) = ui.onNodeWithContentDescription(if (joined) "Joined · Recovery group run" else "Group · Recovery group run")
        fun waitForChip(joined: Boolean) {
            val description = if (joined) "Joined · Recovery group run" else "Group · Recovery group run"
            ui.waitUntil(20_000) { ui.mainClock.advanceTimeBy(250); ui.onAllNodesWithContentDescription(description).fetchSemanticsNodes().isNotEmpty() }
        }
        waitForChip(true)
        shown("Fixture easy run")
        // Today's picker contains sports only; its selected/accessibility state names Run.
        ui.onNode(hasContentDescription("Run") and hasAnyAncestor(hasTestTag("today.sport.selector"))).performClick()
        shown("Walk")
        ui.onAllNodesWithText("Planned").assertCountEquals(0)
        ui.onNode(hasText("Run") and isSelected()).assertExists()
        publicScreenshot("today-sports-only-picker")
        click("Bike")
        ui.mainClock.advanceTimeBy(500)
        ui.waitForIdle()
        ui.onNodeWithContentDescription("Route").assertIsNotEnabled()
        ui.onNode(hasContentDescription("Bike") and hasAnyAncestor(hasTestTag("today.sport.selector"))).performClick()
        click("Run")
        ui.mainClock.advanceTimeBy(500)
        ui.waitForIdle()
        ui.onNodeWithContentDescription("Route").assertIsEnabled()
        // Planned is a goal source. Canceling a temporary target returns to the prescription.
        ui.onNodeWithTag("today.goal.pill").performClick()
        shown("Planned")
        ui.onNode(hasText("Planned") and isSelected()).assertExists()
        ui.onAllNodesWithText("Race day").assertCountEquals(0)
        ui.onAllNodesWithText("Curated").assertCountEquals(0)
        click("Time")
        click("Cancel")
        ui.onNodeWithTag("today.goal.pill").performClick()
        shown("Planned")
        ui.onNode(hasText("Planned") and isSelected()).assertExists()
        click("Time")
        click("Done")
        shown("Fixture easy run")
        waitForChip(true)
        publicScreenshot("planned-group-manual-time")
        ui.onNodeWithTag("today.goal.pill").performClick()
        click("Free")
        shown("Set goal")
        shown("Fixture easy run")
        waitForChip(true)
        publicScreenshot("planned-group-free")
        ui.onNodeWithTag("today.goal.pill").performClick()
        click("Planned")
        publicScreenshot("planned-group-today")
        chip(true).performClick()
        shown("Share location")
        publicScreenshot("planned-group-controls")
        click("Recovery group run")
        shown("Created by")
        publicScreenshot("planned-group-details")
        back()
        waitForChip(true)
        shown("Fixture easy run")
        chip(true).performClick()
        shown("Share location")
        click("Leave")
        Assert.assertFalse(requests.contains("/v1/live/group-runs/activity-events/${event.id}"))
        back()
        waitForChip(false)
        shown("Fixture easy run")
        chip(false).performClick()
        click("Join")
        back()
        waitForChip(true)
        ui.onNode(hasContentDescription("Start with Recovery group run") and isSelected()).performClick()
        lateinit var model: com.plainstride.outbound.feature.recording.RecordingViewModel
        scenario!!.onActivity { model = ViewModelProvider(it)[com.plainstride.outbound.feature.recording.RecordingViewModel::class.java] }
        ui.waitUntil(20_000) { ui.mainClock.advanceTimeBy(250); model.state.value.launch.performedWorkoutReference != null }
        Assert.assertEquals(event.id, model.state.value.launch.activityEventId)
        Assert.assertEquals(reference, model.state.value.launch.performedWorkoutReference)
        Assert.assertEquals("Fixture easy run", model.state.value.launch.title)
        // Exercise the production Save and Room path with a qualifying synthetic recording.
        val snapshot = com.plainstride.outbound.feature.recording.RecordingSnapshot(
            sessionId = "fixture-planned-group-save", accountId = "fixture-self",
            status = com.plainstride.outbound.feature.recording.RecordingStatus.AWAITING_SAVE,
            startedAtEpochMilliseconds = now.minusSeconds(1800).toEpochMilli(), recordedAtEpochMilliseconds = now.toEpochMilli(),
            elapsedSeconds = 1800, distanceMeters = 5000.0)
        responses["/v1/activities"] = """{"id":"fixture-server-activity","clientActivityId":"fixture-planned-group-save","status":"uploaded"}"""
        val result = runBlocking { model.saveFinished(com.plainstride.outbound.feature.recording.RecordedActivityReview(snapshot, null, null, emptyList(), emptySet()), false) }
        Assert.assertTrue(result.saved)
        val saved = requireNotNull(result.activity)
        val retained = runBlocking { dependencies.activities().activity("fixture-self", saved.id) }!!
        Assert.assertEquals(event.id, retained.activityEventId)
        Assert.assertEquals(reference, retained.performedWorkoutReference)
        Assert.assertEquals(saved.id, retained.id)
        runBlocking { dependencies.activities().synchronize("fixture-self") }
        val upload = PlainstrideJson.parseToJsonElement(requireNotNull(requestBodies["/v1/activities"])) as JsonObject
        Assert.assertEquals(saved.id, (upload["clientActivityId"] as JsonPrimitive).content)
        Assert.assertEquals(event.id, (upload["activityEventId"] as JsonPrimitive).content)
        val receipt = (upload["clientData"] as JsonObject)["performedWorkoutReference"]
        Assert.assertEquals(PlainstrideJson.encodeToJsonElement(com.plainstride.outbound.core.model.PerformedWorkoutReference.serializer(), reference), receipt)
        // Complete the recording navigation animation before ActivityScenario destroys its entries.
        ui.mainClock.autoAdvance = true
        ui.waitForIdle()
    }

    @Test fun plannedSharingConsentCancelConfirmRememberAndStop() {
        val now = Instant.now()
        val eventId = "fixture-planned-consent"
        val capabilities = EventCapabilities(mapJoin = true)
        val event = SocialEvent(id = eventId, name = "Privacy planned run", startsAt = now.toString(),
            endsAt = now.plusSeconds(7200).toString(), joined = true, capabilities = capabilities)
        val run = GroupRun("fixture-planned-consent-map", "active", locationAuthorizationVersion = 1,
            creatorUserId = "fixture-self", currentUserId = "fixture-self", startedAt = now.toString(),
            expiresAt = now.plusSeconds(7200).toString(), activityEventId = eventId,
            activityEventKind = "scheduled", capabilities = capabilities,
            participants = listOf(GroupRunParticipant("self", "fixture-self", "Self", "active", joinedAt = now.toString())))
        val join = "/v1/live/group-runs/activity-events/$eventId"
        val transport = "/v1/live/group-runs/${run.id}"
        responses["/v1/social/home"] = PlainstrideJson.encodeToString(SocialHome(upcomingRuns = listOf(event)))
        responses["/v1/social/activity-events/$eventId"] = PlainstrideJson.encodeToString(event)
        responses[join] = PlainstrideJson.encodeToString(run)
        responses[transport] = PlainstrideJson.encodeToString(run)
        val stopped = run.copy(participants = run.participants.map { it.copy(status = "left") })
        responses["$transport/participants/me/leave"] = PlainstrideJson.encodeToString(stopped)
        val prefs = context.getSharedPreferences("map_consent_preferences", 0)
        prefs.edit().clear().commit()
        context.getSharedPreferences("group_recording_fixture-self", 0).edit().clear().commit()
        dependencies.liveShare().activateAccount(null)
        dependencies.liveShare().activateAccount("fixture-self")
        launch()
        val sharingSwitch = hasContentDescription("Share live location") and isToggleable()
        ui.waitUntil(20_000) { ui.mainClock.advanceTimeBy(250); ui.onAllNodes(sharingSwitch).fetchSemanticsNodes().isNotEmpty() }
        val goal = ui.onNodeWithTag("today.goal.pill")
        val goalBounds = goal.fetchSemanticsNode().boundsInRoot
        Assert.assertTrue(ui.onNode(sharingSwitch).fetchSemanticsNode().boundsInRoot.bottom <= goalBounds.top)
        ui.onNodeWithContentDescription("Minimize group run").performClick()
        publicScreenshot("planned-share-collapsed")
        val restore = ui.onNodeWithContentDescription("Group run").assertIsDisplayed()
        Assert.assertTrue(restore.fetchSemanticsNode().boundsInRoot.bottom <= goalBounds.top)
        Assert.assertEquals(goalBounds, goal.fetchSemanticsNode().boundsInRoot)
        restore.performClick()
        ui.waitUntil(10_000) {
            ui.mainClock.advanceTimeByFrame()
            ui.onAllNodes(sharingSwitch).fetchSemanticsNodes().isNotEmpty()
        }
        Assert.assertEquals(goalBounds, goal.fetchSemanticsNode().boundsInRoot)
        ui.onNode(sharingSwitch).assertIsOff().performClick()
        shown("Share live location?")
        ui.onNode(hasText("Do not show again") and isToggleable()).assertIsOff()
        publicScreenshot("planned-share-consent-unchecked")
        click("Cancel")
        ui.onNode(sharingSwitch).assertIsOff()
        Assert.assertFalse(requests.contains(join))
        Assert.assertFalse(prefs.getBoolean("map_notice_acknowledged_fixture-self", false))
        ui.onNode(sharingSwitch).performClick()
        click("Share")
        ui.waitUntil(10_000) { ui.mainClock.advanceTimeBy(250); dependencies.liveShare().isSharingEvent(eventId) }
        ui.onNode(sharingSwitch).assertIsOn()
        Assert.assertFalse(prefs.getBoolean("map_notice_acknowledged_fixture-self", false))
        publicScreenshot("planned-share-enabled")
        responses[transport] = PlainstrideJson.encodeToString(stopped)
        ui.onNode(sharingSwitch).performClick()
        ui.waitUntil(10_000) { ui.mainClock.advanceTimeBy(250); !dependencies.liveShare().groupJoining.value }
        ui.onNode(sharingSwitch).assertIsOff().performClick()
        shown("Share live location?")
        click("Do not show again")
        publicScreenshot("planned-share-consent-remember")
        responses[transport] = PlainstrideJson.encodeToString(run)
        click("Share")
        ui.waitUntil(10_000) { ui.mainClock.advanceTimeBy(250); dependencies.liveShare().isSharingEvent(eventId) }
        Assert.assertTrue(prefs.getBoolean("map_notice_acknowledged_fixture-self", false))
        responses[transport] = PlainstrideJson.encodeToString(stopped)
        ui.onNode(sharingSwitch).performClick()
        ui.waitUntil(10_000) { ui.mainClock.advanceTimeBy(250); !dependencies.liveShare().groupJoining.value }
        val joinsBefore = requestCounts[join] ?: 0
        responses[transport] = PlainstrideJson.encodeToString(run)
        ui.onNode(sharingSwitch).performClick()
        ui.waitUntil(10_000) { ui.mainClock.advanceTimeBy(250); (requestCounts[join] ?: 0) > joinsBefore }
        ui.onAllNodesWithText("Share live location?").assertCountEquals(0)
        Assert.assertTrue(dependencies.liveShare().isSharingEvent(eventId))
        // A legacy 200 without authorization must leave sharing off and allow an explicit retry.
        responses[transport] = PlainstrideJson.encodeToString(stopped)
        ui.onNode(sharingSwitch).performClick()
        ui.waitUntil(10_000) { ui.mainClock.advanceTimeBy(250); !dependencies.liveShare().groupJoining.value }
        responses[join] = PlainstrideJson.encodeToString(run.copy(locationAuthorizationVersion = null))
        ui.onNode(sharingSwitch).assertIsOff().performClick()
        shown("Could not join the live map. Try again.")
        ui.onNode(sharingSwitch).assertIsOff()
        publicScreenshot("planned-share-rejected")
        responses[join] = PlainstrideJson.encodeToString(run)
        responses[transport] = PlainstrideJson.encodeToString(run)
        ui.onNode(sharingSwitch).performClick()
        ui.waitUntil(10_000) { ui.mainClock.advanceTimeBy(250); dependencies.liveShare().isSharingEvent(eventId) }
        ui.onNode(sharingSwitch).assertIsOn()
        // Switching accounts invalidates a displayed notice and preserves only its owner's acknowledgement.
        dependencies.liveShare().activateAccount("fixture-other")
        runBlocking { dependencies.liveShare().requestActivityMapSharing(eventId).getOrThrow() }
        Assert.assertNotNull(dependencies.liveShare().mapConsent.value)
        val staleNotice = dependencies.liveShare().mapConsent.value!!
        dependencies.liveShare().activateAccount("fixture-next")
        runBlocking { dependencies.liveShare().confirmMapSharing(staleNotice, true).getOrThrow() }
        Assert.assertFalse(prefs.getBoolean("map_notice_acknowledged_fixture-other", false))
        Assert.assertTrue(prefs.getBoolean("map_notice_acknowledged_fixture-self", false))
        dependencies.liveShare().activateAccount(null)
    }

    @Test fun groupLocationLeaseClearsPinsWhenRefreshFails() = runBlocking {
        val eventId = "fixture-expiring-location"
        val now = Instant.now()
        val capabilities = EventCapabilities(mapJoin = true)
        val event = SocialEvent(id = eventId, name = "Privacy run", startsAt = now.toString(),
            endsAt = now.plusSeconds(7200).toString(), joined = true, capabilities = capabilities)
        val run = GroupRun("fixture-expiring-map", "active",locationAuthorizationVersion=1, creatorUserId = "fixture-self", currentUserId = "fixture-self",
            startedAt = now.toString(), expiresAt = now.plusSeconds(7200).toString(), activityEventId = eventId,
            activityEventKind = "scheduled", capabilities = capabilities,
            participants = listOf("fixture-self", "fixture-peer").map { id ->
                GroupRunParticipant(id, id, id, "active", now.toString(), GroupRunPoint(47.6, -122.3), GroupRunProgress(60, 100.0), now.toString())
            })
        responses["/v1/social/activity-events/$eventId"] = PlainstrideJson.encodeToString(event)
        responses["/v1/live/group-runs/activity-events/$eventId"] = PlainstrideJson.encodeToString(run)
        val transport = "/v1/live/group-runs/${run.id}"
        responses[transport] = PlainstrideJson.encodeToString(run)
        statuses[transport] = 503
        val coordinator = dependencies.liveShare()
        coordinator.activateAccount(null)
        coordinator.activateAccount("fixture-self")
        coordinator.joinActivityGroupRun(eventId).getOrThrow()
        Assert.assertTrue(coordinator.group.value!!.participants.any { it.lastLocation != null })
        withTimeout(35_000) { while (coordinator.group.value!!.participants.any { it.lastLocation != null }) delay(100) }
        Assert.assertEquals(2, coordinator.group.value!!.participants.size)
        Assert.assertTrue(coordinator.isSharingEvent(eventId))
        Assert.assertTrue(coordinator.group.value!!.participants.all { it.lastLocationAt == null && it.lastActivitySnapshot == null })
        Assert.assertTrue(requests.contains(transport))
        coordinator.activateAccount(null)
    }

    @Test fun groupLocationConsentFencesWorkoutAndClearsServerScrubsAndLeave() = runBlocking {
        val eventId = "fixture-location-event"
        val now = Instant.now()
        val capabilities = EventCapabilities(mapJoin = true)
        val event = SocialEvent(id = eventId, name = "Privacy run", startsAt = now.toString(),
            endsAt = now.plusSeconds(7200).toString(), joined = true, capabilities = capabilities)
        val run = GroupRun("fixture-location-map", "active",locationAuthorizationVersion=1, creatorUserId = "fixture-self", currentUserId = "fixture-self",
            startedAt = now.toString(), expiresAt = now.plusSeconds(7200).toString(), activityEventId = eventId,
            activityEventKind = "scheduled", capabilities = capabilities,
            participants = listOf("fixture-self", "fixture-peer").map { id ->
                GroupRunParticipant(id, id, id, "active", now.toString(), GroupRunPoint(47.6, -122.3), GroupRunProgress(60, 100.0), now.toString())
            })
        val join = "/v1/live/group-runs/activity-events/$eventId"
        val transport = "/v1/live/group-runs/${run.id}"
        val location = "$transport/participants/me/location"
        responses["/v1/social/activity-events/$eventId"] = PlainstrideJson.encodeToString(event)
        responses[join] = PlainstrideJson.encodeToString(run)
        responses[transport] = PlainstrideJson.encodeToString(run)
        responses[location] = PlainstrideJson.encodeToString(run)
        responses["$transport/participants/me/leave"] = PlainstrideJson.encodeToString(run.copy(participants = run.participants.map {
            if (it.userId == "fixture-self") it.copy(status = "left", lastLocation = null, lastLocationAt = null, lastActivitySnapshot = null) else it
        }))
        val coordinator = dependencies.liveShare()
        coordinator.activateAccount(null)
        coordinator.activateAccount("fixture-self")
        coordinator.joinActivityGroupRun(eventId).getOrThrow()
        Assert.assertEquals("{\"explicitLocationConsent\":true}", requestBodies[join])
        val point = LiveLocation(recordedAt = Instant.now().toString(), latitude = 47.6, longitude = -122.3, elapsedSeconds = 60, distanceM = 100.0)
        coordinator.updateRecording(point, null, activityEventId = "unrelated-workout")
        delay(150)
        Assert.assertFalse(requests.contains(location))
        coordinator.updateRecording(point, null, activityEventId = eventId)
        withTimeout(5_000) { while (!requests.contains(location)) delay(25) }
        val scrubbed = run.copy(participants = run.participants.map { it.copy(lastLocation = null, lastLocationAt = null, lastActivitySnapshot = null) })
        responses[transport] = PlainstrideJson.encodeToString(scrubbed)
        coordinator.groupRun(run.id).getOrThrow()
        Assert.assertTrue(coordinator.group.value!!.participants.all { it.lastLocation == null })
        coordinator.leaveGroupRun(run.id, false).getOrThrow()
        Assert.assertTrue(coordinator.group.value!!.participants.all { it.lastLocation == null && it.lastActivitySnapshot == null })
        // A stale pre-leave snapshot must not revive local consent or another runner's pin.
        responses[transport] = PlainstrideJson.encodeToString(run)
        coordinator.groupRun(run.id).getOrThrow()
        Assert.assertFalse(coordinator.isSharingEvent(eventId))
        Assert.assertTrue(coordinator.group.value!!.participants.all { it.lastLocation == null })
        coordinator.activateAccount(null)
    }

    @Test fun todayRunTogetherPreparesOnceReopensAndClosesWithoutRecreating() {
        val base = directRunFixture()
        launch()
        openDirectRunFromToday()
        shown("Start now")
        Assert.assertFalse(requests.contains("/v1/social/activity-events/adhoc"))
        ui.onNode(hasText("Share location") and isToggleable()).assertIsOff()
        publicScreenshot("run-together-start-choices")
        click("Start now")
        shown("Invite")
        shown(context.getString(com.plainstride.outbound.feature.safety.R.string.run_together_ready))
        ui.onAllNodesWithText(context.getString(com.plainstride.outbound.feature.safety.R.string.safety_group_invite)).assertCountEquals(0)
        publicScreenshot("run-together-ready")
        Assert.assertEquals(1, requestCounts["/v1/social/activity-events/adhoc"])
        Assert.assertEquals("{}", requestBodies["$base/invitations"])
        ui.onNodeWithContentDescription("Close").performClick()
        openDirectRunFromToday()
        shown("Invite")
        Assert.assertEquals(1, requestCounts["/v1/social/activity-events/adhoc"])
        val endRun = hasText("End") and !hasAnyAncestor(isDialog())
        publicScreenshot("run-together-management")
        ui.onNode(endRun).performClick()
        shown("End group run?")
        publicScreenshot("run-together-end-confirmation")
        ui.onNode(hasText("Cancel") and hasAnyAncestor(isDialog())).performClick()
        ui.waitUntil(5_000) {
            ui.mainClock.advanceTimeBy(250)
            ui.onAllNodes(isDialog()).fetchSemanticsNodes().isEmpty()
        }
        Assert.assertFalse(requests.contains("$base/close"))
        ui.onNode(endRun).performClick()
        shown("End group run?")
        ui.onNode(hasText("End group run") and hasAnyAncestor(isDialog())).performClick()
        shown(context.getString(com.plainstride.outbound.feature.safety.R.string.run_together_invite_closed))
        publicScreenshot("run-together-closed")
        ui.mainClock.advanceTimeBy(2000)
        Assert.assertEquals(1, requestCounts["/v1/social/activity-events/adhoc"])
        Assert.assertEquals(1, requestCounts["$base/close"])
        back()
        waitForTag("today.action_rail.group")
    }

    @Test fun todayRunTogetherUncheckedStartDoesNotEnableMapSharing() {
        directRunFixture()
        launch()
        openDirectRunFromToday()
        shown("Start now")
        ui.onNode(hasText("Share location") and isToggleable()).assertIsOff()
        click("Start now")
        shown("Invite")
        Assert.assertEquals(1, requestCounts["/v1/social/activity-events/adhoc"])
        Assert.assertFalse(requests.contains("/v1/live/group-runs/activity-events/fixture-direct-run"))
        val preferences = context.getSharedPreferences("group_recording_fixture-self", android.content.Context.MODE_PRIVATE)
        Assert.assertTrue(preferences.getBoolean("share_default_applied_fixture-direct-run", false))
        ui.onNode(hasText("Share location") and isToggleable()).assertIsOff()
        publicScreenshot("run-together-unchecked")
    }

    @Test fun todayRunTogetherFailureRequiresExplicitRetry() {
        directRunFixture()
        statuses["/v1/social/activity-events/adhoc"] = 503
        launch()
        openDirectRunFromToday()
        click("Start now")
        shown("Retry")
        publicScreenshot("run-together-failure")
        ui.mainClock.advanceTimeBy(3000)
        Assert.assertEquals(1, requestCounts["/v1/social/activity-events/adhoc"])
        statuses.remove("/v1/social/activity-events/adhoc")
        click("Retry")
        shown("Invite")
        publicScreenshot("run-together-retry-ready")
        Assert.assertEquals(2, requestCounts["/v1/social/activity-events/adhoc"])
    }

    @Test fun retryingGroupRecoveryBeforeStartNeverCreatesAnInvitation() {
        val base = directRunFixture()
        val lookup = "/v1/social/activity-events/open-room"
        statuses[lookup] = 503
        launch()
        openDirectRunFromToday()
        shown("Retry")
        statuses.remove(lookup)
        click("Retry")
        shown("Start now")
        Assert.assertFalse(requests.contains("/v1/social/activity-events/adhoc"))
        Assert.assertFalse(requests.contains("$base/invitations"))
    }

    @Test fun todayRunTogetherKeepsScheduledRoomOpenAfterStoppingSharing() {
        context.getSharedPreferences("map_consent_preferences", 0).edit().clear().commit()
        val eventId = "fixture-scheduled-run"
        val now = Instant.now()
        val capabilities = EventCapabilities(mapJoin = true)
        val event = SocialEvent(id = eventId, name = "Fixture Scheduled Run", status = "active",
            startsAt = now.toString(), endsAt = now.plusSeconds(3600).toString(), joined = true,
            attendeeCount = 1, capabilities = capabilities,
            participants = listOf(SocialEventParticipant(SocialPerson("fixture-self", "Fixture Self"))))
        responses["/v1/social/home"] = PlainstrideJson.encodeToString(home.copy(upcomingRuns = listOf(event)))
        responses["/v1/social/activity-events/$eventId"] = PlainstrideJson.encodeToString(event)
        context.getSharedPreferences("group_recording_fixture-self", 0).edit()
            .putString("selected_event", eventId).putBoolean("share_default_applied_$eventId", true).commit()

        val run = GroupRun("fixture-scheduled-map", "active",locationAuthorizationVersion=1, title = event.name, creatorUserId = "fixture-self",
            currentUserId = "fixture-self", startedAt = event.startsAt, expiresAt = requireNotNull(event.endsAt),
            activityEventId = eventId, activityEventKind = "scheduled", capabilities = capabilities,
            participants = listOf(GroupRunParticipant("fixture-scheduled-person", "fixture-self", "Fixture Self", "active")))
        val join = "/v1/live/group-runs/activity-events/$eventId"
        val transport = "/v1/live/group-runs/${run.id}"
        val leave = "$transport/participants/me/leave"
        responses[join] = PlainstrideJson.encodeToString(run)
        responses[transport] = PlainstrideJson.encodeToString(run)
        responses[leave] = PlainstrideJson.encodeToString(run.copy(participants = run.participants.map { it.copy(status = "left") }))

        launch()
        shown(event.name)
        openDirectRunFromToday()
        shown("Participants")
        Assert.assertFalse(requests.contains(join))
        click("Share live location")
        shown("Share live location?")
        click("Share")
        click("Stop sharing")
        shown("Share live location")
        shown(event.name)
        Assert.assertEquals(1, requestCounts[join])
        Assert.assertEquals(1, requestCounts[leave])
        Assert.assertFalse(requests.contains("/v1/social/activity-events/adhoc"))
    }

    @Test fun activityOptionsJoinGroupRunDoesNotCreateBeforeConsent() {
        launch()
        waitForTag("today.action_rail.group")
        ui.onNodeWithContentDescription("Activity options").performClick()
        click("Join group run")
        shown("Paste an invite link or scan a QR code to join a group run.")
        publicScreenshot("join-group-run-entry")
        ui.onAllNodesWithText("Start now").assertCountEquals(0)
        ui.onNodeWithText("Review invite").assertIsNotEnabled()
        ui.onNode(hasSetTextAction()).performTextInput("https://example.com/invite/activity/wrong-link")
        ui.onNodeWithText("Review invite").assertIsNotEnabled()
        ui.onNode(hasSetTextAction()).performTextReplacement("https://plainstride.ai/invite/activity/fixture-join-token")
        click("Review invite")
        shown("You’re invited to run together")
        Assert.assertFalse(requests.contains("/v1/social/activity-events/adhoc"))
        Assert.assertFalse(requests.contains("/v1/social/invitations/token/fixture-join-token/accept"))
        publicScreenshot("join-group-run-explicit-consent")
    }

    private fun scheduledRouteFixture(
        id: String = "fixture-group-route",
        group: SocialGroup? = SocialGroup("fixture-route-group", "Friends"),
    ): SocialEvent {
        val route=ActivityEventRoute("fixture-attached-route","Evening loop",listOf(EventRoutePoint(47.61,-122.33),EventRoutePoint(47.62,-122.32),EventRoutePoint(47.61,-122.33)),"generated",direction="reverse")
        val event=SocialEvent(id=id,name="Evening Group Run",startsAt=Instant.now().toString(),endsAt=Instant.now().plusSeconds(3600).toString(),joined=true,group=group,route=route)
        responses["/v1/social/activity-events/$id"]=PlainstrideJson.encodeToString(event)
        return event
    }

    @Test fun todayGroupRoutePreservesSoloAndRestoresAfterUnjoin() {
        assertTodayEventRouteRetainsSoloChoice(scheduledRouteFixture())
    }

    @Test fun todayUnlinkedActivityRoutePreservesSoloAndRestoresAfterUnjoin() {
        assertTodayEventRouteRetainsSoloChoice(scheduledRouteFixture(id = "fixture-activity-route", group = null))
    }

    private fun assertTodayEventRouteRetainsSoloChoice(event: SocialEvent) {
        launch()
        waitForTag("today.action_rail.group")
        lateinit var model:TodayRouteSelectionViewModel
        scenario!!.onActivity { model=ViewModelProvider(it)[TodayRouteSelectionViewModel::class.java] }
        ui.waitUntil(5_000) { ui.mainClock.advanceTimeBy(250); model.selection.value.accountId=="fixture-self" && model.selection.value.generation==dependencies.session().generation }
        val solo=CommunityRoute("fixture-solo","Solo loop",activityType="running",distanceM=5000.0,routeShape="loop",owner=RouteOwner("fixture-self","Fixture Self"))
        scenario!!.onActivity { val state=model.selection.value;Assert.assertTrue(model.commit(state.accountId,state.generation,solo,null,true));model.selectGroupEvent(event.id) }
        ui.waitUntil(10_000) { ui.mainClock.advanceTimeBy(250);model.selection.value.availableGroupRoute!=null }
        Assert.assertEquals(solo,model.selection.value.route)
        scenario!!.onActivity { model.useGroupRoute() }
        Assert.assertEquals(event.route!!.id,model.selection.value.planned?.candidate?.id)
        Assert.assertTrue(model.selection.value.reverse)
        scenario!!.onActivity { model.selectGroupEvent(null) }
        Assert.assertEquals(solo,model.selection.value.route)
        Assert.assertTrue(model.selection.value.reverse)
        Assert.assertNull(model.selection.value.planned)
    }

    @Test fun todayGroupRouteRetryAutoSelectsButManualRemovalStaysEmpty() {
        val event=scheduledRouteFixture()
        val path="/v1/social/activity-events/${event.id}"
        statuses[path]=503
        launch()
        waitForTag("today.action_rail.group")
        lateinit var model:TodayRouteSelectionViewModel
        scenario!!.onActivity { model=ViewModelProvider(it)[TodayRouteSelectionViewModel::class.java] }
        ui.waitUntil(5_000) { ui.mainClock.advanceTimeBy(250); model.selection.value.accountId=="fixture-self" && model.selection.value.generation==dependencies.session().generation }
        scenario!!.onActivity { model.selectGroupEvent(event.id) }
        ui.waitUntil(10_000) { ui.mainClock.advanceTimeBy(250);model.selection.value.groupRouteFailed }
        statuses.remove(path)
        scenario!!.onActivity { model.selectGroupEvent(event.id,force=true) }
        ui.waitUntil(10_000) { ui.mainClock.advanceTimeBy(250);model.selection.value.groupRouteSelected }
        scenario!!.onActivity { val state=model.selection.value;model.commit(state.accountId,state.generation,null,null,false);model.selectGroupEvent(event.id,force=true) }
        ui.waitUntil(10_000) { ui.mainClock.advanceTimeBy(250);!model.selection.value.groupRouteLoading }
        Assert.assertNull(model.selection.value.planned)
        Assert.assertFalse(model.selection.value.groupRouteSelected)
        scenario!!.onActivity { model.useGroupRoute() }
        Assert.assertNotNull(model.selection.value.planned)
        scenario!!.onActivity { model.selectGroupEvent(null) }
        Assert.assertNull(model.selection.value.planned)
    }

    @Test fun joinedGroupRestoresWithoutLocationConsentOrInvitationCreation() {
        val id="fixture-member-room"
        val event=SocialEvent(id=id,name="Friends evening run",kind="adhoc",joined=true,
            startsAt=Instant.now().toString(),endsAt=Instant.now().plusSeconds(7200).toString(),
            capabilities=EventCapabilities(mapJoin=true,directInvite=true),
            participants=listOf(SocialEventParticipant(SocialPerson("fixture-self","Fixture Self"))))
        responses["/v1/social/activity-events/$id"]=PlainstrideJson.encodeToString(event)
        context.getSharedPreferences("live_share_state",0).edit().putString("owner_account","fixture-self").putString("room_id",id).commit()
        launch()
        shown("Running together")
        openDirectRunFromToday()
        shown("Friends evening run")
        ui.onNode(hasText("Share location") and isToggleable()).assertIsOff()
        ui.onAllNodesWithText(context.getString(com.plainstride.outbound.feature.safety.R.string.run_together_invite_action)).assertCountEquals(0)
        Assert.assertFalse(requests.contains("/v1/live/group-runs/activity-events/$id"))
        Assert.assertFalse(requests.contains("/v1/social/activity-events/$id/invitations"))
        Assert.assertFalse(requests.contains("/v1/social/activity-events/adhoc"))
        publicScreenshot("run-together-member-restored-private")
    }

    @Test fun groupRunLeaveUsesTheViewedIdAndReturnsToCaller() {
        val group=GroupRun("fixture-leave-group","active",locationAuthorizationVersion=1,activityEventId="fixture-event",activityEventKind="scheduled",capabilities=com.plainstride.outbound.feature.social.EventCapabilities(),title="Leave Fixture Group",creatorUserId="fixture-self",currentUserId="fixture-self",startedAt="2026-10-30T08:00:00Z",expiresAt="2026-10-31T08:00:00Z",participants=listOf(GroupRunParticipant("fixture-participant","fixture-self","Fixture Self","active")))
        val path="/v1/live/group-runs/fixture-leave-group"
        responses[path]=PlainstrideJson.encodeToString(group)
        responses["$path/participants/me/leave"]=PlainstrideJson.encodeToString(group.copy(status="ended"))
        launch("plainstride://notification/group_run?id=fixture-leave-group")
        shown("Leave Fixture Group")
        val label=context.getString(com.plainstride.outbound.feature.safety.R.string.safety_group_leave)
        click(label)
        ui.waitUntil(10_000){ui.mainClock.advanceTimeBy(500);ui.onAllNodesWithContentDescription("Me").fetchSemanticsNodes().isNotEmpty()}
        Assert.assertTrue(requests.contains("$path/participants/me/leave"))
    }

    @Test fun socialFeedRefreshFailureIsManualOnlyAndRetainsCachedPosts() {
        launch(); me()
        ui.onNodeWithContentDescription("Social").performClick(); click("Feed")
        shown("Fixture Morning Run")
        lateinit var social: SocialViewModel
        val feedback = java.util.Collections.synchronizedList(mutableListOf<SocialMessage>())
        scenario!!.onActivity { activity ->
            social = ViewModelProvider(activity)["shared_social_fixture-self", SocialViewModel::class.java]
            activity.lifecycleScope.launch { social.messages.collect { feedback.add(it) } }
        }
        ui.waitUntil(10_000) { !social.state.value.refreshing }
        statuses["/v1/social/home"] = 503
        fun refreshAndWait(manual: Boolean) {
            val previous = requestCounts["/v1/social/home"] ?: 0
            scenario!!.onActivity { if (manual) social.refreshFeed() else social.refresh() }
            ui.waitUntil(10_000) {
                ui.mainClock.advanceTimeBy(100)
                (requestCounts["/v1/social/home"] ?: 0) > previous && !social.state.value.refreshing
            }
        }
        refreshAndWait(manual = false)
        Assert.assertTrue(feedback.isEmpty())
        Assert.assertTrue(social.state.value.home.posts.any { it.id == post.id })
        ui.onNodeWithText("Showing saved Social activity").assertDoesNotExist()
        refreshAndWait(manual = true)
        ui.waitUntil(5_000) { feedback.size == 1 }
        Assert.assertEquals(SocialMessage.FEED_REFRESH_FAILED, feedback.single())
        shown("Fixture Morning Run")
        publicScreenshot("social-feed-refresh-failure")
        statuses.remove("/v1/social/home")
        refreshAndWait(manual = true)
        Assert.assertEquals(1, feedback.size)
        Assert.assertTrue(social.state.value.home.posts.any { it.id == post.id })
    }

    @Test fun historicalIndoorWorkoutShowsMaplessFeedAndDetail() {
        val indoorPost = post.copy(activity = requireNotNull(post.activity).copy(isIndoor = true, indoorArea = null))
        responses["/v1/social/home"] = PlainstrideJson.encodeToString(SocialHome(posts = listOf(indoorPost)))
        launch(); me()
        ui.onNodeWithContentDescription("Social").performClick()
        click("Feed")
        shown("Indoor workout")
        ui.onAllNodesWithText("Indoor workout").onLast().assertIsDisplayed()
        ui.onAllNodesWithText("No route data").assertCountEquals(0)
        publicScreenshot("historical-indoor-feed")
        scenario!!.close()
        scenario = null
        launch("plainstride://notification/post?id=fixture-post")
        shown("Fixture Morning Run")
        shown("Indoor workout")
        ui.onAllNodesWithText("Indoor workout").onFirst().assertIsDisplayed()
        ui.onAllNodesWithText("No route data").assertCountEquals(0)
        publicScreenshot("historical-indoor-detail")
    }

    @Test fun indoorWorkoutShowsApproximateAreaInFeedAndDetail() {
        val activity = requireNotNull(post.activity).copy(
            isIndoor = true,
            indoorArea = com.plainstride.outbound.core.model.activity.IndoorWorkoutArea(
                south = 47.66, north = 47.68, west = -122.14, east = -122.11,
            ),
            photos = listOf(com.plainstride.outbound.feature.social.ActivityPhoto(
                id = "missing-indoor-photo", thumbnailUrl = "/v1/activity-photos/missing-indoor-photo",
            )),
        )
        responses["/v1/social/home"] = PlainstrideJson.encodeToString(
            SocialHome(posts = listOf(post.copy(activity = activity))),
        )
        launch(); me()
        ui.onNodeWithContentDescription("Social").performClick()
        click("Feed")
        shown("Indoor workout")
        shown("Approximate area")
        publicScreenshot("indoor-workout-feed")
        scenario!!.close()
        scenario = null
        launch("plainstride://notification/post?id=fixture-post")
        shown("Fixture Morning Run")
        shown("Approximate area")
        publicScreenshot("indoor-workout-detail")
    }

    @Test fun socialQuickRefreshPublishesConnectionsToMeFromTheSameCache() {
        launch(); me()
        val added=SocialPerson("new-person","New Connection")
        responses["/v1/social/connections"]=PlainstrideJson.encodeToString(ConnectionsResponse(listOf(
            ConnectionDto("fixture-connection","accepted","outgoing",SocialPerson("roster-person","Roster Contact")),
            ConnectionDto("new-connection","accepted","outgoing",added),
        )))
        lateinit var social: SocialViewModel
        scenario!!.onActivity { social=ViewModelProvider(it)["shared_social_fixture-self",SocialViewModel::class.java] }
        runBlocking { social.refreshActiveNow() }
        shown("New")
        runBlocking {
            val cached=dependencies.social().observeHome("fixture-self",context.resources.configuration.locales[0].toLanguageTag()).first() as CachedSocialHome.Available
            Assert.assertTrue(cached.value.connections.any{it.id==added.id && it.relationship=="accepted"})
            Assert.assertTrue(cached.value.posts.any{it.id==post.id})
        }
        ui.onNodeWithContentDescription("Social").performClick(); click("People"); shown("New Connection")
        me(); shown("New")
    }

    @Test fun foregroundPushRefreshesAcceptanceBadgeAndConnectionWhileStayingOnMe() {
        launch(); me()
        responses["/v1/social/notifications"]=PlainstrideJson.encodeToString(InboxResponse(listOf(
            InboxNotification("accepted-notice","connectionAccepted","new-connection","Connection accepted",createdAt="2026-10-31T08:00:00Z"),
        )))
        responses["/v1/social/connections"]=PlainstrideJson.encodeToString(ConnectionsResponse(listOf(
            ConnectionDto("new-connection","accepted","outgoing",SocialPerson("new-person","New Connection")),
        )))
        com.plainstride.outbound.notifications.InboxUpdates.changes.tryEmit(Unit)
        shown("New")
        ui.waitUntil(10_000){ui.mainClock.advanceTimeBy(500); ui.onAllNodes(hasContentDescription("Notification Center") and hasText("1")).fetchSemanticsNodes().isNotEmpty()}
        ui.onNode(hasContentDescription("Notification Center") and hasText("1")).assertExists()
        responses["/v1/social/notifications/read-all"]="{}"
        ui.onNodeWithContentDescription("Notification Center").performClick(); shown("Connection accepted")
        ui.waitUntil(10_000){requests.contains("/v1/social/notifications/read-all")}
        responses["/v1/social/notifications"]=PlainstrideJson.encodeToString(InboxResponse(listOf(
            InboxNotification("accepted-notice","connectionAccepted","new-connection","Connection accepted",readAt="2026-10-31T09:00:00Z",createdAt="2026-10-31T08:00:00Z"),
        )))
        back(); shown("New")
        ui.onNodeWithContentDescription("Notification Center").assert(hasText("1").not())
    }

    @Test fun foregroundPollRecoversAcceptanceBadgeWithoutPushCallback() {
        launch(); me()
        responses["/v1/social/notifications"]=PlainstrideJson.encodeToString(InboxResponse(listOf(
            InboxNotification("accepted-notice","connectionAccepted",message="Connection accepted",createdAt="2026-10-31T08:00:00Z"),
        )))
        ui.mainClock.advanceTimeBy(31_000)
        ui.waitUntil(10_000){ui.mainClock.advanceTimeBy(500);ui.onAllNodes(hasContentDescription("Notification Center") and hasText("1")).fetchSemanticsNodes().isNotEmpty()}
        // The acceptance counts because it is unread, even though it is informational.
        ui.onNode(hasContentDescription("Notification Center") and hasText("1")).assertExists()
    }

    @Test fun pagedConnectionsPublishToMeAndRemainWhenAnotherConsumerRefreshes() {
        val locale=context.resources.configuration.locales[0].toLanguageTag()
        responses["/v1/social/connections"]=PlainstrideJson.encodeToString(ConnectionsResponse(listOf(
            ConnectionDto("fixture-connection","accepted","outgoing",SocialPerson("roster-person","Roster Contact")),
        ),"next"))
        responses["/v1/social/connections?cursor=next"]=PlainstrideJson.encodeToString(ConnectionsResponse(listOf(
            ConnectionDto("new-connection","accepted","outgoing",SocialPerson("new-person","New Connection")),
        )))
        launch(); me()
        runBlocking { dependencies.social().loadConnections("fixture-self",locale,"next").getOrThrow() }
        shown("New")
        runBlocking {
            dependencies.social().refreshConnections("fixture-self",locale,0).getOrThrow()
            val cached=dependencies.social().observeHome("fixture-self",locale).first() as CachedSocialHome.Available
            Assert.assertEquals(setOf("roster-person","new-person"),cached.value.connections.map{it.id}.toSet())
            Assert.assertNull(cached.value.connectionNextCursor)
            Assert.assertTrue(cached.value.posts.any{it.id==post.id})
        }
    }

    @Test fun meConnectionAvatarOpensProfileAndBackReturnsDirectlyToMe() {
        val contact=SocialPerson("roster-person","Roster Contact",relationshipDetails=SocialRelationship("fixture-connection","accepted","outgoing"))
        responses["/v1/social/users/roster-person/profile"]=PlainstrideJson.encodeToString(ProfileResponse(contact))
        gatedPath="/v1/social/users/roster-person/profile"; gate=CountDownLatch(1)
        launch(); me(); click("Roster"); shown("Profile"); shown("Roster Contact")
        ui.waitUntil(10_000){requests.contains(gatedPath)}
        gate!!.countDown()
        scenario!!.recreate(); shown("Profile")
        back(); shown("Roster"); ui.onNodeWithContentDescription("Settings").assertExists()
        click("Roster"); shown("Profile")
        ui.onNodeWithContentDescription("Back").performClick(); shown("Roster")
        ui.onNodeWithContentDescription("Settings").assertExists()
    }

    @Test fun liveParticipantCardKeepsVoiceAvailableWithoutGpsAndClosesDuringCapture() {
        launch()
        var closed=false
        scenario!!.onActivity { activity -> activity.setContent {
            com.plainstride.outbound.core.designsystem.PlainstrideTheme {
                androidx.compose.foundation.layout.Box(androidx.compose.ui.Modifier.fillMaxSize().background(androidx.compose.material3.MaterialTheme.colorScheme.background).padding(16.dp)) {
                    ParticipantVoiceCardContent(VoicePerson("fixture-peer","Alexandra Montgomery"),speaking=true,onClose={closed=true},
                        location={ParticipantLocationDetails("fixture-peer",null)}) {
                        androidx.compose.foundation.layout.Row(verticalAlignment=androidx.compose.ui.Alignment.CenterVertically) {
                            androidx.compose.material3.Text("Recording…",androidx.compose.ui.Modifier.weight(1f))
                            InlineVoiceMic(true,false,false,{"fixture-capture"},{_,_,_->},{},{})
                        }
                    }
                }
            }
        } }
        shown("Alexandra Montgomery");shown("Not sharing location");shown("Recording…")
        ui.onNodeWithContentDescription("Speaking").assertIsDisplayed()
        publicScreenshot("live-participant-card")
        ui.onNodeWithContentDescription(context.getString(com.plainstride.outbound.feature.safety.R.string.voice_cancel)).performClick()
        ui.runOnIdle { Assert.assertTrue(closed) }
    }

}
