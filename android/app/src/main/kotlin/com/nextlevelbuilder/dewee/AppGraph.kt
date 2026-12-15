package com.nextlevelbuilder.dewee

import android.app.Application
import android.content.Context
import androidx.annotation.StringRes
import androidx.core.content.edit
import com.nextlevelbuilder.dewee.auth.AndroidTokenStorage
import com.nextlevelbuilder.dewee.auth.BrowserLauncher
import com.nextlevelbuilder.dewee.auth.OAuthClientConfig
import com.nextlevelbuilder.dewee.auth.PendingSignInSlot
import com.nextlevelbuilder.dewee.auth.SessionState
import com.nextlevelbuilder.dewee.auth.SessionManager
import com.nextlevelbuilder.dewee.auth.SignInCallback
import com.nextlevelbuilder.dewee.auth.SignInFlow
import com.nextlevelbuilder.dewee.chat.ChatStore
import com.nextlevelbuilder.dewee.chat.WorkspacePreference
import com.nextlevelbuilder.dewee.core.ChatDraftStore
import com.nextlevelbuilder.dewee.network.RelayAuthApi
import com.nextlevelbuilder.dewee.network.RelayClient
import com.nextlevelbuilder.dewee.network.RelayError
import com.nextlevelbuilder.dewee.network.RelayTransport
import java.io.File
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import okhttp3.HttpUrl.Companion.toHttpUrl

class DeweeApplication : Application() {
    val graph: AppGraph by lazy { AppGraph(this) }
}

/** Process-wide wiring: one HTTP client, one session, one relay client, one chat store. */
class AppGraph(context: Context) {
    private val transport = RelayTransport(BuildConfig.RELAY_BASE_URL.toHttpUrl(), RelayTransport.defaultHttpClient())

    val oauthConfig = OAuthClientConfig(
        authorizeUrl = transport.baseUrl.resolve("/oauth/client/authorize") ?: error("Invalid relay base URL."),
        clientId = BuildConfig.OAUTH_CLIENT_ID,
        redirectUri = BuildConfig.OAUTH_REDIRECT_URI,
    )

    val session = SessionManager(AndroidTokenStorage.create(context), RelayAuthApi(transport), BuildConfig.OAUTH_CLIENT_ID)

    val relay = RelayClient(transport, session)

    /** Lives as long as the process, so a reply keeps streaming when its screen is left. */
    private val appScope = MainScope()

    private val drafts = ChatDraftStore(File(context.noBackupFilesDir, "chat-drafts.json"))

    val chats = ChatStore(relay, drafts, SharedPreferencesWorkspacePreference(context), appScope)

    init {
        // Whenever the sign-in ends (by the person or the server), every stream stops and every
        // draft is removed, so nothing typed under one sign-in reaches the next one on this device.
        appScope.launch {
            session.state.collect { state ->
                if (state is SessionState.SignedOut) {
                    chats.shutdown()
                    ChatStore.removeAllDrafts(drafts)
                }
            }
        }
    }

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

private class SharedPreferencesWorkspacePreference(context: Context) : WorkspacePreference {
    private val preferences = context.getSharedPreferences("dewee.chat", Context.MODE_PRIVATE)

    override var selectedWorkspaceId: String?
        get() = preferences.getString(KEY, null)
        set(value) {
            preferences.edit { putString(KEY, value) }
        }

    private companion object {
        const val KEY = "selectedWorkspaceId"
    }
}
