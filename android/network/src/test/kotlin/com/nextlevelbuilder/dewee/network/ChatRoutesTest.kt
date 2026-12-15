package com.nextlevelbuilder.dewee.network

import java.net.SocketTimeoutException
import java.net.UnknownHostException
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ChatRoutesTest {
    private val relay = FakeRelay()
    private val client = RelayClient(relay.transport(), StaticTokens("dfa_SYNTHETIC_a"))

    @Test
    fun sessionsAsksForOnePageOfTheMembersOwnChats() = runBlocking {
        relay.on("workspaces/ws_1/sessions", FakeRelay.Answer.Body(200, FakeRelay.fixture("fixtures/http/sessions-ok.json")))
        val list = client.sessions("ws_1", limit = 50)
        assertEquals(2, list.sessions.size)
        val sent = relay.requests.single().request
        assertEquals("GET", sent.method)
        assertEquals("50", sent.url.queryParameter("limit"))
        assertEquals("0", sent.url.queryParameter("offset"))
        assertEquals("Bearer dfa_SYNTHETIC_a", sent.header("Authorization"))
    }

    @Test
    fun historyPostsTheSessionAndOmitsAnAbsentCursor() = runBlocking {
        relay.on(
            "workspaces/ws_1/chat/history",
            FakeRelay.Answer.Body(200, FakeRelay.fixture("fixtures/http/chat-history-ok.json")),
            FakeRelay.Answer.Body(200, FakeRelay.fixture("fixtures/http/chat-history-ok.json")),
        )
        client.chatHistory("ws_1", ChatHistoryRequest(sessionKey = "s1", limit = 200))
        client.chatHistory("ws_1", ChatHistoryRequest(sessionKey = "s1", cursor = "200", limit = 200))
        assertEquals(
            listOf("""{"session_key":"s1","limit":200}""", """{"session_key":"s1","cursor":"200","limit":200}"""),
            relay.requests.map { it.body },
        )
        assertEquals("POST", relay.requests[0].request.method)
    }

    @Test
    fun abortNamesTheChatAndItsRun() = runBlocking {
        relay.on("workspaces/ws_1/chat/abort", FakeRelay.Answer.Body(200, FakeRelay.fixture("fixtures/http/chat-abort-ok.json")))
        assertTrue(client.chatAbort("ws_1", ChatAbortRequest(sessionKey = "s1", runId = "run_1")).aborted)
        assertEquals("""{"session_key":"s1","run_id":"run_1"}""", relay.requests.single().body)
    }

    @Test
    fun unauthorizedHistoryRefreshesOnceAndRepeatsTheSameBody() = runBlocking {
        relay.on(
            "workspaces/ws_1/chat/history",
            FakeRelay.Answer.Body(401, """{"error":{"code":"unauthorized","message":"expired"}}"""),
            FakeRelay.Answer.Body(200, FakeRelay.fixture("fixtures/http/chat-history-ok.json")),
        )
        val tokens = StaticTokens("dfa_SYNTHETIC_old", fresh = "dfa_SYNTHETIC_new")
        RelayClient(relay.transport(), tokens).chatHistory("ws_1", ChatHistoryRequest(sessionKey = "s1"))
        assertEquals(1, tokens.refreshes)
        assertEquals(relay.requests[0].body, relay.requests[1].body)
        assertEquals("Bearer dfa_SYNTHETIC_new", relay.requests[1].request.header("Authorization"))
    }

    @Test
    fun streamHandleCarriesTheRequestIdSentOnEveryAttempt() = runBlocking {
        relay.on(
            "workspaces/ws_1/chat/stream",
            FakeRelay.Answer.Body(401, """{"error":{"code":"unauthorized","message":"expired"}}"""),
            FakeRelay.Answer.Body(200, FakeRelay.fixture("fixtures/sse/stream-text-ok.sse"), contentType = "text/event-stream"),
        )
        val handle = RelayClient(relay.transport(), StaticTokens("dfa_SYNTHETIC_old", fresh = "dfa_SYNTHETIC_new"))
            .openChatStream("ws_1", ChatTurn("hi"))
        handle.events.toList()
        assertTrue(RequestTracingInterceptor.isRequestId(handle.requestId))
        assertEquals(
            listOf(handle.requestId, handle.requestId),
            relay.requests.map { it.request.header(RequestTracingInterceptor.REQUEST_ID) },
        )
    }

    @Test
    fun streamThatNeverLeftTheDeviceIsReportedAsNotSent() = runBlocking {
        relay.on("workspaces/ws_1/chat/stream", FakeRelay.Answer.Fail(UnknownHostException("synthetic")))
        val error = runCatching { client.chatStream("ws_1", ChatTurn("hi")).toList() }.exceptionOrNull()
        assertTrue("got $error", error is RelayError.Network)
        assertFalse((error as RelayError.Network).mayHaveReachedServer)
    }

    @Test
    fun streamThatTimedOutMayHaveReachedTheServer() = runBlocking {
        relay.on("workspaces/ws_1/chat/stream", FakeRelay.Answer.Fail(SocketTimeoutException("synthetic")))
        val error = runCatching { client.chatStream("ws_1", ChatTurn("hi")).toList() }.exceptionOrNull()
        assertTrue("got $error", error is RelayError.Network && error.mayHaveReachedServer)
    }
}
