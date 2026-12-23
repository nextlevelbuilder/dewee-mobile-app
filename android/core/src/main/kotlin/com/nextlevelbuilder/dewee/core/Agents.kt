package com.nextlevelbuilder.dewee.core

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

/** `GET /agents`: the agents this person can talk to. */
@Serializable
data class AgentList(
    val agents: List<Agent>,
    @SerialName("super_agent_key") val superAgentKey: String,
)

@Serializable
data class Agent(
    val key: String,
    val id: String,
    val name: String,
    /** Free text from the server; shown, never used to allow anything. */
    val status: String,
    val model: String,
    val provider: String,
    @SerialName("is_super") val isSuper: Boolean,
) {
    init {
        require(key.isNotEmpty()) { "key is empty" }
    }
}
