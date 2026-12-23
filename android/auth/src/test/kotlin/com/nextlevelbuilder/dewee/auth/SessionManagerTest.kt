package com.nextlevelbuilder.dewee.auth

import com.nextlevelbuilder.dewee.core.TokenResponse
import com.nextlevelbuilder.dewee.network.AuthApi
import com.nextlevelbuilder.dewee.network.RelayError
import java.io.IOException
import java.net.ConnectException
import java.net.SocketTimeoutException
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class SessionManagerTest {
    private var clock = 0L
    private val store = MemoryTokenStore()
    private val server = RotatingAuthServer()

    private var accountClears = 0

    private fun session() =
        SessionManager(store, server, "synthetic-mobile-client", now = { clock }, clearAccountState = { accountClears++ })

    @Test
    fun concurrentCallersShareOneRefresh() = runTest {
        store.save(StoredTokens("dfa_0", server.validRefresh, accessExpiresAtMs = 0, scope = "workspaces chat"))
        clock = 10_000
        val session = session()

        val results = (1..20).map { async { session.accessToken() } }.awaitAll()

        assertEquals(1, server.refreshCalls)
        assertEquals(setOf("dfa_1"), results.toSet())
        assertEquals(SessionState.SignedIn, session.state.value)
        assertEquals(server.validRefresh, store.load()?.refreshToken)
    }

    @Test
    fun concurrentUnauthorizedRetriesDoNotReplayTheRotatedToken() = runTest {
        store.save(StoredTokens("dfa_0", server.validRefresh, accessExpiresAtMs = Long.MAX_VALUE, scope = ""))
        val session = session()

        val results = (1..5).map { async { session.refreshAfterUnauthorized("dfa_0") } }.awaitAll()

        assertEquals(1, server.refreshCalls)
        assertEquals(setOf("dfa_1"), results.toSet())
        assertEquals(SessionState.SignedIn, session.state.value)
    }

    @Test
    fun replayedRefreshSignsOutAndClearsTheDevice() = runTest {
        store.save(StoredTokens("dfa_0", "dfr_SYNTHETIC_already_used", accessExpiresAtMs = 0, scope = ""))
        clock = 10_000
        val session = session()

        assertNull(session.accessToken())

        assertEquals(SessionState.SignedOut(SignOutReason.REVOKED), session.state.value)
        assertNull(store.load())
        assertNull(session.accessToken())
        assertEquals(1, server.refreshCalls)
    }

    @Test
    fun networkFailureDuringRefreshKeepsTheSignIn() = runTest {
        store.save(StoredTokens("dfa_0", server.validRefresh, accessExpiresAtMs = 0, scope = ""))
        clock = 10_000
        server.offline = true
        val session = session()

        val error = runCatching { session.accessToken() }.exceptionOrNull()

        assertTrue(error is RelayError.Network)
        assertEquals(SessionState.SignedIn, session.state.value)
        assertEquals(server.validRefresh, store.load()?.refreshToken)
    }

    @Test
    fun unreadableRefreshAnswerNeverResendsTheSpentToken() = runTest {
        store.save(StoredTokens("dfa_0", server.validRefresh, accessExpiresAtMs = 0, scope = ""))
        clock = 10_000
        server.malformed = true
        val session = session()

        assertNull(session.accessToken())
        assertNull(session.accessToken())

        assertEquals(1, server.refreshCalls)
        assertNull(store.load())
        assertEquals(SessionState.SignedOut(SignOutReason.REVOKED), session.state.value)
    }

    @Test
    fun lostRefreshAnswerNeverReplaysTheMaybeRotatedToken() = runTest {
        store.save(StoredTokens("dfa_0", server.validRefresh, accessExpiresAtMs = 0, scope = ""))
        clock = 10_000
        server.answerLost = true
        val session = session()

        assertNull(session.accessToken())
        assertNull(session.accessToken())

        assertEquals(1, server.refreshCalls)
        assertNull(store.load())
        assertEquals(1, accountClears)
        assertEquals(SessionState.SignedOut(SignOutReason.REVOKED), session.state.value)
        // The relay never saw a replay, so it did not revoke the family.
        assertNotEquals("revoked", server.validRefresh)
    }

    @Test
    fun signInOverAStoredOneRevokesItAndClearsAccountState() = runTest {
        store.save(StoredTokens("dfa_0", "dfr_SYNTHETIC_previous", accessExpiresAtMs = Long.MAX_VALUE, scope = ""))
        val session = session()

        session.completeSignIn("dfc_SYNTHETIC", "verifier", "https://app.example.invalid/auth/callback")

        assertEquals(listOf("dfr_SYNTHETIC_previous"), server.revoked)
        assertEquals(1, accountClears)
        assertEquals(server.validRefresh, store.load()?.refreshToken)
        assertEquals(SessionState.SignedIn, session.state.value)
    }

    @Test
    fun firstSignInHasNothingToRevoke() = runTest {
        session().completeSignIn("dfc_SYNTHETIC", "verifier", "https://app.example.invalid/auth/callback")
        assertTrue(server.revoked.isEmpty())
        assertEquals(0, accountClears)
    }

    @Test
    fun freshTokenIsServedWithoutRefreshing() = runTest {
        store.save(StoredTokens("dfa_0", server.validRefresh, accessExpiresAtMs = 1_000_000, scope = ""))
        assertEquals("dfa_0", session().accessToken())
        assertEquals(0, server.refreshCalls)
    }

    @Test
    fun signInStoresTokensAndSignOutRevokesThem() = runTest {
        val session = session()
        assertEquals(SessionState.SignedOut(SignOutReason.NEVER_SIGNED_IN), session.state.value)

        session.completeSignIn("dfc_SYNTHETIC", "verifier", "https://app.example.invalid/auth/callback")
        assertEquals(SessionState.SignedIn, session.state.value)
        val issued = requireNotNull(store.load())
        assertEquals(900_000L, issued.accessExpiresAtMs)

        session.signOut()
        assertEquals(SessionState.SignedOut(SignOutReason.USER), session.state.value)
        assertNull(store.load())
        assertEquals(listOf(issued.refreshToken), server.revoked)
    }

    @Test
    fun signOutSucceedsLocallyWhenRevokeCannotReachTheServer() = runTest {
        store.save(StoredTokens("dfa_0", server.validRefresh, accessExpiresAtMs = Long.MAX_VALUE, scope = ""))
        server.offline = true
        val session = session()
        session.signOut()
        assertNull(store.load())
        assertEquals(SessionState.SignedOut(SignOutReason.USER), session.state.value)
    }

    @Test
    fun signInCancelledAfterTheServerSpentTheCodeStillKeepsItsTokens() = runTest {
        server.answerDelayMs = 100
        val session = session()
        val screen = launch { session.completeSignIn("dfc_SYNTHETIC", "verifier", "https://app.example.invalid/auth/callback") }
        advanceTimeBy(50)
        assertNotEquals("dfr_SYNTHETIC_0", server.validRefresh)

        screen.cancelAndJoin()

        assertEquals(server.validRefresh, store.load()?.refreshToken)
        assertEquals(SessionState.SignedIn, session.state.value)
    }

    @Test
    fun signInCancelledWhileReplacingAStoredOneStillRevokesTheOldOne() = runTest {
        store.save(StoredTokens("dfa_0", "dfr_SYNTHETIC_previous", accessExpiresAtMs = Long.MAX_VALUE, scope = ""))
        server.answerDelayMs = 100
        val session = session()
        val screen = launch { session.completeSignIn("dfc_SYNTHETIC", "verifier", "https://app.example.invalid/auth/callback") }
        advanceTimeBy(50)

        screen.cancelAndJoin()

        assertEquals(1, accountClears)
        assertEquals(listOf("dfr_SYNTHETIC_previous"), server.revoked)
        assertEquals(server.validRefresh, store.load()?.refreshToken)
    }

    @Test
    fun refreshCancelledAfterTheRotationKeepsTheNewPairSoTheNextOneIsNoReplay() = runTest {
        store.save(StoredTokens("dfa_0", server.validRefresh, accessExpiresAtMs = 0, scope = ""))
        server.answerDelayMs = 100
        val session = session()
        val screen = launch { session.accessToken() }
        advanceTimeBy(75)

        screen.cancelAndJoin()

        assertEquals("dfr_SYNTHETIC_1", store.load()?.refreshToken)
        clock = 1_000_000
        assertEquals("dfa_2", session.accessToken())
        assertEquals(SessionState.SignedIn, session.state.value)
    }

    @Test
    fun signOutCancelledByItsScreenStillRevokesOnTheServer() = runTest {
        store.save(StoredTokens("dfa_0", server.validRefresh, accessExpiresAtMs = Long.MAX_VALUE, scope = ""))
        server.revokeDelayMs = 100
        val session = session()
        val screen = launch { session.signOut() }
        advanceTimeBy(50)
        assertNull(store.load())

        screen.cancelAndJoin()

        assertEquals(listOf("dfr_SYNTHETIC_0"), server.revoked)
    }

    /** Behaves like the relay: rotates on every refresh and refuses a used refresh token. */
    private class RotatingAuthServer : AuthApi {
        var validRefresh = "dfr_SYNTHETIC_0"
        var refreshCalls = 0
        var offline = false
        var malformed = false
        var answerLost = false

        /** Time between the server issuing a pair and its answer arriving here. */
        var answerDelayMs = 0L
        var revokeDelayMs = 0L
        val revoked = mutableListOf<String>()
        private var generation = 0

        override suspend fun exchange(code: String, codeVerifier: String, redirectUri: String, clientId: String): TokenResponse =
            rotate().also { delay(answerDelayMs) }

        override suspend fun refresh(refreshToken: String, clientId: String): TokenResponse {
            refreshCalls++
            delay(50)
            if (offline) throw RelayError.Network("req", ConnectException("offline"), mayHaveReachedServer = false)
            if (refreshToken != validRefresh) {
                validRefresh = "revoked"
                throw RelayError.Server(401, "token_revoked", "The refresh token was already used; sign in again.", null, "req")
            }
            if (answerLost) {
                rotate()
                throw RelayError.Network("req", SocketTimeoutException("read timed out"))
            }
            if (malformed) {
                rotate()
                throw RelayError.Malformed("req", null)
            }
            return rotate().also { delay(answerDelayMs) }
        }

        override suspend fun revoke(token: String, clientId: String) {
            delay(revokeDelayMs)
            if (offline) throw RelayError.Network("req", IOException("offline"))
            revoked += token
        }

        private fun rotate(): TokenResponse {
            generation++
            validRefresh = "dfr_SYNTHETIC_$generation"
            return TokenResponse("dfa_$generation", "Bearer", 900, validRefresh, 2_592_000, "workspaces chat")
        }
    }

    private class MemoryTokenStore : TokenStore {
        private var tokens: StoredTokens? = null

        override fun load(): StoredTokens? = tokens

        override fun save(tokens: StoredTokens) {
            this.tokens = tokens
        }

        override fun clear() {
            tokens = null
        }
    }
}
