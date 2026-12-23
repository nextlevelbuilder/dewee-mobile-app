package com.nextlevelbuilder.dewee.auth

import com.nextlevelbuilder.dewee.network.AccessTokenSource
import com.nextlevelbuilder.dewee.network.AuthApi
import com.nextlevelbuilder.dewee.network.RelayError
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

sealed interface SessionState {
    data object SignedIn : SessionState

    data class SignedOut(val reason: SignOutReason) : SessionState
}

enum class SignOutReason {
    /** Nothing stored on this device yet. */
    NEVER_SIGNED_IN,

    /** The person signed out here. */
    USER,

    /**
     * The server ended the sign-in (revoked, expired, or a refresh replay elsewhere), or a refresh
     * may have rotated the pair without the answer arriving, so the stored one can no longer be used.
     */
    REVOKED,
}

/**
 * Owns the stored sign-in. The relay rotates refresh tokens and treats a second use of one as a
 * replay that revokes the whole sign-in, so every refresh runs under one [Mutex] and the rotated
 * pair is persisted before the lock is released, and a refresh token that may have reached the
 * server is never sent again: a definitive refusal, an unreadable answer, or a connection lost
 * after the request left the device all end the sign-in here. Only a failure that provably never
 * reached the server (offline, DNS, connect) keeps it.
 *
 * A request that spends a one-time code or refresh token runs to its stored result even when the
 * caller is cancelled (a rotation, a closed screen, a switched workspace): the server has issued a
 * pair by then, and dropping it would lose the sign-in.
 *
 * [clearAccountState] runs whenever the signed-in account may change (sign-out, a sign-in that
 * ended, or a new sign-in replacing a stored one); per-account caches must be cleared there so no
 * data crosses accounts.
 */
class SessionManager(
    private val store: TokenStore,
    private val api: AuthApi,
    private val clientId: String,
    private val now: () -> Long = System::currentTimeMillis,
    private val refreshWindowMs: Long = 60_000,
    private val clearAccountState: () -> Unit = {},
) : AccessTokenSource {
    private val mutex = Mutex()
    private val mutableState = MutableStateFlow<SessionState>(
        if (store.load() != null) SessionState.SignedIn else SessionState.SignedOut(SignOutReason.NEVER_SIGNED_IN),
    )
    val state: StateFlow<SessionState> = mutableState.asStateFlow()

    /**
     * Stores a new sign-in. One already stored here is replaced: its account state is cleared and
     * its refresh token revoked (best effort) so the old sign-in is not left live on the server.
     * Cancelling the caller does not interrupt it: the code is spent once it is sent.
     */
    suspend fun completeSignIn(code: String, codeVerifier: String, redirectUri: String) = withContext(NonCancellable) {
        val response = api.exchange(code, codeVerifier, redirectUri, clientId)
        val replaced = mutex.withLock {
            val held = store.load()
            if (held != null) clearAccountState()
            store.save(StoredTokens.from(response, now()))
            mutableState.value = SessionState.SignedIn
            held
        }
        if (replaced != null) revokeQuietly(replaced.refreshToken)
    }

    override suspend fun accessToken(): String? {
        val tokens = store.load() ?: return null
        if (!tokens.expiresWithin(now(), refreshWindowMs)) return tokens.accessToken
        return refresh(seenAccessToken = tokens.accessToken)
    }

    override suspend fun refreshAfterUnauthorized(rejected: String): String? = refresh(seenAccessToken = rejected)

    /**
     * Refreshes unless another caller already rotated the pair while this one waited: then the
     * newer access token is returned and the old refresh token is never sent again.
     */
    private suspend fun refresh(seenAccessToken: String): String? = mutex.withLock {
        val current = store.load() ?: return@withLock null
        if (current.accessToken != seenAccessToken && !current.expiresWithin(now(), refreshWindowMs)) {
            return@withLock current.accessToken
        }
        // The lock is awaited cancellably; from here the refresh token may be spent, so finish.
        withContext(NonCancellable) { rotate(current) }
    }

    private suspend fun rotate(current: StoredTokens): String? {
        val response = try {
            api.refresh(current.refreshToken, clientId)
        } catch (e: RelayError.Server) {
            if (!e.endsSignIn) throw e
            endSignIn()
            return null
        } catch (e: RelayError.Malformed) {
            // The server answered, so it has already rotated the pair; the old refresh token is
            // spent and sending it again would be a replay. Start over instead.
            endSignIn()
            return null
        } catch (e: RelayError.Network) {
            if (!e.mayHaveReachedServer) throw e
            // The relay may have rotated the pair and the answer was lost; resending the old
            // refresh token would be a replay that revokes the sign-in everywhere. Start over.
            endSignIn()
            return null
        }
        store.save(StoredTokens.from(response, now()))
        return response.accessToken
    }

    private fun endSignIn() {
        store.clear()
        clearAccountState()
        mutableState.value = SessionState.SignedOut(SignOutReason.REVOKED)
    }

    /**
     * Forgets the sign-in here first, then asks the server to revoke it (best effort). Cancelling
     * the caller does not stop it halfway, which would leave the sign-in live on the server.
     */
    suspend fun signOut() = withContext(NonCancellable) {
        val tokens = mutex.withLock {
            val held = store.load()
            store.clear()
            clearAccountState()
            mutableState.value = SessionState.SignedOut(SignOutReason.USER)
            held
        }
        if (tokens != null) revokeQuietly(tokens.refreshToken)
    }

    private suspend fun revokeQuietly(refreshToken: String) {
        try {
            api.revoke(refreshToken, clientId)
        } catch (e: RelayError) {
            // Local tokens are already gone; the server expires the family on its own schedule.
        }
    }
}
