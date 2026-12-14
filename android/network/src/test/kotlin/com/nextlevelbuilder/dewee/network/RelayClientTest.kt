package com.nextlevelbuilder.dewee.network

import com.nextlevelbuilder.dewee.core.ChatStreamEvent
import java.io.IOException
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

class RelayClientTest {
    private val relay = FakeRelay()
    private val transport = relay.transport()

    @Test
    fun everyCallCarriesRequestIdAndTraceparentAndOnlyResourcesCarryBearer() = runBlocking {
        relay.on("meta", FakeRelay.Answer.Body(200, FakeRelay.fixture("fixtures/http/meta-ok.json")))
        relay.on("workspaces", FakeRelay.Answer.Body(200, FakeRelay.fixture("fixtures/http/workspaces-ok.json")))
        relay.on("auth/refresh", FakeRelay.Answer.Body(200, FakeRelay.fixture("fixtures/http/auth-refresh-ok.json")))
        val client = RelayClient(transport, StaticTokens("dfa_SYNTHETIC_a"))

        client.meta()
        client.workspaces()
        RelayAuthApi(transport).refresh("dfr_SYNTHETIC_r", "client")

        assertEquals(3, relay.requests.size)
        relay.requests.forEach {
            val id = it.request.header(RequestTracingInterceptor.REQUEST_ID).orEmpty()
            assertTrue("request id $id", RequestTracingInterceptor.isRequestId(id))
            val trace = it.request.header(RequestTracingInterceptor.TRACEPARENT).orEmpty()
            assertTrue("traceparent $trace", RequestTracingInterceptor.TRACEPARENT_PATTERN.matches(trace))
        }
        assertNotEquals(
            relay.requests[0].request.header(RequestTracingInterceptor.REQUEST_ID),
            relay.requests[1].request.header(RequestTracingInterceptor.REQUEST_ID),
        )
        assertNull(relay.requests[0].request.header("Authorization"))
        assertEquals("Bearer dfa_SYNTHETIC_a", relay.requests[1].request.header("Authorization"))
        assertNull(relay.requests[2].request.header("Authorization"))
    }

    @Test
    fun errorEnvelopeBecomesTypedErrorWithTheSentRequestId() = runBlocking {
        relay.on(
            "workspaces",
            FakeRelay.Answer.Body(503, """{"error":{"code":"runtime_unavailable","message":"later","retry_after_seconds":5}}"""),
        )
        val client = RelayClient(transport, StaticTokens("dfa_SYNTHETIC_a"))
        try {
            client.workspaces()
            fail("expected an error")
        } catch (e: RelayError.Server) {
            assertEquals(503, e.status)
            assertEquals("runtime_unavailable", e.code)
            assertEquals(5L, e.retryAfterSeconds)
            assertEquals(relay.requests.single().request.header(RequestTracingInterceptor.REQUEST_ID), e.requestId)
        }
    }

    @Test
    fun ioFailureIsANetworkErrorAndUnreadableBodyIsMalformed() = runBlocking {
        relay.on("meta", FakeRelay.Answer.Fail(IOException("offline")), FakeRelay.Answer.Body(200, "<html>"))
        val client = RelayClient(transport, StaticTokens(null))
        assertTrue(runCatching { client.meta() }.exceptionOrNull() is RelayError.Network)
        assertTrue(runCatching { client.meta() }.exceptionOrNull() is RelayError.Malformed)
    }

    @Test
    fun networkErrorTellsWhetherTheRequestMayHaveReachedTheServer() = runBlocking {
        relay.on(
            "auth/refresh",
            FakeRelay.Answer.Fail(java.net.ConnectException("refused")),
            FakeRelay.Answer.Fail(java.net.SocketTimeoutException("read timed out")),
        )
        val api = RelayAuthApi(transport)
        val unsent = runCatching { api.refresh("dfr_SYNTHETIC_r", "client") }.exceptionOrNull()
        val maybeSent = runCatching { api.refresh("dfr_SYNTHETIC_r", "client") }.exceptionOrNull()
        assertTrue("got $unsent", unsent is RelayError.Network && !unsent.mayHaveReachedServer)
        assertTrue("got $maybeSent", maybeSent is RelayError.Network && maybeSent.mayHaveReachedServer)
    }

    @Test
    fun unauthorizedResourceRefreshesOnceAndRetries() = runBlocking {
        relay.on(
            "workspaces/ws_1/capabilities",
            FakeRelay.Answer.Body(401, """{"error":{"code":"unauthorized","message":"expired"}}"""),
            FakeRelay.Answer.Body(200, FakeRelay.fixture("fixtures/http/capabilities-ok.json")),
        )
        val tokens = StaticTokens("dfa_SYNTHETIC_old", fresh = "dfa_SYNTHETIC_new")
        val caps = RelayClient(transport, tokens).capabilities("ws_1")
        assertEquals(1, tokens.refreshes)
        assertEquals("Bearer dfa_SYNTHETIC_new", relay.requests.last().request.header("Authorization"))
        assertTrue(caps.isUsable("chat"))
    }

    @Test
    fun signedOutSourceNeverCallsTheServer() = runBlocking {
        val result = runCatching { RelayClient(transport, StaticTokens(null)).workspaces() }
        assertTrue(result.exceptionOrNull() is RelayError.SignedOut)
        assertTrue(relay.requests.isEmpty())
    }

    @Test
    fun chatStreamDecodesTheSharedFixtureInOrder() = runBlocking {
        relay.on(
            "workspaces/ws_1/chat/stream",
            FakeRelay.Answer.Body(200, FakeRelay.fixture("fixtures/sse/stream-unknown-optional-field.sse"), contentType = "text/event-stream"),
        )
        val events = RelayClient(transport, StaticTokens("dfa_SYNTHETIC_a"))
            .chatStream("ws_1", ChatTurn(message = "Xin chào"))
            .toList()
        assertEquals(
            listOf(
                ChatStreamEvent.Started("run_synthetic_0001", "sess_synthetic_0001", "super-agent"),
                ChatStreamEvent.Skipped("future.event"),
                ChatStreamEvent.Delta("ok"),
                ChatStreamEvent.Completed("Xin chào! Synthetic reply."),
            ),
            events,
        )
        val sent = relay.requests.single()
        assertEquals("""{"message":"Xin chào"}""", sent.body)
        assertEquals("Bearer dfa_SYNTHETIC_a", sent.request.header("Authorization"))
    }

    @Test
    fun streamThatClosesWithoutTerminalFrameReportsIt() = runBlocking {
        relay.on(
            "workspaces/ws_1/chat/stream",
            FakeRelay.Answer.Body(200, "event: message.delta\ndata: {\"delta\":\"x\"}\n\n", contentType = "text/event-stream"),
        )
        val events = RelayClient(transport, StaticTokens("dfa_SYNTHETIC_a")).chatStream("ws_1", ChatTurn("hi")).toList()
        assertEquals(listOf(ChatStreamEvent.Delta("x"), ChatStreamEvent.closedWithoutEnd()), events)
    }

    @Test
    fun streamRefusedBeforeItOpensThrowsTheTypedError() = runBlocking {
        relay.on("workspaces/ws_1/chat/stream", FakeRelay.Answer.Body(404, """{"error":{"code":"client_unavailable","message":"off"}}"""))
        val error = runCatching {
            RelayClient(transport, StaticTokens("dfa_SYNTHETIC_a")).chatStream("ws_1", ChatTurn("hi")).toList()
        }.exceptionOrNull()
        assertTrue("got $error", error is RelayError.Server && error.code == "client_unavailable")
    }

    @Test
    fun unauthorizedStreamRefreshesOnceAndReopens() = runBlocking {
        relay.on(
            "workspaces/ws_1/chat/stream",
            FakeRelay.Answer.Body(401, """{"error":{"code":"unauthorized","message":"expired"}}"""),
            FakeRelay.Answer.Body(200, FakeRelay.fixture("fixtures/sse/stream-unknown-optional-field.sse"), contentType = "text/event-stream"),
        )
        val tokens = StaticTokens("dfa_SYNTHETIC_old", fresh = "dfa_SYNTHETIC_new")
        val events = RelayClient(transport, tokens).chatStream("ws_1", ChatTurn("hi")).toList()

        assertEquals(1, tokens.refreshes)
        assertEquals(ChatStreamEvent.Completed("Xin chào! Synthetic reply."), events.last())
        assertEquals(listOf("Bearer dfa_SYNTHETIC_old", "Bearer dfa_SYNTHETIC_new"), relay.requests.map { it.request.header("Authorization") })
        assertEquals(listOf("""{"message":"hi"}""", """{"message":"hi"}"""), relay.requests.map { it.body })
    }

    @Test
    fun streamRefusedAgainAfterRefreshSurfacesTheErrorWithoutLooping() = runBlocking {
        val unauthorized = FakeRelay.Answer.Body(401, """{"error":{"code":"unauthorized","message":"expired"}}""")
        relay.on("workspaces/ws_1/chat/stream", unauthorized, unauthorized)
        val tokens = StaticTokens("dfa_SYNTHETIC_old", fresh = "dfa_SYNTHETIC_new")
        val error = runCatching { RelayClient(transport, tokens).chatStream("ws_1", ChatTurn("hi")).toList() }.exceptionOrNull()

        assertTrue("got $error", error is RelayError.Server && error.status == 401)
        assertEquals(1, tokens.refreshes)
        assertEquals(2, relay.requests.size)
    }

    @Test
    fun unauthorizedStreamWhenRefreshEndsTheSignInIsSignedOut() = runBlocking {
        relay.on("workspaces/ws_1/chat/stream", FakeRelay.Answer.Body(401, """{"error":{"code":"unauthorized","message":"revoked"}}"""))
        val error = runCatching {
            RelayClient(transport, StaticTokens("dfa_SYNTHETIC_old", fresh = null)).chatStream("ws_1", ChatTurn("hi")).toList()
        }.exceptionOrNull()
        assertTrue("got $error", error is RelayError.SignedOut)
        assertEquals(1, relay.requests.size)
    }

    @Test
    fun exchangeSendsTheAuthorizationCodeGrant() = runBlocking {
        relay.on("auth/exchange", FakeRelay.Answer.Body(200, FakeRelay.fixture("fixtures/http/auth-refresh-ok.json")))
        RelayAuthApi(transport).exchange("dfc_SYNTHETIC", "verifier", "https://app.example.invalid/cb", "client")
        val body = relay.requests.single().body.orEmpty()
        assertTrue(body, body.contains("\"grant_type\":\"authorization_code\""))
        assertTrue(body, body.contains("\"code_verifier\":\"verifier\""))
    }

    @Test
    fun refreshReplayAnswerEndsTheSignIn() = runBlocking {
        relay.on("auth/refresh", FakeRelay.Answer.Body(401, FakeRelay.fixture("fixtures/http/error-refresh-replay-revoked.json")))
        val error = runCatching { RelayAuthApi(transport).refresh("dfr_SYNTHETIC_old", "client") }.exceptionOrNull()
        assertTrue(error is RelayError.Server && error.code == "token_revoked" && error.endsSignIn)
    }

    @Test
    fun plainHttpBaseUrlIsRefused() {
        val result = runCatching {
            RelayTransport(okhttp3.HttpUrl.Builder().scheme("http").host("relay.example.invalid").build(), okhttp3.OkHttpClient())
        }
        assertTrue(result.exceptionOrNull() is IllegalArgumentException)
    }

    @Test
    fun tokenAnswerThatIsNotBearerIsMalformed() = runBlocking {
        relay.on("auth/exchange", FakeRelay.Answer.Body(200, FakeRelay.fixture("fixtures/http/auth-reject-token-type.json")))
        val error = runCatching { RelayAuthApi(transport).exchange("dfc_SYNTHETIC", "v", "https://app.example.invalid/cb", "c") }.exceptionOrNull()
        assertTrue("got $error", error is RelayError.Malformed)
    }
}
