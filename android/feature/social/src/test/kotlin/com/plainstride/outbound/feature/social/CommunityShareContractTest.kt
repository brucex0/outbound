package com.plainstride.outbound.feature.social

import kotlinx.coroutines.runBlocking
import okhttp3.OkHttpClient
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.junit.Assert.*
import org.junit.Test

class CommunityShareContractTest {
    @Test fun previewCarriesAuthenticationAndKeepsPendingSeparateFromJoin() = runBlocking {
        val server=MockWebServer()
        server.start()
        try {
            val api=createSocialApi(server.url("/").toString(),OkHttpClient())
            server.enqueue(MockResponse().setHeader("Content-Type","application/json").setBody("""{"groupId":"fixture","name":"Fixture club","joinPolicy":"request","membershipStatus":"pending"}"""))
            val preview=api.previewCommunity("Bearer fixture-auth","fixture-token").body()!!
            assertEquals("pending",preview.membershipStatus)
            val read=server.takeRequest()
            assertEquals("GET",read.method)
            assertEquals("/invite/community/fixture-token/preview",read.path)
            assertEquals("Bearer fixture-auth",read.getHeader("Authorization"))
            assertEquals(1,server.requestCount)
            server.enqueue(MockResponse().setHeader("Content-Type","application/json").setBody("""{"status":"pending"}"""))
            assertEquals("pending",api.joinCommunity("Bearer fixture-auth","fixture-token").body()!!.status)
            val join=server.takeRequest()
            assertEquals("POST",join.method)
            assertEquals("/invite/community/fixture-token/join",join.path)
        } finally { server.shutdown() }
    }
}
