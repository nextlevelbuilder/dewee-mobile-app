package com.nextlevelbuilder.dewee.chat

import com.nextlevelbuilder.dewee.core.Agent
import com.nextlevelbuilder.dewee.core.AgentKeys
import com.nextlevelbuilder.dewee.core.ChatSessionSummary

/** Who answers in a chat, as far as this device knows. */
sealed interface ChatAgent {
    data object Super : ChatAgent

    data class Named(val name: String) : ChatAgent

    data object Unknown : ChatAgent

    companion object {
        fun of(chat: ChatConversation.State, session: ChatSessionSummary?, agents: ChatStore.Agents): ChatAgent {
            val key = session?.agentKey ?: chat.agentKey
                // No agent is named only where Super Agent is meant: in a chat that was not started yet.
                ?: return if (chat.sessionKey == null) Super else Unknown
            return of(key, agents)
        }

        /** The agent a chat of the list belongs to. */
        fun of(key: String, agents: ChatStore.Agents): ChatAgent {
            val list = (agents as? ChatStore.Agents.Ready)?.list ?: return Unknown
            val agent = list.agents.firstOrNull { it.key == key }
            return when {
                key == list.superAgentKey || agent?.isSuper == true -> Super
                agent == null -> Unknown
                else -> Named(agent.name.ifBlank { agent.key })
            }
        }

        /** The other agents a new chat can go to; Super Agent is always offered by itself. */
        fun choices(agents: ChatStore.Agents.Ready): List<Agent> =
            agents.list.agents.filter { !it.isSuper && it.key != agents.list.superAgentKey && AgentKeys.isValid(it.key) }
    }
}
