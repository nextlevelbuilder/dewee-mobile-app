package com.nextlevelbuilder.dewee.ui

import androidx.compose.material3.windowsizeclass.WindowWidthSizeClass
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.core.FeatureState
import com.nextlevelbuilder.dewee.core.RelayJson
import com.nextlevelbuilder.dewee.core.WorkspaceCapabilities
import com.nextlevelbuilder.dewee.network.RelayError
import java.io.File
import java.io.IOException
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
    fun failuresMapToDesignedStatesWithRequestId() {
        assertEquals(LoadState.Empty, loadStateOf(Result.success(emptyList<String>())) { it.isEmpty() })
        assertEquals(LoadState.Content(listOf("a")), loadStateOf(Result.success(listOf("a"))) { it.isEmpty() })
        assertEquals(
            LoadState.Offline("req-1"),
            loadStateOf(Result.failure<Unit>(RelayError.Network("req-1", IOException("offline")))) { false },
        )
        assertEquals(
            LoadState.Failed("client_unavailable", "req-2"),
            loadStateOf(Result.failure<Unit>(RelayError.Server(404, "client_unavailable", "", null, "req-2"))) { false },
        )
        assertEquals(LoadState.SignedOut, loadStateOf(Result.failure<Unit>(RelayError.SignedOut())) { false })
    }
}
