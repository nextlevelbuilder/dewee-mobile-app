package com.nextlevelbuilder.dewee.ui.more

import android.os.Build
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.nextlevelbuilder.dewee.AppGraph
import com.nextlevelbuilder.dewee.BuildConfig
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.auth.SessionState
import com.nextlevelbuilder.dewee.core.RelayMeta
import com.nextlevelbuilder.dewee.more.Diagnostics
import com.nextlevelbuilder.dewee.more.WebLinks
import com.nextlevelbuilder.dewee.ui.CopyButton
import com.nextlevelbuilder.dewee.ui.copyText
import com.nextlevelbuilder.dewee.ui.outdented
import com.nextlevelbuilder.dewee.workspace.LoadState
import com.nextlevelbuilder.dewee.workspace.loadStateOf

/** Where to ask for help, and the technical text that helps answer. It is shown before it is copied. */
@Composable
fun SupportScreen(graph: AppGraph, onBack: () -> Unit) {
    val context = LocalContext.current
    val session by graph.session.state.collectAsStateWithLifecycle()
    val server by produceState<LoadState<RelayMeta>>(LoadState.Loading, graph) { value = loadStateOf { graph.relay.meta() } }
    val diagnostics = Diagnostics(
        appVersion = BuildConfig.VERSION_NAME,
        versionCode = BuildConfig.VERSION_CODE,
        androidVersion = Build.VERSION.RELEASE.orEmpty(),
        apiLevel = Build.VERSION.SDK_INT,
        serverHost = graph.serverHost,
        contractVersion = (server as? LoadState.Content)?.value?.contractVersion,
        isSignedIn = session == SessionState.SignedIn,
    ).text()
    MoreDetail(stringResource(R.string.more_support), onBack) {
        ScrollingText {
            Text(stringResource(R.string.more_support_intro))
            WebLinkRow(stringResource(R.string.more_support_contact), WebLinks.SUPPORT)
            HorizontalDivider()
            Subheading(stringResource(R.string.more_diagnostics))
            Supporting(stringResource(R.string.more_diagnostics_body))
            SelectionContainer { Text(diagnostics) }
            val label = stringResource(R.string.more_diagnostics_copy)
            CopyButton(label, Modifier.outdented()) { copyText(context, label, diagnostics) }
        }
    }
}

@Composable
fun AboutScreen(serverHost: String, onLicences: () -> Unit, onBack: () -> Unit) {
    MoreDetail(stringResource(R.string.more_about), onBack) {
        ScrollingText {
            Text(stringResource(R.string.more_about_body))
            ValueRow(stringResource(R.string.more_about_version), "${BuildConfig.VERSION_NAME} (${BuildConfig.VERSION_CODE})")
            ValueRow(stringResource(R.string.more_about_server), serverHost)
            HorizontalDivider()
            WebLinkRow(stringResource(R.string.more_about_source), WebLinks.SOURCE)
            WebLinkRow(stringResource(R.string.more_privacy_policy), WebLinks.PRIVACY)
            MoreRow(stringResource(R.string.more_licences), inset = 0.dp, onClick = onLicences)
        }
    }
}

/** The libraries that ship inside the app. Every one, like the app itself, is under Apache License 2.0. */
private val LIBRARIES = listOf(
    "AndroidX (Activity, Browser, Compose, Core, Lifecycle)" to "The Android Open Source Project",
    "Kotlin" to "JetBrains s.r.o. and Kotlin Programming Language contributors",
    "kotlinx.coroutines" to "JetBrains s.r.o. and contributors",
    "kotlinx.serialization" to "JetBrains s.r.o. and contributors",
    "OkHttp" to "Square, Inc.",
    "Okio" to "Square, Inc.",
)

@Composable
fun LicencesScreen(onBack: () -> Unit) {
    MoreDetail(stringResource(R.string.more_licences), onBack) {
        ScrollingText {
            Text(stringResource(R.string.more_licences_body))
            LIBRARIES.forEach { (name, author) -> MoreRow(name, author, inset = 0.dp) }
            HorizontalDivider()
            WebLinkRow("Apache License 2.0", WebLinks.LICENCE)
        }
    }
}
