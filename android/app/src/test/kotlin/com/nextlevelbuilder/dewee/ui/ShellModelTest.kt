package com.nextlevelbuilder.dewee.ui

import androidx.compose.material3.windowsizeclass.WindowWidthSizeClass
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.core.CapabilityGroup
import com.nextlevelbuilder.dewee.core.FeatureState
import com.nextlevelbuilder.dewee.core.RelayErrorKind
import com.nextlevelbuilder.dewee.core.RelayJson
import com.nextlevelbuilder.dewee.core.Workspace
import com.nextlevelbuilder.dewee.core.WorkspaceCapabilities
import com.nextlevelbuilder.dewee.navigation.AppRoute
import com.nextlevelbuilder.dewee.workspace.LoadState
import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class ShellModelTest {
    private val capabilities: WorkspaceCapabilities = RelayJson.json.decodeFromString(
        WorkspaceCapabilities.serializer(),
        File(requireNotNull(System.getProperty("dewee.conformanceDir")), "fixtures/http/capabilities-ok.json").readText(),
    )

    @Test
    fun fourTabsInOrder() {
        assertEquals(listOf("CHATS", "INBOX", "TASKS", "MORE"), ShellTab.entries.map { it.name })
    }

    @Test
    fun compactWidthUsesBottomBarAndWiderUsesRail() {
        assertEquals(NavigationLayout.BOTTOM_BAR, navigationLayoutFor(WindowWidthSizeClass.Compact))
        assertEquals(NavigationLayout.RAIL, navigationLayoutFor(WindowWidthSizeClass.Medium))
        assertEquals(NavigationLayout.RAIL, navigationLayoutFor(WindowWidthSizeClass.Expanded))
    }

    @Test
    fun tabsFollowTheGatewayCapabilities() {
        assertNull(tabGate(ShellTab.CHATS, capabilities))
        assertNull(tabGate(ShellTab.MORE, capabilities))
        assertEquals(FeatureState.SCOPE_REQUIRED, tabGate(ShellTab.TASKS, capabilities))
        assertEquals(R.string.feature_reason_scope, unavailableReason(FeatureState.SCOPE_REQUIRED))
    }

    @Test
    fun missingCapabilityClosesTheTab() {
        val bare = WorkspaceCapabilities(contractVersion = "2026-12-03", features = emptyMap())
        assertEquals(FeatureState.UNSUPPORTED, tabGate(ShellTab.CHATS, bare))
        assertEquals(R.string.feature_reason_unsupported, unavailableReason(FeatureState.UNSUPPORTED))
    }

    @Test
    fun aRouteNeedsItsOwnCapability() {
        assertEquals(CapabilityGroup.CHAT, AppRoute.Chat("s").capability)
        assertEquals(CapabilityGroup.WORK, AppRoute.Run("r").capability)
        assertEquals(CapabilityGroup.AGENTS, AppRoute.Agent("a").capability)
        val work = listOf(AppRoute.Approval("a"), AppRoute.Case("c"), AppRoute.DecidedApprovals, AppRoute.Task("t"), AppRoute.TeamTask("t", "t"))
        work.forEach { assertEquals(CapabilityGroup.WORK, it.capability) }
        assertNull(gate(AppRoute.Chat("s").capability, capabilities))
        assertEquals(FeatureState.SCOPE_REQUIRED, gate(AppRoute.Run("r").capability, capabilities))
    }

    @Test
    fun onlyAnExpandedWidthShowsTwoPanes() {
        assertEquals(
            listOf(false, false, true),
            listOf(WindowWidthSizeClass.Compact, WindowWidthSizeClass.Medium, WindowWidthSizeClass.Expanded).map(::showsTwoPanes),
        )
    }

    @Test
    fun aRefusedReadExplainsItselfWithoutTheServersCode() {
        assertEquals(R.string.state_offline_body, problemBody(LoadState.Offline("req")))
        assertEquals(R.string.problem_not_a_member, problemBody(LoadState.Failed(RelayErrorKind.NOT_A_MEMBER, "req")))
        assertEquals(R.string.problem_unknown, problemBody(LoadState.Failed(RelayErrorKind.UNKNOWN, "req")))
    }

    @Test
    fun aWorkspaceStateThisBuildDoesNotKnowIsExplainedNotOpened() {
        fun workspace(status: String) = Workspace("ws", "Studio", "member", status)
        assertEquals(R.string.workspace_suspended_body, notReadyBody(workspace("suspended")))
        assertEquals(R.string.workspace_unknown_body, notReadyBody(workspace("frozen")))
        assertEquals(R.string.workspace_status_unknown, statusLabel(workspace("frozen")))
    }
}
