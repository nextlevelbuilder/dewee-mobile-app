package com.nextlevelbuilder.dewee.navigation

import com.nextlevelbuilder.dewee.core.AgentKeys
import com.nextlevelbuilder.dewee.core.SessionKeys
import com.nextlevelbuilder.dewee.core.WorkIds
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

/**
 * A screen on top of a tab, in the open workspace. Any screen may open any route: a search result
 * opens an agent, a task its run, a chat another chat. A route holds identifiers only, because it
 * is saved with the window; the screen reads the live state itself.
 *
 * To add one: add the case here with a stable [SerialName], and draw it in `RouteContent`.
 */
@Serializable
sealed interface AppRoute {
    /** Whether the identifiers can be sent to the relay at all; an invalid route is never opened. */
    val isValid: Boolean get() = true

    /** One of the member's own chats. */
    @Serializable
    @SerialName("chat")
    data class Chat(val sessionKey: String) : AppRoute {
        override val isValid: Boolean get() = SessionKeys.isValid(sessionKey)
    }

    /**
     * A chat that has no session key yet. [localId] is the open conversation's id, so a chat that
     * starts while another tab is shown is found again; after a relaunch it is an unsent new chat.
     * Without one it starts the new chat, with [agentKey] when the person came from an agent.
     */
    @Serializable
    @SerialName("new_chat")
    data class NewChat(val localId: String = "", val agentKey: String? = null) : AppRoute {
        override val isValid: Boolean get() = agentKey == null || AgentKeys.isValid(agentKey)
    }

    /** What one run did, step by step. */
    @Serializable
    @SerialName("run")
    data class Run(val runId: String) : AppRoute {
        override val isValid: Boolean get() = WorkIds.isRunId(runId)
    }

    /** One request for approval. */
    @Serializable
    @SerialName("approval")
    data class Approval(val id: String) : AppRoute {
        override val isValid: Boolean get() = WorkIds.isRowId(id)
    }

    /** One question or approval an agent opened with a person. */
    @Serializable
    @SerialName("case")
    data class Case(val id: String) : AppRoute {
        override val isValid: Boolean get() = WorkIds.isRowId(id)
    }

    /** The member's own requests that were decided, and what became of them. */
    @Serializable
    @SerialName("decided_approvals")
    data object DecidedApprovals : AppRoute

    /** What runs by itself, today's spend, and Pause all / Resume. */
    @Serializable
    @SerialName("automations")
    data object Automations : AppRoute

    /** One of the member's own agent tasks. */
    @Serializable
    @SerialName("task")
    data class Task(val id: String) : AppRoute {
        override val isValid: Boolean get() = WorkIds.isUuid(id)
    }

    @Serializable
    @SerialName("team_task")
    data class TeamTask(val teamId: String, val id: String) : AppRoute {
        override val isValid: Boolean get() = WorkIds.isUuid(teamId) && WorkIds.isUuid(id)
    }

    /** The form that creates an agent. */
    @Serializable
    @SerialName("new_agent")
    data object NewAgent : AppRoute

    /** Which tools one agent may use. */
    @Serializable
    @SerialName("agent_tools")
    data class AgentTools(val key: String) : AppRoute {
        override val isValid: Boolean get() = AgentKeys.isValid(key)
    }

    /** Whether a person is asked before one agent's connected tools act. */
    @Serializable
    @SerialName("agent_oversight")
    data class AgentOversight(val key: String) : AppRoute {
        override val isValid: Boolean get() = AgentKeys.isValid(key)
    }

    /** Group rooms and direct messages. */
    @Serializable
    @SerialName("rooms")
    data object Rooms : AppRoute

    @Serializable
    @SerialName("room")
    data class Room(val id: String) : AppRoute {
        override val isValid: Boolean get() = WorkIds.isUuid(id)
    }

    @Serializable
    @SerialName("new_room")
    data class NewRoom(val isDirect: Boolean) : AppRoute

    @Serializable
    @SerialName("room_members")
    data class RoomMembers(val id: String) : AppRoute {
        override val isValid: Boolean get() = WorkIds.isUuid(id)
    }

    @Serializable
    @SerialName("agent")
    data class Agent(val key: String) : AppRoute {
        override val isValid: Boolean get() = AgentKeys.isValid(key)
    }
}
