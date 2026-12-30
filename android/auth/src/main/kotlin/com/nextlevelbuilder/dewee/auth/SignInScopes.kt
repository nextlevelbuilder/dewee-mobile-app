package com.nextlevelbuilder.dewee.auth

import com.nextlevelbuilder.dewee.core.RelaySupports

/**
 * What a sign-in asks for: exactly what the features of this app read and change, and nothing a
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
     * @param supports the server's `/meta`; null while it has not answered, which asks for [BASE] only.
     *   The scopes `search` and `devices` came with workspace search or an earlier release.
     * @param seen scopes `/meta` has no switch for, which a capabilities answer of this server showed
     *   it knows ([KnownServer.seen]).
     */
    fun request(supports: RelaySupports?, seen: Set<String>): List<String> = buildList {
        addAll(BASE)
        if (supports == null) return@buildList
        // Writes are never held without the reads beside them, which the base already asks for.
        if (supports.usageWrite) add("usage_write")
        if (supports.knowledgeWrite) add("knowledge_write")
        if (supports.workspaceSearch) {
            add("devices")
            add("search")
            // A server without search is older than these, whatever was remembered of it.
            addAll(KnownServer.SCOPES.filter { it in seen })
        }
        // Pause all needs it, and a server that serves Pause all knows it.
        if (supports.automationControls && KnownServer.WORKSPACE_CONTROLS !in this) add(KnownServer.WORKSPACE_CONTROLS)
        if (supports.setupActions) add("actions")
        if (supports.devbox) {
            add("devbox")
            // Control is never held without the reads.
            if (supports.devboxControl) add("devbox_control")
        }
        // `collab` alone means the server grants rooms to Desktop and web chat, and refuses a phone.
        if (supports.collabMobile) add("collab")
    }
}
