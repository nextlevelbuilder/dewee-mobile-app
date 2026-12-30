package com.nextlevelbuilder.dewee

import android.app.Application
import android.content.Context
import android.os.Handler
import android.os.Looper
import androidx.annotation.StringRes
import androidx.core.content.edit
import com.nextlevelbuilder.dewee.auth.AndroidTokenStorage
import com.nextlevelbuilder.dewee.auth.BrowserLauncher
import com.nextlevelbuilder.dewee.auth.KnownServer
import com.nextlevelbuilder.dewee.auth.OAuthClientConfig
import com.nextlevelbuilder.dewee.auth.PendingSignInSlot
import com.nextlevelbuilder.dewee.auth.SessionState
import com.nextlevelbuilder.dewee.auth.SessionManager
import com.nextlevelbuilder.dewee.auth.SignInCallback
import com.nextlevelbuilder.dewee.auth.SignInFlow
import com.nextlevelbuilder.dewee.auth.SignInScopes
import com.nextlevelbuilder.dewee.auth.TokenStore
import com.nextlevelbuilder.dewee.chat.AiConsentStore
import com.nextlevelbuilder.dewee.chat.ChatFileCache
import com.nextlevelbuilder.dewee.chat.ChatStore
import com.nextlevelbuilder.dewee.chat.ConsentStorage
import com.nextlevelbuilder.dewee.core.ChatDraftStore
import com.nextlevelbuilder.dewee.core.RelaySupports
import com.nextlevelbuilder.dewee.more.AccountDeletionStore
import com.nextlevelbuilder.dewee.navigation.ShellNavigator
import com.nextlevelbuilder.dewee.network.RelayAuthApi
import com.nextlevelbuilder.dewee.network.RelayClient
import com.nextlevelbuilder.dewee.network.RelayError
import com.nextlevelbuilder.dewee.network.RelayTransport
import com.nextlevelbuilder.dewee.workspace.WorkspaceFeatures
import com.nextlevelbuilder.dewee.workspace.WorkspacePreference
import com.nextlevelbuilder.dewee.workspace.WorkspaceStore
import java.io.File
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import okhttp3.HttpUrl.Companion.toHttpUrl

open class DeweeApplication : Application() {
    open val graph: AppGraph by lazy { AppGraph(this) }
}

/** Process-wide wiring: one HTTP client, one session, one relay client, one open workspace. */
class AppGraph(
    context: Context,
    private val transport: RelayTransport = RelayTransport(BuildConfig.RELAY_BASE_URL.toHttpUrl(), RelayTransport.defaultHttpClient()),
    tokens: TokenStore = AndroidTokenStorage.create(context),
) {
    /** The server this build talks to, for the person and for support. */
    val serverHost: String = transport.baseUrl.host

    val oauthConfig = OAuthClientConfig(
        authorizeUrl = transport.baseUrl.resolve("/oauth/client/authorize") ?: error("Invalid relay base URL."),
        clientId = BuildConfig.OAUTH_CLIENT_ID,
        redirectUri = BuildConfig.OAUTH_REDIRECT_URI,
    )

    val session = SessionManager(
        tokens,
        RelayAuthApi(transport),
        BuildConfig.OAUTH_CLIENT_ID,
        clearAccountState = ::accountChanging,
    )

    val relay = RelayClient(transport, session)

    /** Lives as long as the process, so a reply keeps streaming when its screen is left. */
    private val appScope = MainScope()

    private val drafts = ChatDraftStore(File(context.noBackupFilesDir, "chat-drafts.json"))

    /** Whether messages may go to the workspace's AI model; asked before the first one, changed in settings. */
    val aiConsent = AiConsentStore(serverHost, SharedPreferencesConsentStorage(context))

    /** Files a previous run of the app left behind are of no use to this one. */
    private val chatFiles = ChatFileCache(File(context.cacheDir, "chat-files")).also { it.clear() }

    private val notice = MutableStateFlow<Int?>(null)

    /** A one-line explanation for the sign-in screen, and for More when signing in again did not work. */
    val signInNotice: StateFlow<Int?> = notice.asStateFlow()

    val accountDeletion = AccountDeletionStore(relay, appScope) {
        signOut()
        notice.value = R.string.signin_deletion_scheduled
    }

    private val knownServer = knownServer(context, serverHost)

    val navigator = ShellNavigator()

    /** The account, its workspaces and the open one with its feature stores. */
    val workspaces = WorkspaceStore(
        relay = relay,
        readAccount = relay::me,
        preference = SharedPreferencesWorkspacePreference(context),
        parent = appScope,
        onCapabilities = { workspaceId, capabilities ->
            knownServer.note(capabilities)
            aiConsent.note(workspaceId, capabilities.aiProcessor)
        },
        onWorkspaces = drafts::removeSavedWork,
    ) { opened ->
        navigator.enterWorkspace(opened.workspaceId)
        WorkspaceFeatures(opened, relay, drafts, aiConsent, chatFiles)
    }

    init {
        // Covers a process that starts signed out with drafts left by a sign-in that ended while it was dying.
        appScope.launch {
            session.state.collect { state -> if (state is SessionState.SignedOut) endAccount() }
        }
    }

    /**
     * Runs before another sign-in is stored and whenever one ends. On the main thread it is done
     * when it returns, so no answer of the old account can land after the new one is in place.
     */
    private fun accountChanging() {
        if (Looper.myLooper() == Looper.getMainLooper()) endAccount() else Handler(Looper.getMainLooper()).post(::endAccount)
    }

    /** Stops every stream and read, and removes everything on this device that was typed or shown under the sign-in. */
    private fun endAccount() {
        workspaces.reset()
        navigator.reset()
        ChatStore.removeAllDrafts(drafts)
        aiConsent.removeAll()
        chatFiles.clear()
        accountDeletion.reset()
    }

    fun signOut() {
        appScope.launch { session.signOut() }
    }

    /** The app is visible again: what is shown is read again. */
    fun onForeground() {
        if (session.state.value == SessionState.SignedIn) workspaces.onForeground()
    }

    /** Returns to where the person was before the process ended; a running process already knows better. */
    fun restorePlace(saved: String) {
        if (navigator.place.value == ShellNavigator.Place()) navigator.restore(saved)
    }

    private val mutableMetaGeneration = MutableStateFlow(0)

    /** Moves on when the server has to be asked again what it serves. */
    val metaGeneration: StateFlow<Int> = mutableMetaGeneration.asStateFlow()

    private val signInFlow = SignInFlow(oauthConfig)
    private val pending = PendingSignInSlot()

    /** [supports] is what the server says it serves; null while it has not answered, which asks for less. */
    fun startSignIn(launcher: BrowserLauncher, supports: RelaySupports?) {
        notice.value = null
        val scopes = SignInScopes.request(supports, knownServer.seen)
        pending.put(signInFlow.start(scopes, launcher))
    }

    /**
     * Handles the App Link redirect; anything that is not the live sign-in's answer is ignored.
     * The attempt is taken before its code is exchanged, so a duplicate redirect never spends the
     * same code twice, and a rejected redirect leaves the real attempt waiting. It runs for the app,
     * not the window, so turning the device meanwhile does not lose the outcome.
     */
    fun finishSignIn(redirect: String) {
        appScope.launch { finish(redirect) }
    }

    private suspend fun finish(redirect: String) {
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
            is SignInCallback.Refused -> {
                knownServer.noteRefusedSignIn(callback.error)
                // What `/meta` said is read again too, so the next try asks for what the server knows now.
                if (callback.error == "invalid_scope") {
                    mutableMetaGeneration.value += 1
                    workspaces.readMetaAgain()
                }
                // The server pauses new mobile sign-ins while first_party_clients_mobile is off.
                if (callback.error == "temporarily_unavailable") R.string.signin_paused else R.string.signin_refused
            }
            SignInCallback.Rejected -> R.string.signin_rejected
        }
        notice.value = outcome
    }
}

private class SharedPreferencesConsentStorage(context: Context) : ConsentStorage {
    private val preferences = context.getSharedPreferences("dewee.ai-consent", Context.MODE_PRIVATE)

    // Copied, because the set SharedPreferences returns must not be kept.
    override fun read(): Set<String> = preferences.getStringSet(KEY, null).orEmpty().toSet()

    override fun write(keys: Set<String>) {
        preferences.edit { putStringSet(KEY, keys) }
    }

    private companion object {
        const val KEY = "allowed"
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

private fun knownServer(context: Context, host: String): KnownServer {
    val preferences = context.getSharedPreferences("dewee.server", Context.MODE_PRIVATE)
    val key = "seenScopes:$host"
    // Read until the set is first written: what an earlier version of the app remembered.
    val earlier = "workspaceControls:$host"
    return KnownServer(
        read = {
            // Copied, because the set SharedPreferences returns must not be kept.
            preferences.getStringSet(key, null)?.toSet()
                ?: if (preferences.getBoolean(earlier, false)) setOf(KnownServer.WORKSPACE_CONTROLS) else emptySet()
        },
        write = { preferences.edit { putStringSet(key, it) } },
    )
}
