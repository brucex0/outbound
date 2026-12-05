package com.plainstride.outbound.feature.social

import kotlinx.coroutines.runBlocking
import okhttp3.OkHttpClient
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.junit.Assert.assertEquals
import org.junit.Test
import java.util.concurrent.TimeUnit

class EventInvitationRequestTest {
    @Test fun genericInvitationOmitsRecipient() = verifyRequest(EventInviteBody(), "{}")

    @Test fun targetedInvitationIncludesRecipient() = verifyRequest(
        EventInviteBody("fixture-contact"),
        """{"recipientUserId":"fixture-contact"}""",
    )

    private fun verifyRequest(body: EventInviteBody, expectedJson: String) = runBlocking {
        MockWebServer().use { server ->
            server.enqueue(MockResponse().setResponseCode(201).setHeader("Content-Type", "application/json")
                .setBody("""{"id":"fixture-invitation","token":"fixture-token"}"""))
            val client = OkHttpClient()
            try {
                val api = createSocialApi(server.url("/").toString(), client)
                assertEquals(201, api.inviteEvent("Bearer fixture-access", "fixture-event", body).code())
                val request = requireNotNull(server.takeRequest(5, TimeUnit.SECONDS))
                assertEquals("POST", request.method)
                assertEquals("/v1/social/activity-events/fixture-event/invitations", request.path)
                assertEquals(expectedJson, request.body.readUtf8())
            } finally {
                client.connectionPool.evictAll()
                client.dispatcher.executorService.shutdown()
            }
        }
    }
}
