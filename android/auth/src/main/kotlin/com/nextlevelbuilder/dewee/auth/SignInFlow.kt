package com.nextlevelbuilder.dewee.auth

import java.security.SecureRandom
import java.util.concurrent.atomic.AtomicReference
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull

/**
 * The OAuth client this build signs in as (`dewee-android` on staging). A build without a client id
 * or https redirect reports [isConfigured] false and the app explains that instead of starting a
 * sign-in that the server would refuse.
 */
data class OAuthClientConfig(
    val authorizeUrl: HttpUrl,
    val clientId: String,
    /** An https Universal Link / App Link; custom schemes are not used. */
    val redirectUri: String,
) {
    val isConfigured: Boolean
        get() = clientId.isNotBlank() && redirectUri.toHttpUrlOrNull()?.isHttps == true && authorizeUrl.isHttps
}

/** Kept in memory only for the duration of one sign-in. */
class PendingSignIn internal constructor(
    val state: String,
    val codeVerifier: String,
    val authorizeUrl: HttpUrl,
) {
    override fun toString(): String = "PendingSignIn(authorizeUrl=${authorizeUrl.host})"
}

sealed interface SignInCallback {
    data class Code(val code: String) : SignInCallback

    /** The server sent `error=`; the person may simply have cancelled. */
    data class Refused(val error: String) : SignInCallback

    /** Not our redirect, or `state` did not match: possible login CSRF, ignore the code. */
    data object Rejected : SignInCallback
}

/** Opens the authorize page in the system browser (Custom Tabs on Android). */
fun interface BrowserLauncher {
    fun open(url: HttpUrl)
}

class SignInFlow(
    private val config: OAuthClientConfig,
    private val random: SecureRandom = SecureRandom(),
) {
    fun start(scopes: List<String> = DEFAULT_SCOPES, launcher: BrowserLauncher): PendingSignIn {
        check(config.isConfigured) { "No mobile OAuth client is configured for this build." }
        val verifier = Pkce.newVerifier(random)
        val state = Pkce.randomToken(random)
        val url = config.authorizeUrl.newBuilder()
            .addQueryParameter("response_type", "code")
            .addQueryParameter("client_id", config.clientId)
            .addQueryParameter("redirect_uri", config.redirectUri)
            .addQueryParameter("code_challenge", Pkce.challenge(verifier))
            .addQueryParameter("code_challenge_method", Pkce.METHOD)
            .addQueryParameter("state", state)
            .addQueryParameter("scope", scopes.joinToString(" "))
            .build()
        val pending = PendingSignIn(state, verifier, url)
        launcher.open(url)
        return pending
    }

    fun handleRedirect(redirect: String, pending: PendingSignIn): SignInCallback {
        // Strict and identical on both platforms: the raw callback text before `?` must equal the
        // registered redirect exactly. HttpUrl lowercases the host and fills in the default port, so
        // the check runs on the raw string before parsing. A fragment is refused.
        if (redirect.substringBefore('?') != config.redirectUri || '#' in redirect) return SignInCallback.Rejected
        val url = redirect.toHttpUrlOrNull() ?: return SignInCallback.Rejected
        // A repeated state, code or error is ambiguous (possible injection): refuse it, as iOS does.
        if (listOf("state", "code", "error").any { url.queryParameterValues(it).size > 1 }) return SignInCallback.Rejected
        if (!constantTimeEquals(url.queryParameter("state"), pending.state)) return SignInCallback.Rejected
        url.queryParameter("error")?.let { return SignInCallback.Refused(it) }
        val code = url.queryParameter("code")?.takeIf { it.isNotBlank() } ?: return SignInCallback.Rejected
        return SignInCallback.Code(code)
    }

    private fun constantTimeEquals(a: String?, b: String): Boolean =
        a != null && java.security.MessageDigest.isEqual(a.toByteArray(), b.toByteArray())

    companion object {
        /**
         * Exactly what the shipped screens read and decide: chats, plus `work` for approvals,
         * questions and tasks. A screen that needs another scope adds it here with the screen, and
         * a sign-in made before then reports the group as `scope_required`. Never `computer`.
         */
        val DEFAULT_SCOPES = listOf("workspaces", "chat", "work")
    }
}

/**
 * Holds the one sign-in in progress. A redirect may arrive twice (or race a second attempt), so
 * [take] hands a pending sign-in to exactly one caller, and an attempt older than [ttlMs] is
 * dropped so a stale `state` can never be completed later.
 */
class PendingSignInSlot(
    private val now: () -> Long = System::currentTimeMillis,
    private val ttlMs: Long = DEFAULT_TTL_MS,
) {
    private class Entry(val pending: PendingSignIn, val startedAtMs: Long)

    private val slot = AtomicReference<Entry?>(null)

    fun put(pending: PendingSignIn) = slot.set(Entry(pending, now()))

    /** The live attempt, or null when there is none or it expired. */
    fun peek(): PendingSignIn? {
        val entry = slot.get() ?: return null
        if (now() - entry.startedAtMs > ttlMs) {
            slot.compareAndSet(entry, null)
            return null
        }
        return entry.pending
    }

    /** Removes [pending] if it is still the live attempt; false means another caller took it. */
    fun take(pending: PendingSignIn): Boolean {
        val entry = slot.get() ?: return false
        return entry.pending === pending && slot.compareAndSet(entry, null)
    }

    companion object {
        const val DEFAULT_TTL_MS: Long = 10 * 60 * 1000
    }
}
