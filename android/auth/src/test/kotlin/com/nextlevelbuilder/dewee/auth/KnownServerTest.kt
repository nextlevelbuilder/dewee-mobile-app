package com.nextlevelbuilder.dewee.auth

import com.nextlevelbuilder.dewee.core.FeatureStatus
import com.nextlevelbuilder.dewee.core.RelaySupports
import com.nextlevelbuilder.dewee.core.WorkspaceCapabilities
import org.junit.Assert.assertEquals
import org.junit.Test

class KnownServerTest {
    private var stored = emptySet<String>()
    private val server = KnownServer(read = { stored }, write = { stored = it })

    private fun answer(vararg groups: Pair<String, String>, flags: Boolean = false) = WorkspaceCapabilities(
        contractVersion = "2026-12-28",
        features = groups.associate { (group, state) -> group to FeatureStatus(state) },
        featureFlags = if (flags) FeatureStatus("off", "client_unavailable") else FeatureStatus.ABSENT,
    )

    private fun asked() = SignInScopes.request(RelaySupports(workspaceSearch = true), server.seen)
        .filter { it in KnownServer.SCOPES }

    @Test
    fun onlyWhatAnAnswerSpokeOfIsRemembered() {
        server.note(answer("chat" to "on"))
        assertEquals(emptyList<String>(), asked())

        // Neither a group the server does not serve nor a state this build cannot read shows anything.
        server.note(answer("agents" to "unsupported", "activity" to "something_new"))
        assertEquals(emptyList<String>(), asked())

        server.note(answer("agents" to "scope_required"))
        assertEquals(listOf("agents"), asked())

        // Switched off is still known, and an answer that says less forgets nothing.
        server.note(answer("activity" to "off", flags = true))
        server.note(answer("chat" to "on"))
        assertEquals(listOf("workspace_controls", "agents", "activity"), asked())
    }

    @Test
    fun refusedScopeIsNotAskedForAgainUntilTheServerShowsItAnew() {
        server.note(answer("agents" to "on", flags = true))
        assertEquals(listOf("workspace_controls", "agents"), asked())

        server.noteRefusedSignIn("invalid_scope")
        assertEquals("the next sign-in is not refused over it again", emptyList<String>(), asked())
        assertEquals("nor after a relaunch", emptySet<String>(), stored)

        server.note(answer(flags = true))
        assertEquals(listOf("workspace_controls"), asked())
    }

    @Test
    fun otherRefusalsKeepWhatTheServerShowed() {
        server.note(answer(flags = true))
        for (error in listOf("access_denied", "temporarily_unavailable", "server_error", "invalid_client", "")) {
            server.noteRefusedSignIn(error)
            assertEquals(error, listOf("workspace_controls"), asked())
        }
    }
}
