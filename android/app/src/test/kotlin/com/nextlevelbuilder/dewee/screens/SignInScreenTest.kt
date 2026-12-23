package com.nextlevelbuilder.dewee.screens

import android.net.Uri
import com.nextlevelbuilder.dewee.BuildConfig
import com.nextlevelbuilder.dewee.R
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test

class SignInScreenTest : ScreenTest() {
    @Test
    fun signedOutAppShowsOnlySignInAndReadsNothingOfAnAccount() {
        show(Scene.SIGN_IN)
        with {
            doesNotSee(R.string.tab_inbox)
            assertTrue(server.sent.all { it.path == "meta" })
        }
    }

    @Test
    fun browserSignInOpensTheWorkspace() {
        show(Scene.SIGN_IN)
        with {
            val authorize = startInBrowser()
            assertEquals(BuildConfig.OAUTH_CLIENT_ID, authorize.getQueryParameter("client_id"))
            assertEquals("S256", authorize.getQueryParameter("code_challenge_method"))
            openLink("${BuildConfig.OAUTH_REDIRECT_URI}?code=sample-code&state=${authorize.getQueryParameter("state")}")
            sees(sample.titles.first())
            val exchange = server.sent("POST auth/exchange").single()
            assertEquals("sample-code", exchange.text("code"))
            assertNotNull(exchange.text("code_verifier"))
        }
    }

    @Test
    fun redirectOfAnotherAttemptIsIgnoredAndTheRealOneStillWorks() {
        show(Scene.SIGN_IN)
        with {
            val authorize = startInBrowser()
            openLink("${BuildConfig.OAUTH_REDIRECT_URI}?code=foreign-code&state=foreign-state")
            sees(R.string.signin_rejected)
            assertTrue(server.sent("POST auth/exchange").isEmpty())
            openLink("${BuildConfig.OAUTH_REDIRECT_URI}?code=sample-code&state=${authorize.getQueryParameter("state")}")
            sees(sample.titles.first())
        }
    }

    @Test
    fun refusedSignInSaysSoAndCanBeStartedAgain() {
        show(Scene.SIGN_IN)
        with {
            val authorize = startInBrowser()
            openLink("${BuildConfig.OAUTH_REDIRECT_URI}?error=access_denied&state=${authorize.getQueryParameter("state")}")
            sees(R.string.signin_refused)
            assertTrue(server.sent("POST auth/exchange").isEmpty())
            startInBrowser()
        }
    }

    private fun ScreenRobot.startInBrowser(): Uri {
        generateSequence { nextStartedIntent() }.forEach { _ -> }
        tap(R.string.signin_button)
        var opened: Uri? = null
        waitFor("the browser") {
            opened = nextStartedIntent()?.data ?: opened
            opened != null
        }
        return checkNotNull(opened)
    }
}
