package com.nextlevelbuilder.dewee.auth

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test

class SignInScopesTest {
    @Test
    fun aServerThatShowedNothingIsAskedOnlyForWhatEveryServerKnows() {
        assertEquals(SignInScopes.BASE, SignInScopes.request(offersSearch = false, offersWorkspaceControls = false))
        // A server without search is older than the workspace controls, whatever was remembered of it.
        assertEquals(SignInScopes.BASE, SignInScopes.request(offersSearch = false, offersWorkspaceControls = true))
    }

    @Test
    fun newerScopesAreAskedForOnceTheServerShowedThem() {
        assertEquals(SignInScopes.BASE + listOf("devices", "search"), SignInScopes.request(true, false))
        assertEquals(SignInScopes.BASE + listOf("devices", "search", "workspace_controls"), SignInScopes.request(true, true))
        assertFalse("computer" in SignInScopes.request(true, true))
    }
}
