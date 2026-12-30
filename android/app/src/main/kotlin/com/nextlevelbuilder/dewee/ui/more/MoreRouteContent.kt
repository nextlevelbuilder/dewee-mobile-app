package com.nextlevelbuilder.dewee.ui.more

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.platform.LocalContext
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.compose.runtime.key
import androidx.compose.ui.Alignment
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.nextlevelbuilder.dewee.AppGraph
import com.nextlevelbuilder.dewee.auth.CustomTabsBrowserLauncher
import com.nextlevelbuilder.dewee.core.CapabilityGroup
import com.nextlevelbuilder.dewee.ui.devbox.DevBoxListScreen
import com.nextlevelbuilder.dewee.ui.devbox.DevBoxScreen
import com.nextlevelbuilder.dewee.ui.devbox.devBoxControls
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.more.WebLinks
import com.nextlevelbuilder.dewee.more.documentAddState
import com.nextlevelbuilder.dewee.navigation.AccountRoute
import com.nextlevelbuilder.dewee.navigation.AppRoute
import com.nextlevelbuilder.dewee.navigation.MoreRoute
import com.nextlevelbuilder.dewee.ui.openSafeLink
import com.nextlevelbuilder.dewee.workspace.WorkspaceFeatures
import com.nextlevelbuilder.dewee.workspace.WorkspaceSession
import com.nextlevelbuilder.dewee.workspace.WorkspaceStore

/** Draws every [MoreRoute]. The shell has already checked that this workspace offers it. */
@Composable
fun MoreRouteContent(graph: AppGraph, session: WorkspaceSession, features: WorkspaceFeatures, route: MoreRoute) {
    val back: () -> Unit = { graph.navigator.back() }
    val open: (AppRoute) -> Unit = { graph.navigator.open(it) }
    val more = features.more
    when (route) {
        MoreRoute.Search -> SearchScreen(more.search, open, back)
        MoreRoute.Usage -> {
            val access by session.access.collectAsStateWithLifecycle()
            val context = LocalContext.current
            UsageScreen(session, more, onSignIn = { graph.startSignIn(CustomTabsBrowserLauncher(context), access.supports) }, back)
        }
        MoreRoute.Agents -> {
            val access by session.access.collectAsStateWithLifecycle()
            val context = LocalContext.current
            AgentsScreen(session, more.agents, open, onSignIn = { graph.startSignIn(CustomTabsBrowserLauncher(context), access.supports) }, back)
        }
        MoreRoute.Knowledge -> {
            val access by session.access.collectAsStateWithLifecycle()
            val context = LocalContext.current
            KnowledgeScreen(
                more.knowledge,
                canBrowse = access.isOn(CapabilityGroup.KNOWLEDGE),
                add = documentAddState(access.capabilities),
                onSignIn = { graph.startSignIn(CustomTabsBrowserLauncher(context), access.supports) },
                onOpen = open,
                onBack = back,
            )
        }
        MoreRoute.NewDocument -> NewDocumentScreen(session, more, graph.aiConsent, back)
        is MoreRoute.Document -> key(route) { DocumentScreen(session, features.relay, route.id, back) }
        MoreRoute.Connectors -> ConnectorsScreen(session, more.connectors, open, back)
        is MoreRoute.Connector -> key(route) {
            ConnectorScreen(session, features.relay, features.reconnect, graph.serverHost, route.id, back)
        }
        MoreRoute.Skills -> SkillsScreen(session, features.relay, back)
        MoreRoute.Sources -> SourcesScreen(session, features.sources, open, back)
        is MoreRoute.Source -> key(route) { SourceScreen(session, features.relay, route.id, back) }
        MoreRoute.Activity -> ActivityScreen(more.activity, open, back)
        is MoreRoute.Trace -> key(route) { TraceScreen(session, features.relay, route.id, back) }
        MoreRoute.Entities -> EntitiesScreen(session, features.relay, back)
        MoreRoute.Devices -> DevicesScreen(more.devices, back)
        MoreRoute.DevBoxes -> DevBoxListScreen(features.devBoxes, open, back)
        is MoreRoute.DevBox -> key(route) {
            val access by session.access.collectAsStateWithLifecycle()
            val context = LocalContext.current
            DevBoxScreen(
                detail = features.devBoxes.detail(route.id),
                controls = devBoxControls(access.supports.devboxControl, access.feature(CapabilityGroup.DEVBOX_CONTROL)),
                onSignIn = { graph.startSignIn(CustomTabsBrowserLauncher(context), access.supports) },
                onBack = back,
            )
        }
        MoreRoute.Features -> FeaturesScreen(session, more.features, onChanged = graph.workspaces::refresh, back)
    }
}

/** Draws every [AccountRoute], with or without an open workspace. */
@Composable
fun AccountRouteContent(graph: AppGraph, state: WorkspaceStore.State<WorkspaceFeatures>, route: AccountRoute) {
    val back: () -> Unit = { graph.navigator.back() }
    when (route) {
        AccountRoute.Privacy -> PrivacyScreen(graph.aiConsent, state.workspaces, back)
        AccountRoute.AccountDeletion -> AccountDeletionScreen(graph.accountDeletion, back)
        AccountRoute.Support -> SupportScreen(graph, back)
        AccountRoute.About -> AboutScreen(graph.serverHost, onLicences = { graph.navigator.open(AccountRoute.Licences) }, back)
        AccountRoute.Licences -> LicencesScreen(back)
    }
}

/** What a person must be able to reach without an account: how data is used, help, and deleting an account. */
@Composable
fun SignedOutLinks() {
    val uriHandler = LocalUriHandler.current
    val links = listOf(
        R.string.more_privacy_policy to WebLinks.PRIVACY,
        R.string.more_support to WebLinks.SUPPORT,
        R.string.more_delete_account to WebLinks.DELETE_ACCOUNT,
    )
    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally)) {
        links.forEach { (label, address) ->
            TextButton(onClick = { openSafeLink(uriHandler, address) }) { Text(stringResource(label)) }
        }
    }
}
