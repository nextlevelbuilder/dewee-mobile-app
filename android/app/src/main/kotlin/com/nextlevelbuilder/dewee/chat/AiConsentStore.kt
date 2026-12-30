package com.nextlevelbuilder.dewee.chat

import com.nextlevelbuilder.dewee.core.AiProcessor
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
 *
 * A yes covers the processors named when it was given. When the server later names one the person
 * has not agreed to, or starts to say there are others it cannot name, the question is asked again.
 */
class AiConsentStore(private val server: String, private val storage: ConsentStorage) {
    private val mutableAllowed = MutableStateFlow(storage.read())

    /** Changes whenever an answer does; read a workspace's own answer with [isAllowed]. */
    val answers: StateFlow<Set<String>> = mutableAllowed.asStateFlow()

    private val mutableProcessors = MutableStateFlow(emptyMap<String, AiProcessor>())

    /** Who each workspace's data goes to, as last read in this process. */
    val processors: StateFlow<Map<String, AiProcessor>> = mutableProcessors.asStateFlow()

    /** What a capabilities answer said; an answer that names nobody takes nothing away from a yes. */
    fun note(workspaceId: String, processor: AiProcessor?) {
        mutableProcessors.value =
            if (processor == null) mutableProcessors.value - workspaceId else mutableProcessors.value + (workspaceId to processor)
    }

    fun isAllowed(workspaceId: String): Boolean =
        key(workspaceId) in mutableAllowed.value && mutableAllowed.value.containsAll(covered(workspaceId))

    fun setAllowed(workspaceId: String, allowed: Boolean) {
        val key = key(workspaceId)
        save(
            if (allowed) {
                mutableAllowed.value + key + covered(workspaceId)
            } else {
                mutableAllowed.value.filterTo(mutableSetOf()) { it != key && !it.startsWith("$key\u001E") }
            },
        )
    }

    /** What a yes has to hold for the processors named now. */
    private fun covered(workspaceId: String): List<String> {
        val processor = mutableProcessors.value[workspaceId] ?: return emptyList()
        val key = key(workspaceId)
        val names = (listOf(processor.name) + processor.fallbackNames).map { "$key\u001E$it" }
        return if (processor.otherProviders) names + "$key\u001E\u001E" else names
    }

    fun removeAll() = save(emptySet())

    private fun save(keys: Set<String>) {
        mutableAllowed.value = keys
        storage.write(keys)
    }

    private fun key(workspaceId: String) = "$server\u001F$workspaceId"
}
