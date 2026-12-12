package com.plainstride.outbound.core.network

import kotlinx.coroutines.runBlocking
import okhttp3.OkHttpClient
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.junit.Assert.*
import org.junit.Test

class GarminConnectionStatusTest {
    @Test fun linkedAccountReadDoesNotAdvertiseIosImportCapability() = runBlocking {
        val server = MockWebServer()
        server.start()
        try {
            server.enqueue(MockResponse().setHeader("Content-Type", "application/json").setBody("""{"connected":true,"available":false,"activityImportEnabled":false,"lastImportedAt":"2026-12-12T10:00:00Z"}"""))
            val response = createAccountApi(server.url("/").toString(), OkHttpClient()).garminStatus("Bearer fixture")
            assertTrue(response.body()!!.connected)
            assertEquals("2026-12-12T10:00:00Z", response.body()!!.lastImportedAt)
            val request = server.takeRequest()
            assertEquals("GET", request.method)
            assertEquals("/v1/integrations/garmin/status", request.path)
            assertNull(request.getHeader("X-Plainstride-Garmin-Capability"))
        } finally { server.shutdown() }
    }
    @Test fun unlinkedAccountDoesNotBecomeAConnection() = runBlocking {
        val server = MockWebServer()
        server.start()
        try {
            server.enqueue(MockResponse().setHeader("Content-Type", "application/json").setBody("""{"connected":false,"available":false}"""))
            val response = createAccountApi(server.url("/").toString(), OkHttpClient()).garminStatus("Bearer fixture")
            assertFalse(response.body()!!.connected)
            assertNull(response.body()!!.lastImportedAt)
        } finally { server.shutdown() }
    }
}
