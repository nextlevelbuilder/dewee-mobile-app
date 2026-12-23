package com.nextlevelbuilder.dewee.auth

/**
 * What one server was seen to know. It says nothing about the person, so it outlives a sign-in.
 *
 * @param read whether the server was seen to know the workspace controls; [write] stores it.
 */
class KnownServer(private val read: () -> Boolean, private val write: (Boolean) -> Unit) {
    val offersWorkspaceControls: Boolean get() = read()

    /** A capabilities answer of this server spoke of workspace features. */
    fun showedWorkspaceControls() = write(true)

    /**
     * A server that went back to an older release refuses the whole sign-in over a scope it no longer
     * knows, and only a signed-in app could learn that. So that refusal makes the next sign-in ask for
     * less; any other refusal says nothing about the scopes.
     */
    fun noteRefusedSignIn(error: String) {
        if (error == "invalid_scope") write(false)
    }
}
