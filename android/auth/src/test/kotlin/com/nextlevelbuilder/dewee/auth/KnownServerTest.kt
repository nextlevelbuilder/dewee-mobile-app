package com.nextlevelbuilder.dewee.auth

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class KnownServerTest {
    private var stored = false
    private val server = KnownServer(read = { stored }, write = { stored = it })

    private fun asked() = SignInScopes.request(offersSearch = true, offersWorkspaceControls = server.offersWorkspaceControls)

    @Test
    fun refusedScopeIsNotAskedForAgainUntilTheServerShowsItAnew() {
        server.showedWorkspaceControls()
        assertTrue("workspace_controls" in asked())

        server.noteRefusedSignIn("invalid_scope")
        assertFalse("the next sign-in is not refused over it again", "workspace_controls" in asked())
        assertFalse("nor after a relaunch", stored)

        server.showedWorkspaceControls()
        assertTrue("workspace_controls" in asked())
    }

    @Test
    fun otherRefusalsKeepWhatTheServerShowed() {
        server.showedWorkspaceControls()
        for (error in listOf("access_denied", "temporarily_unavailable", "server_error", "invalid_client", "")) {
            server.noteRefusedSignIn(error)
            assertEquals(error, true, server.offersWorkspaceControls)
        }
    }
}
