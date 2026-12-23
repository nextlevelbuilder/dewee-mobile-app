package com.nextlevelbuilder.dewee.chat

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/** Where the answers are kept on this device. */
interface ConsentStorage {
    fun read(): Set<String>

    fun write(keys: Set<String>)
}

/**
 * Whether the person agreed that what they send in chat goes to the AI model their workspace uses.
 *
 * It is asked once per workspace, before the first message leaves the device. Without a yes nothing
 * is sent. It is the person's own answer, never a policy: the Gateway authorizes every call by
 * itself. The answers belong to one sign-in, so [removeAll] forgets every one when it ends. The
 * server is part of the key, so a yes given for one server never counts for another.
 */
class AiConsentStore(private val server: String, private val storage: ConsentStorage) {
    private val mutableAllowed = MutableStateFlow(storage.read())

    /** Changes whenever an answer does; read a workspace's own answer with [isAllowed]. */
    val answers: StateFlow<Set<String>> = mutableAllowed.asStateFlow()

    fun isAllowed(workspaceId: String): Boolean = key(workspaceId) in mutableAllowed.value

    fun setAllowed(workspaceId: String, allowed: Boolean) {
        val key = key(workspaceId)
        save(if (allowed) mutableAllowed.value + key else mutableAllowed.value - key)
    }

    fun removeAll() = save(emptySet())

    private fun save(keys: Set<String>) {
        mutableAllowed.value = keys
        storage.write(keys)
    }

    private fun key(workspaceId: String) = "$server\u001F$workspaceId"
}
