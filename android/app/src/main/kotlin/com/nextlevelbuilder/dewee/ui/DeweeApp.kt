package com.nextlevelbuilder.dewee.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.windowsizeclass.WindowWidthSizeClass
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.nextlevelbuilder.dewee.AppGraph
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.auth.CustomTabsBrowserLauncher
import com.nextlevelbuilder.dewee.auth.SessionState
import com.nextlevelbuilder.dewee.auth.SignOutReason
import com.nextlevelbuilder.dewee.core.RelayMeta
import com.nextlevelbuilder.dewee.ui.more.SignedOutLinks
import com.nextlevelbuilder.dewee.workspace.LoadState
import com.nextlevelbuilder.dewee.workspace.loadStateOf

@Composable
fun DeweeApp(graph: AppGraph, widthSizeClass: WindowWidthSizeClass) {
    val session by graph.session.state.collectAsStateWithLifecycle()
    Surface(modifier = Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
        when (val current = session) {
            SessionState.SignedIn -> AppShell(graph, widthSizeClass)
            is SessionState.SignedOut -> SignInScreen(graph, current.reason)
        }
    }
}

@Composable
private fun SignInScreen(graph: AppGraph, reason: SignOutReason) {
    val context = LocalContext.current
    val notice by graph.signInNotice.collectAsStateWithLifecycle()
    val metaGeneration by graph.metaGeneration.collectAsStateWithLifecycle()
    val server by produceState<LoadState<RelayMeta>>(LoadState.Loading, graph, metaGeneration) {
        value = loadStateOf { graph.relay.meta() }
    }
    Column(
        modifier = Modifier
            .fillMaxSize()
            .safeDrawingPadding()
            .verticalScroll(rememberScrollState())
            .padding(24.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp, Alignment.CenterVertically),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Icon(
            painter = painterResource(R.drawable.ic_launcher_monochrome),
            contentDescription = null,
            tint = MaterialTheme.colorScheme.primary,
            modifier = Modifier.size(144.dp),
        )
        Text(
            text = stringResource(R.string.signin_title),
            style = MaterialTheme.typography.headlineMedium,
            textAlign = TextAlign.Center,
            modifier = Modifier.semantics { heading() },
        )
        if (reason == SignOutReason.REVOKED) {
            Text(stringResource(R.string.signed_out_revoked), color = MaterialTheme.colorScheme.error, textAlign = TextAlign.Center)
        }
        Text(
            text = stringResource(R.string.signin_about),
            style = MaterialTheme.typography.bodyLarge,
            textAlign = TextAlign.Center,
            modifier = Modifier.widthIn(max = 480.dp),
        )
        if (server !is LoadState.Content && server != LoadState.Loading) {
            Text(stringResource(R.string.server_unreachable), color = MaterialTheme.colorScheme.error, textAlign = TextAlign.Center)
        }
        notice?.let { Text(stringResource(it), color = MaterialTheme.colorScheme.error, textAlign = TextAlign.Center) }
        if (graph.oauthConfig.isConfigured) {
            Button(onClick = { graph.startSignIn(CustomTabsBrowserLauncher(context), (server as? LoadState.Content)?.value?.supports) }) {
                Text(stringResource(R.string.signin_button))
            }
            Text(
                text = stringResource(R.string.signin_body),
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                textAlign = TextAlign.Center,
                modifier = Modifier.widthIn(max = 480.dp),
            )
        } else {
            // A build without a client id or https redirect says so instead of a button that cannot work.
            Text(
                text = stringResource(R.string.signin_unavailable),
                style = MaterialTheme.typography.bodyMedium,
                textAlign = TextAlign.Center,
                modifier = Modifier.widthIn(max = 480.dp),
            )
        }
        SignedOutLinks()
    }
}
