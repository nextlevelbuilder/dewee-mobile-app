package com.nextlevelbuilder.dewee.network

import com.nextlevelbuilder.dewee.core.AgentChangeAnswer
import com.nextlevelbuilder.dewee.core.AgentChangeKind
import com.nextlevelbuilder.dewee.core.AgentKeys
import com.nextlevelbuilder.dewee.core.IdempotencyKey
import kotlinx.serialization.json.JsonObject

/** Creating agents and changing their tools and oversight. Owners and admins only. */
interface AgentAdminRelay {
    /** [agent] is the key of the agent changed, and null to create one. */
    suspend fun changeAgent(
        workspaceId: String,
        kind: AgentChangeKind,
        agent: String?,
        body: JsonObject,
        key: IdempotencyKey,
    ): AgentChangeAnswer
}

internal class AgentAdminRoutes(private val calls: MemberCalls) : AgentAdminRelay {
    override suspend fun changeAgent(
        workspaceId: String,
        kind: AgentChangeKind,
        agent: String?,
        body: JsonObject,
        key: IdempotencyKey,
    ): AgentChangeAnswer {
        val url = if (kind == AgentChangeKind.CREATE) {
            require(agent == null) { "a new agent has no key yet" }
            calls.workspaceUrl(workspaceId, "agents")
        } else {
            require(agent != null && AgentKeys.isValid(agent)) { "agent key is malformed" }
            calls.workspaceUrl(workspaceId, "agents", agent, kind.segment)
        }
        val answer = calls.post(url, jsonBody(JsonObject.serializer(), body), JsonObject.serializer(), key)
        return try {
            AgentChangeAnswer.parse(answer)
        } catch (e: IllegalArgumentException) {
            throw RelayError.Malformed(null, e)
        }
    }
}
