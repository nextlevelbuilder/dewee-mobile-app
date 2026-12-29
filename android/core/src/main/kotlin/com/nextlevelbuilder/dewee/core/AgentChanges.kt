package com.nextlevelbuilder.dewee.core

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

/**
 * Changes to agents: creating one, its tool policy and its human oversight. The Gateway may answer
 * any of them with an approval that has to be decided first; the same change is then sent again with
 * the approval's id and the same idempotency key.
 */
enum class AgentChangeKind(val segment: String) { CREATE(""), TOOLS("tools"), OVERSIGHT("oversight") }

@Serializable
data class AgentApproval(
    val status: String,
    @SerialName("approval_id") val approvalId: String,
    @SerialName("decision_deadline") val decisionDeadline: String,
    /** The person asking is the one who decides. */
    @SerialName("self_decided") val selfDecided: Boolean = false,
    /** It can only be turned down, so approving is never offered and waiting is pointless. */
    @SerialName("deny_only") val denyOnly: Boolean = false,
    /** Present when the approval can be read and decided as a case in this app. */
    @SerialName("interaction_path") val interactionPath: String? = null,
) {
    init {
        require(status == "pending") { "status is not pending" }
        require(approvalId.isNotEmpty() && approvalId.length <= 128) { "approval_id is malformed" }
    }

    /** The case to open, when the app can decide this approval itself. */
    val caseId: String?
        get() = approvalId.lowercase().takeIf { interactionPath != null && WorkIds.isRowId(it) }
}

@Serializable
data class AgentApprovalEnvelope(val approval: AgentApproval)

@Serializable
data class AgentCreated(val ok: Boolean, val agentId: String)

sealed interface AgentChangeAnswer {
    data class Done(val body: JsonObject) : AgentChangeAnswer

    data class Waiting(val approval: AgentApproval) : AgentChangeAnswer

    companion object {
        fun parse(body: JsonObject): AgentChangeAnswer {
            if (body.child("approval") == null) return Done(body)
            return Waiting(RelayJson.json.decodeFromJsonElement(AgentApprovalEnvelope.serializer(), body).approval)
        }
    }
}

/** What a person fills in for a new agent. Everything left out follows the workspace. */
data class NewAgent(
    val name: String,
    val emoji: String = "",
    val description: String = "",
    val monthlyBudgetCents: Long? = null,
) {
    fun body(): JsonObject = buildJsonObject {
        put("name", name.trim())
        emoji.trim().takeIf { it.isNotEmpty() }?.let { put("emoji", it) }
        description.trim().takeIf { it.isNotEmpty() }?.let { put("agent_description", it) }
        monthlyBudgetCents?.let { put("budget_monthly_cents", it) }
    }

    val isValid: Boolean
        get() = name.trim().length in 1..100 && emoji.trim().length <= 16 && description.trim().length <= 2000 &&
            (monthlyBudgetCents == null || monthlyBudgetCents in 0..100_000_000)
}

enum class ToolProfile(val wire: String) { FULL("full"), CODING("coding"), MESSAGING("messaging"), MINIMAL("minimal") }

/** Groups of tools a person can block by what they let an agent do. */
enum class ToolGroup(val wire: String) {
    WEB("group:web"),
    COMMANDS("group:runtime"),
    FILES("group:fs"),
    MESSAGES("group:messaging"),
}

/** An agent's tool policy and the version a change of it has to name. */
data class ToolPolicy(
    /** Empty means no restriction, like `full`; a name this build does not know is kept as it is. */
    val profile: String,
    val blocked: List<String>,
    val version: String,
) {
    companion object {
        /** Reads the answer of a `validate_only` preview. */
        fun parse(body: JsonObject): ToolPolicy {
            require(body.isTrue("validateOnly")) { "validateOnly is not true" }
            val current = body.requiredObject("current")
            return ToolPolicy(
                profile = current.text("profile"),
                blocked = current.texts("deny"),
                version = requireNotNull(body.textOrNull("version")) { "version is missing" },
            )
        }

        fun preview(): JsonObject = buildJsonObject { put("validate_only", true) }

        /** Only what differs from [current] is sent, so rules set elsewhere stay. */
        fun change(current: ToolPolicy, profile: ToolProfile?, blocked: Set<ToolGroup>): JsonObject? {
            val add = ToolGroup.entries.filter { it in blocked && it.wire !in current.blocked }.map { it.wire }
            val remove = ToolGroup.entries.filter { it !in blocked && it.wire in current.blocked }.map { it.wire }
            val newProfile = profile?.takeIf { it != current.knownProfile }
            if (add.isEmpty() && remove.isEmpty() && newProfile == null) return null
            return buildJsonObject {
                newProfile?.let { put("profile", it.wire) }
                if (add.isNotEmpty()) put("deny_add", JsonArray(add.map(::JsonPrimitive)))
                if (remove.isNotEmpty()) put("deny_remove", JsonArray(remove.map(::JsonPrimitive)))
                put("expected_version", current.version)
            }
        }
    }

    val knownProfile: ToolProfile?
        get() = if (profile.isEmpty()) ToolProfile.FULL else ToolProfile.entries.firstOrNull { it.wire == profile }
}

/** The two oversight choices the app offers; finer rules are written in the console. */
object Oversight {
    /**
     * A person is asked before connected tools act, decided by owners and admins. With
     * [onlyIfUnset] the server refuses it when the agent already has rules of its own.
     */
    fun askFirst(onlyIfUnset: Boolean): JsonObject = buildJsonObject {
        put("action", "set")
        put(
            "config",
            buildJsonObject {
                put("actions", JsonArray(listOf(buildJsonObject { put("action", "*"); put("approval", "ask") })))
                put("backup", buildJsonObject { put("role", "admin") })
            },
        )
        if (onlyIfUnset) put("expected_hash", "")
    }

    /** Back to the workspace's own rule. */
    fun clear(): JsonObject = buildJsonObject { put("action", "clear") }
}
