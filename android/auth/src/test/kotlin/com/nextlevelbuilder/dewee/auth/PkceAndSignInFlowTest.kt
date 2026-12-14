package com.nextlevelbuilder.dewee.auth

import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class PkceAndSignInFlowTest {
    private val config = OAuthClientConfig(
        authorizeUrl = "https://relay.example.invalid/oauth/client/authorize".toHttpUrl(),
        clientId = "synthetic-mobile-client",
        redirectUri = "https://app.example.invalid/auth/callback",
    )

    @Test
    fun challengeMatchesTheRfc7636AppendixBVector() {
        assertEquals(
            "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM",
            Pkce.challenge("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"),
        )
    }

    @Test
    fun verifiersAreFreshAndWellFormed() {
        val a = Pkce.newVerifier()
        assertEquals(43, a.length)
        assertNotEquals(a, Pkce.newVerifier())
        assertTrue(runCatching { Pkce.challenge("too-short") }.isFailure)
    }

    @Test
    fun authorizeUrlCarriesS256ChallengeStateAndDefaultScopes() {
        var opened: HttpUrl? = null
        val pending = SignInFlow(config).start { opened = it }
        val url = requireNotNull(opened)
        assertEquals(pending.authorizeUrl, url)
        assertEquals("code", url.queryParameter("response_type"))
        assertEquals("S256", url.queryParameter("code_challenge_method"))
        assertEquals(Pkce.challenge(pending.codeVerifier), url.queryParameter("code_challenge"))
        assertEquals(pending.state, url.queryParameter("state"))
        assertEquals("workspaces chat", url.queryParameter("scope"))
        assertEquals(config.redirectUri, url.queryParameter("redirect_uri"))
        assertFalse(url.toString().contains(pending.codeVerifier))
    }

    @Test
    fun redirectIsAcceptedOnlyWithMatchingStateAndTarget() {
        val flow = SignInFlow(config)
        val pending = flow.start {}
        val base = config.redirectUri
        assertEquals(SignInCallback.Code("dfc_SYNTHETIC"), flow.handleRedirect("$base?code=dfc_SYNTHETIC&state=${pending.state}", pending))
        assertEquals(SignInCallback.Rejected, flow.handleRedirect("$base?code=dfc_SYNTHETIC&state=forged", pending))
        assertEquals(SignInCallback.Rejected, flow.handleRedirect("$base?code=dfc_SYNTHETIC", pending))
        assertEquals(
            SignInCallback.Rejected,
            flow.handleRedirect("https://evil.example.invalid/auth/callback?code=x&state=${pending.state}", pending),
        )
        assertEquals(SignInCallback.Rejected, flow.handleRedirect("dewee://auth/callback?code=x&state=${pending.state}", pending))
        assertEquals(
            SignInCallback.Refused("access_denied"),
            flow.handleRedirect("$base?error=access_denied&state=${pending.state}", pending),
        )
    }

    @Test
    fun unconfiguredClientCannotStartSignIn() {
        val missing = config.copy(clientId = "")
        assertFalse(missing.isConfigured)
        assertFalse(config.copy(redirectUri = "dewee://auth/callback").isConfigured)
        assertTrue(runCatching { SignInFlow(missing).start {} }.isFailure)
    }
}
