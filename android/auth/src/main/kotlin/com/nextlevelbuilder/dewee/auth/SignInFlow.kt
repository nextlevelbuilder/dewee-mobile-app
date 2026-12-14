package com.nextlevelbuilder.dewee.auth

import java.security.SecureRandom
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull

/**
 * The OAuth client this build signs in as. The relay has no mobile client yet (dewee#4256), so a
 * build without a client id reports [isConfigured] false and the app explains that instead of
 * starting a sign-in that the server would refuse.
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
    fun start(launcher: BrowserLauncher, scopes: List<String> = DEFAULT_SCOPES): PendingSignIn {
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
        val url = redirect.toHttpUrlOrNull() ?: return SignInCallback.Rejected
        val expected = config.redirectUri.toHttpUrlOrNull() ?: return SignInCallback.Rejected
        val sameTarget = url.scheme == expected.scheme && url.host == expected.host &&
            url.port == expected.port && url.encodedPath == expected.encodedPath
        if (!sameTarget) return SignInCallback.Rejected
        if (!constantTimeEquals(url.queryParameter("state"), pending.state)) return SignInCallback.Rejected
        url.queryParameter("error")?.let { return SignInCallback.Refused(it) }
        val code = url.queryParameter("code")?.takeIf { it.isNotBlank() } ?: return SignInCallback.Rejected
        return SignInCallback.Code(code)
    }

    private fun constantTimeEquals(a: String?, b: String): Boolean =
        a != null && java.security.MessageDigest.isEqual(a.toByteArray(), b.toByteArray())

    companion object {
        val DEFAULT_SCOPES = listOf("workspaces", "chat")
    }
}
