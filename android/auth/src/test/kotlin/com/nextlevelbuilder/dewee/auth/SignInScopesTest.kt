package com.nextlevelbuilder.dewee.auth

import com.nextlevelbuilder.dewee.core.RelayJson
import com.nextlevelbuilder.dewee.core.RelaySupports
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test

class SignInScopesTest {
    private val searching = RelaySupports(workspaceSearch = true)
    private val everySeen = KnownServer.SCOPES.toSet()

    private fun supports(json: String) = RelayJson.json.decodeFromString(RelaySupports.serializer(), json)

    @Test
    fun aServerThatShowedNothingIsAskedOnlyForWhatEveryServerKnows() {
        assertEquals(SignInScopes.BASE, SignInScopes.request(null, emptySet()))
        assertEquals(SignInScopes.BASE, SignInScopes.request(null, everySeen))
        assertEquals(SignInScopes.BASE, SignInScopes.request(RelaySupports(), emptySet()))
        // A server without search is older than what was remembered of it.
        assertEquals(SignInScopes.BASE, SignInScopes.request(RelaySupports(), everySeen))
    }

    @Test
    fun newerScopesAreAskedForOnceTheServerShowedThem() {
        val found = SignInScopes.BASE + listOf("devices", "search")
        assertEquals(found, SignInScopes.request(searching, emptySet()))
        assertEquals(found + "workspace_controls", SignInScopes.request(searching, setOf("workspace_controls")))
        assertEquals(found + listOf("workspace_controls", "agents", "activity"), SignInScopes.request(searching, everySeen))
        assertFalse("computer" in SignInScopes.request(searching, everySeen + "computer"))
    }

    /** An older server answers `invalid_scope` to the whole sign-in over any one of these. */
    @Test
    fun anOlderServerIsNeverAskedForAScopeItsMetaDoesNotName() {
        // A relay before setup cards and DevBoxes; `collab` is for Desktop and web chat only.
        val older = supports("""{"session_run_status":true,"workspace_search":true,"collab":true}""")
        assertEquals(SignInScopes.BASE + listOf("devices", "search"), SignInScopes.request(older, emptySet()))
        val off = supports(
            """{"workspace_search":true,"setup_actions":false,"devbox":false,"devbox_control":false,"collab_mobile":false}""",
        )
        assertEquals(SignInScopes.BASE + listOf("devices", "search"), SignInScopes.request(off, emptySet()))
    }

    @Test
    fun eachMetaSwitchAddsItsOwnScope() {
        assertEquals(SignInScopes.BASE + "actions", SignInScopes.request(supports("""{"setup_actions":true}"""), emptySet()))
        assertEquals(SignInScopes.BASE + "devbox", SignInScopes.request(supports("""{"devbox":true}"""), emptySet()))
        assertEquals(
            SignInScopes.BASE + listOf("devbox", "devbox_control"),
            SignInScopes.request(supports("""{"devbox":true,"devbox_control":true}"""), emptySet()),
        )
        assertEquals(SignInScopes.BASE, SignInScopes.request(supports("""{"devbox_control":true}"""), emptySet()))
        assertEquals(SignInScopes.BASE + "collab", SignInScopes.request(supports("""{"collab_mobile":true}"""), emptySet()))
    }

    @Test
    fun aServerWithPauseAllIsAskedForWorkspaceControlsOnce() {
        val supports = RelaySupports(workspaceSearch = true, automationControls = true)
        for (seen in listOf(emptySet(), setOf(KnownServer.WORKSPACE_CONTROLS))) {
            assertEquals(1, SignInScopes.request(supports, seen).count { it == KnownServer.WORKSPACE_CONTROLS })
        }
        assertFalse(KnownServer.WORKSPACE_CONTROLS in SignInScopes.request(RelaySupports(workspaceSearch = true), emptySet()))
    }
}
