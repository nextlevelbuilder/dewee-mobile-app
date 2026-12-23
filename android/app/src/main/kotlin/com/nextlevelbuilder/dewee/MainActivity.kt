package com.nextlevelbuilder.dewee

import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.material3.windowsizeclass.ExperimentalMaterial3WindowSizeClassApi
import androidx.compose.material3.windowsizeclass.calculateWindowSizeClass
import androidx.compose.runtime.CompositionLocalProvider
import com.nextlevelbuilder.dewee.auth.SessionState
import com.nextlevelbuilder.dewee.ui.DeweeApp
import com.nextlevelbuilder.dewee.ui.LocalSecureWindow
import com.nextlevelbuilder.dewee.ui.SecureWindow
import com.nextlevelbuilder.dewee.ui.theme.DeweeTheme

class MainActivity : ComponentActivity() {
    private val graph: AppGraph
        get() = (application as DeweeApplication).graph

    @OptIn(ExperimentalMaterial3WindowSizeClassApi::class)
    override fun onCreate(savedInstanceState: Bundle?) {
        // What was saved belongs to the sign-in it was saved under; without one there is nothing to return to.
        val saved = savedInstanceState.takeIf { graph.session.state.value == SessionState.SignedIn }
        super.onCreate(saved)
        enableEdgeToEdge()
        val window = SecureWindow(this).apply { hideFromRecents() }
        saved?.getString(PLACE)?.let(graph::restorePlace)
        // A recreated window still carries the intent it was first started with; its redirect was handled then.
        if (savedInstanceState == null) handleRedirect(intent)
        setContent {
            DeweeTheme {
                CompositionLocalProvider(LocalSecureWindow provides window) {
                    DeweeApp(graph = graph, widthSizeClass = calculateWindowSizeClass(this).widthSizeClass)
                }
            }
        }
    }

    override fun onStart() {
        super.onStart()
        graph.onForeground()
    }

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        outState.putString(PLACE, graph.navigator.save())
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleRedirect(intent)
    }

    private fun handleRedirect(intent: Intent?) {
        if (intent?.action != Intent.ACTION_VIEW) return
        graph.finishSignIn(intent.dataString ?: return)
    }

    private companion object {
        const val PLACE = "place"
    }
}
