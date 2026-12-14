package com.nextlevelbuilder.dewee

import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.material3.windowsizeclass.ExperimentalMaterial3WindowSizeClassApi
import androidx.compose.material3.windowsizeclass.calculateWindowSizeClass
import androidx.lifecycle.lifecycleScope
import com.nextlevelbuilder.dewee.ui.DeweeApp
import com.nextlevelbuilder.dewee.ui.theme.DeweeTheme
import kotlinx.coroutines.launch

class MainActivity : ComponentActivity() {
    private val graph: AppGraph
        get() = (application as DeweeApplication).graph

    @OptIn(ExperimentalMaterial3WindowSizeClassApi::class)
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        handleRedirect(intent)
        setContent {
            DeweeTheme {
                DeweeApp(graph = graph, widthSizeClass = calculateWindowSizeClass(this).widthSizeClass)
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleRedirect(intent)
    }

    private fun handleRedirect(intent: Intent?) {
        if (intent?.action != Intent.ACTION_VIEW) return
        val redirect = intent.dataString ?: return
        lifecycleScope.launch { graph.finishSignIn(redirect) }
    }
}
