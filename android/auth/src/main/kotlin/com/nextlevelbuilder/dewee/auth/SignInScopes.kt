package com.nextlevelbuilder.dewee.auth

/**
 * What a sign-in asks for: exactly what the screens of this app read and change, and nothing a
 * server might not know. A server refuses the whole sign-in over one scope it does not know, while
 * a known scope that is turned off is only left out of the grant. Newer scopes are therefore asked
 * for only when that server has shown that it knows them.
 *
 * A sign-in made without a scope reports its group as `scope_required`, and the app then offers to
 * sign in again. `computer` is never asked for: the phone only looks at devices, it is not one.
 */
object SignInScopes {
    /** Known to every server that knows the mobile clients. */
    val BASE = listOf("workspaces", "chat", "work", "usage", "knowledge", "connectors")

    /**
     * @param offersSearch the server's `/meta` says it serves workspace search. The scopes `search`
     *   and `devices` came with the same or an earlier release.
     * @param offersWorkspaceControls a capabilities answer of this server spoke of workspace features.
     */
    fun request(offersSearch: Boolean, offersWorkspaceControls: Boolean): List<String> = buildList {
        addAll(BASE)
        if (offersSearch) {
            add("devices")
            add("search")
            if (offersWorkspaceControls) add("workspace_controls")
        }
    }
}
