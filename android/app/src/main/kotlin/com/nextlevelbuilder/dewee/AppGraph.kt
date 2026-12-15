package com.nextlevelbuilder.dewee

import android.app.Application
import android.content.Context
import androidx.annotation.StringRes
import com.nextlevelbuilder.dewee.auth.AndroidTokenStorage
import com.nextlevelbuilder.dewee.auth.BrowserLauncher
import com.nextlevelbuilder.dewee.auth.OAuthClientConfig
import com.nextlevelbuilder.dewee.auth.PendingSignInSlot
import com.nextlevelbuilder.dewee.auth.SessionManager
import com.nextlevelbuilder.dewee.auth.SignInCallback
import com.nextlevelbuilder.dewee.auth.SignInFlow
import com.nextlevelbuilder.dewee.network.RelayAuthApi
import com.nextlevelbuilder.dewee.network.RelayClient
import com.nextlevelbuilder.dewee.network.RelayError
import com.nextlevelbuilder.dewee.network.RelayTransport
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import okhttp3.HttpUrl.Companion.toHttpUrl

class DeweeApplication : Application() {
    val graph: AppGraph by lazy { AppGraph(this) }
}

/** Process-wide wiring: one HTTP client, one session, one relay client. */
class AppGraph(context: Context) {
    private val transport = RelayTransport(BuildConfig.RELAY_BASE_URL.toHttpUrl(), RelayTransport.defaultHttpClient())

    val oauthConfig = OAuthClientConfig(
        authorizeUrl = transport.baseUrl.resolve("/oauth/client/authorize") ?: error("Invalid relay base URL."),
        clientId = BuildConfig.OAUTH_CLIENT_ID,
        redirectUri = BuildConfig.OAUTH_REDIRECT_URI,
    )

    val session = SessionManager(AndroidTokenStorage.create(context), RelayAuthApi(transport), BuildConfig.OAUTH_CLIENT_ID)

    val relay = RelayClient(transport, session)

    private val signInFlow = SignInFlow(oauthConfig)
    private val pending = PendingSignInSlot()
    private val notice = MutableStateFlow<Int?>(null)

    /** A one-line explanation for the sign-in screen after a failed or refused attempt. */
    val signInNotice: StateFlow<Int?> = notice.asStateFlow()

    fun startSignIn(launcher: BrowserLauncher) {
        notice.value = null
        pending.put(signInFlow.start(launcher = launcher))
    }

    /**
     * Handles the App Link redirect; anything that is not the live sign-in's answer is ignored.
     * The attempt is taken before its code is exchanged, so a duplicate redirect never spends the
     * same code twice, and a rejected redirect leaves the real attempt waiting.
     */
    suspend fun finishSignIn(redirect: String) {
        val current = pending.peek() ?: return
        val callback = signInFlow.handleRedirect(redirect, current)
        if (callback == SignInCallback.Rejected) {
            notice.value = R.string.signin_rejected
            return
        }
        if (!pending.take(current)) return
        @StringRes val outcome: Int? = when (callback) {
            is SignInCallback.Code -> try {
                session.completeSignIn(callback.code, current.codeVerifier, oauthConfig.redirectUri)
                null
            } catch (e: RelayError) {
                // A Gateway release that does not know this client refuses the exchange.
                if (e is RelayError.Server && e.code == "invalid_client") R.string.signin_client_unknown else R.string.server_unreachable
            }
            // The server pauses new mobile sign-ins while first_party_clients_mobile is off.
            is SignInCallback.Refused ->
                if (callback.error == "temporarily_unavailable") R.string.signin_paused else R.string.signin_refused
            SignInCallback.Rejected -> R.string.signin_rejected
        }
        notice.value = outcome
    }
}
