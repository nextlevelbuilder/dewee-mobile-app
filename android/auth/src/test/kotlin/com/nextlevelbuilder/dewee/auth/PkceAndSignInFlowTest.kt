package com.nextlevelbuilder.dewee.auth

import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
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
        assertEquals("workspaces chat work usage knowledge connectors", url.queryParameter("scope"))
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
        val state = pending.state
        assertEquals(SignInCallback.Rejected, flow.handleRedirect("$base?code=dfc_SYNTHETIC&state=$state&state=$state", pending))
        assertEquals(SignInCallback.Rejected, flow.handleRedirect("$base?code=dfc_SYNTHETIC&code=dfc_SYNTHETIC_2&state=$state", pending))
        assertEquals(SignInCallback.Rejected, flow.handleRedirect("$base?error=access_denied&error=x&state=$state", pending))
        assertEquals(SignInCallback.Code("X"), flow.handleRedirect("$base?code=X&state=$state", pending))
        val scheme = base.substringBefore("://")
        val host = base.substringAfter("://").substringBefore('/')
        val path = "/" + base.substringAfter("://").substringAfter('/')
        val slashed = path.substringBeforeLast('/') + "%2F" + path.substringAfterLast('/')
        for (strict in listOf(
            "$scheme://${host.uppercase()}$path?code=X&state=$state",
            "$scheme://$host:443$path?code=X&state=$state",
            "$scheme://$host$slashed?code=X&state=$state",
            "$base?code=X&state=$state#frag",
            "$base?code=X",
            base,
            "$scheme://user@$host$path?code=X&state=$state",
            "$base/?code=X&state=$state",
            "$base#frag?code=X&state=$state",
        )) {
            assertEquals(strict, SignInCallback.Rejected, flow.handleRedirect(strict, pending))
        }
        assertEquals(SignInCallback.Refused("access_denied"), flow.handleRedirect("$base?error=access_denied&code=X&state=$state", pending))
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

    @Test
    fun pendingSignInIsHandedToOnlyOneRedirect() {
        val slot = PendingSignInSlot(now = { 0L })
        val first = SignInFlow(config).start {}
        slot.put(first)

        val seenByBoth = listOf(slot.peek(), slot.peek())
        assertEquals(listOf(first, first), seenByBoth)
        assertTrue(slot.take(first))
        assertFalse(slot.take(first))
        assertNull(slot.peek())
    }

    @Test
    fun newerAttemptCannotBeTakenWithTheOldOne() {
        val slot = PendingSignInSlot(now = { 0L })
        val old = SignInFlow(config).start {}
        val newer = SignInFlow(config).start {}
        slot.put(old)
        slot.put(newer)
        assertFalse(slot.take(old))
        assertEquals(newer, slot.peek())
    }

    @Test
    fun pendingSignInExpires() {
        var clock = 0L
        val slot = PendingSignInSlot(now = { clock }, ttlMs = 1_000)
        slot.put(SignInFlow(config).start {})
        clock = 1_000
        assertTrue(slot.peek() != null)
        clock = 1_001
        assertNull(slot.peek())
    }
}
