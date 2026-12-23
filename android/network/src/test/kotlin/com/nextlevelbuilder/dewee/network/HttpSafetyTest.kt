package com.nextlevelbuilder.dewee.network

import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.async
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

/** What the HTTP client may never do on its own: follow a redirect, repeat a write, outlive its caller. */
class HttpSafetyTest {
    private suspend fun failure(block: suspend () -> Unit): Throwable? = runCatching { block() }.exceptionOrNull()

    @Test
    fun redirectIsAnErrorAndNothingIsSentToTheOtherHost() = runBlocking {
        LocalServer { LocalServer.http(200, "{}") }.use { other ->
            LocalServer { LocalServer.http(307, "", "Location: http://127.0.0.1:${other.port}/elsewhere") }.use { relay ->
                val errors = listOf(
                    failure { RelayAuthApi(relay.transport()).refresh("dfr_SYNTHETIC", "client") },
                    failure { relay.client().workspaces() },
                    failure { relay.client().chatStream("ws_1", ChatTurn("hi")).toList() },
                )
                errors.forEach { assertEquals(307, (it as? RelayError.Server)?.status) }
                assertEquals(3, relay.requests.size)
                assertEquals(emptyList<String>(), other.requests.toList())
            }
        }
    }

    @Test
    fun writeTheServerPutOffIsNotRepeated() = runBlocking {
        LocalServer { LocalServer.http(503, "", "Retry-After: 0") }.use { relay ->
            val error = failure { relay.client().chatStream("ws_1", ChatTurn("hi")).toList() }
            assertEquals(503, (error as? RelayError.Server)?.status)
            assertEquals(1, relay.requests.size)
        }
    }

    @Test
    fun writeLostOnAReusedConnectionIsSentOnceAndReadsAsUnknown() = runBlocking {
        val workspaces = FakeRelay.fixture("fixtures/http/workspaces-ok.json")
        LocalServer { if (it.startsWith("GET")) LocalServer.http(200, workspaces) else null }.use { relay ->
            val client = relay.client()
            client.workspaces()
            val error = failure { client.chatAbort("ws_1", ChatAbortRequest("s1")) }
            assertTrue("got $error", error is RelayError.Network && error.mayHaveReachedServer)
            assertEquals(1, relay.requests.count { it.startsWith("POST") })
        }
    }

    @Test
    fun cancelledCallerStopsWaitingAndSeesACancellation() = runBlocking {
        val received = CountDownLatch(1)
        val release = CountDownLatch(1)
        LocalServer {
            received.countDown()
            release.await(20, TimeUnit.SECONDS)
            null
        }.use { relay ->
            val seen = CompletableDeferred<Throwable?>()
            val job = launch(Dispatchers.Default) { seen.complete(failure { relay.client().workspaces() }) }
            withContext(Dispatchers.IO) { assertTrue(received.await(10, TimeUnit.SECONDS)) }
            val ended = withTimeoutOrNull(5_000) { job.cancelAndJoin() }
            release.countDown()
            assertNotNull("the call outlived its caller", ended)
            val error = seen.await()
            assertTrue("got $error", error is CancellationException)
        }
    }

    /** The relay has already rotated the pair, so dropping the answer would lose the sign-in. */
    @Test
    fun refreshedPairReachesACallerThatWasCancelledMeanwhile() = runBlocking {
        val received = CountDownLatch(1)
        val release = CountDownLatch(1)
        LocalServer {
            received.countDown()
            release.await(20, TimeUnit.SECONDS)
            LocalServer.http(200, FakeRelay.fixture("fixtures/http/auth-exchange-ok.json"))
        }.use { relay ->
            val saved = CompletableDeferred<String?>()
            val job = launch(Dispatchers.Default) {
                saved.complete(runCatching { RelayAuthApi(relay.transport()).refresh("dfr_SYNTHETIC", "client") }.getOrNull()?.refreshToken)
            }
            withContext(Dispatchers.IO) { assertTrue(received.await(10, TimeUnit.SECONDS)) }
            job.cancel()
            release.countDown()
            assertNotNull(saved.await())
        }
    }

    @Test
    fun turnIsNotReopenedAfterThePersonLeftDuringARefresh() = runBlocking {
        val relay = FakeRelay()
        relay.on(
            "workspaces/ws_1/chat/stream",
            FakeRelay.Answer.Body(401, """{"error":{"code":"unauthenticated","message":"expired"}}"""),
            FakeRelay.Answer.Body(200, FakeRelay.fixture("fixtures/sse/stream-text-ok.sse"), contentType = "text/event-stream"),
        )
        val refreshing = CompletableDeferred<Unit>()
        val refreshed = CompletableDeferred<Unit>()
        val tokens = object : AccessTokenSource {
            override suspend fun accessToken() = "dfa_SYNTHETIC_old"

            override suspend fun refreshAfterUnauthorized(rejected: String) = withContext(NonCancellable) {
                refreshing.complete(Unit)
                refreshed.await()
                "dfa_SYNTHETIC_new"
            }
        }
        val turn = async(Dispatchers.Default) { RelayClient(relay.transport(), tokens).chatStream("ws_1", ChatTurn("hi")).toList() }
        refreshing.await()
        turn.cancel()
        refreshed.complete(Unit)
        turn.join()
        assertEquals(1, relay.requests.size)
    }

    @Test
    fun quietStreamWaitsLongerThanAPlainCall() = runBlocking {
        val waits = mutableMapOf<String, Int>()
        val relay = FakeRelay()
        relay.on("workspaces", FakeRelay.Answer.Body(200, FakeRelay.fixture("fixtures/http/workspaces-ok.json")))
        relay.on(
            "workspaces/ws_1/chat/stream",
            FakeRelay.Answer.Body(200, FakeRelay.fixture("fixtures/sse/stream-text-ok.sse"), contentType = "text/event-stream"),
        )
        val http = RelayTransport.defaultHttpClient().newBuilder().addInterceptor { chain ->
            waits[chain.request().url.pathSegments.last()] = chain.readTimeoutMillis()
            chain.proceed(chain.request())
        }.addInterceptor(relay).build()
        val client = RelayClient(RelayTransport(FakeRelay.BASE_URL.toHttpUrl(), http), StaticTokens("dfa_SYNTHETIC_a"))
        client.workspaces()
        client.chatStream("ws_1", ChatTurn("hi")).toList()
        assertEquals(mapOf("workspaces" to 30_000, "stream" to 90_000), waits)
    }

    @Test
    fun streamFrameWithoutAnEndIsCutOffAndManySmallOnesAreNot() = runBlocking {
        val relay = FakeRelay()
        val frame = "event: message.delta\r\ndata: {\"delta\":\"${"a".repeat(1000)}\"}\r\n\r\n"
        val end = FakeRelay.fixture("fixtures/sse/stream-text-ok.sse")
        relay.on(
            "workspaces/ws_1/chat/stream",
            FakeRelay.Answer.Body(200, frame.repeat(2000) + end, contentType = "text/event-stream"),
            FakeRelay.Answer.Body(200, "event: message.delta\ndata: " + "a".repeat(2 * 1024 * 1024) + "\n\n" + end, contentType = "text/event-stream"),
        )
        val client = RelayClient(relay.transport(), StaticTokens("dfa_SYNTHETIC_a"))
        assertTrue(client.chatStream("ws_1", ChatTurn("hi")).toList().size > 2000)
        val error = failure { client.chatStream("ws_1", ChatTurn("hi")).toList() }
        assertTrue("got $error", error is RelayError.Network && error.mayHaveReachedServer)
    }

    @Test
    fun pathSegmentThatWouldNameAnotherRouteIsNeverSent() {
        val relay = FakeRelay()
        val client = RelayClient(relay.transport(), StaticTokens("dfa_SYNTHETIC_a"))
        listOf("", " ", ".", "..").forEach { id ->
            assertThrows(IllegalArgumentException::class.java) { runBlocking { client.capabilities(id) } }
        }
        assertEquals("a%2F..%2Fb", relay.transport().url("workspaces", "a/../b").encodedPathSegments.last())
        assertEquals("%252e%252e", relay.transport().url("workspaces", "%2e%2e").encodedPathSegments.last())
        assertFalse(relay.requests.isNotEmpty())
    }
}
