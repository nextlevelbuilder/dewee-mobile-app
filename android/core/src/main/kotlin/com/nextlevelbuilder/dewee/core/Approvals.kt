package com.nextlevelbuilder.dewee.core

import java.time.Instant
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

enum class ApprovalStatus(override val wire: String) : WireValue {
    PENDING("pending"),
    APPROVED("approved"),
    DENIED("denied"),
    EXPIRED("expired"),
    UNKNOWN("unknown"),
}

object ApprovalStatusSerializer :
    OpenEnumSerializer<ApprovalStatus>("ApprovalStatus", ApprovalStatus.entries, ApprovalStatus.UNKNOWN)

/** Why the server withholds approve from this person; a denial may still be possible. */
enum class ApproveBlockedReason(override val wire: String) : WireValue {
    REQUESTER_CANNOT_DECIDE("requester_cannot_decide"),
    DRAFT_CHANGED("draft_changed"),
    OPTIMIZER_DRAFT("optimizer_draft"),
    INVALID_SCOPE("invalid_scope"),
    UNKNOWN("unknown"),
}

object ApproveBlockedReasonSerializer : OpenEnumSerializer<ApproveBlockedReason>(
    "ApproveBlockedReason",
    ApproveBlockedReason.entries,
    ApproveBlockedReason.UNKNOWN,
)

/** Whose approvals a list or read is about. Only the workspace-wide one is this person's to decide. */
enum class ApprovalScope(override val wire: String) : WireValue {
    MINE("mine"),
    WORKSPACE("workspace"),
}

/** One approval as the relay serves it. Times are epoch seconds; 0 means unset. */
@Serializable
data class Approval(
    val id: String,
    @SerialName("external_id") val externalId: String,
    @SerialName("approval_type") val approvalType: String,
    @SerialName("agent_id") val agentId: String,
    @SerialName("session_key") val sessionKey: String,
    @SerialName("requester_user_id") val requesterUserId: String,
    @SerialName("command_summary") val commandSummary: String,
    val command: String,
    @SerialName("command_hash") val commandHash: String,
    @SerialName("risk_class") val riskClass: String,
    @SerialName("working_directory") val workingDirectory: String,
    @SerialName("matched_rule") val matchedRule: String,
    @SerialName("request_reason") val requestReason: String,
    @SerialName("expected_effects") val expectedEffects: String,
    @Serializable(with = ApprovalStatusSerializer::class) val status: ApprovalStatus,
    @SerialName("display_state") val displayState: String,
    @SerialName("resolver_user_id") val resolverUserId: String,
    @SerialName("decision_reason") val decisionReason: String,
    @SerialName("execution_outcome") val executionOutcome: String,
    @SerialName("created_at") val createdAtSeconds: Double,
    @SerialName("updated_at") val updatedAtSeconds: Double,
    @SerialName("resolved_at") val resolvedAtSeconds: Double,
    @SerialName("executed_at") val executedAtSeconds: Double,
    @SerialName("expires_at") val expiresAtSeconds: Double,
    val expired: Boolean,
    val actionable: Boolean,
    @SerialName("approve_allowed") val approveAllowed: Boolean,
    @SerialName("approve_blocked_reason")
    @Serializable(with = ApproveBlockedReasonSerializer::class)
    val approveBlockedReason: ApproveBlockedReason? = null,
    val evidence: JsonObject,
) {
    init {
        require(id.isNotEmpty()) { "id is empty" }
    }

    /** What a list row shows: the server's summary, else the command itself. */
    val summary: String
        get() = commandSummary.ifBlank { command }

    val isWorkflow: Boolean
        get() = approvalType == WORKFLOW_NODE || approvalType == WORKFLOW_PUBLISH

    val isWorkflowPublish: Boolean
        get() = approvalType == WORKFLOW_PUBLISH

    val createdAt: Instant?
        get() = epochSeconds(createdAtSeconds)

    val expiresAt: Instant?
        get() = epochSeconds(expiresAtSeconds)

    val resolvedAt: Instant?
        get() = epochSeconds(resolvedAtSeconds)

    /** One named fact of the request, or null when the server did not send readable text for it. */
    fun evidenceText(key: String): String? = evidence.textOrNull(key)?.takeIf { it.length <= EVIDENCE_VALUE_MAX }

    val requester: ApprovalRequester
        get() {
            val agent = agentId.ifEmpty { if (isWorkflow) evidenceText(REQUESTED_BY_AGENT).orEmpty() else "" }
            return when {
                agent.isNotEmpty() -> ApprovalRequester.Agent(agent)
                requesterUserId.isNotEmpty() -> ApprovalRequester.Person(requesterUserId)
                else -> ApprovalRequester.Unknown
            }
        }

    /** What became of an approved request, when the server says so. */
    val followUp: ApprovalFollowUp?
        get() = if (status != ApprovalStatus.APPROVED) null else ApprovalFollowUp.fromWire(displayState)

    companion object {
        const val WORKFLOW_NODE = "workflow_node"
        const val WORKFLOW_PUBLISH = "workflow_publish"
        private const val REQUESTED_BY_AGENT = "requested_by_agent_id"
        private const val EVIDENCE_VALUE_MAX = 2000
        private const val MAX_EPOCH_SECONDS = 253_402_300_799.0

        private fun epochSeconds(value: Double): Instant? =
            if (value > 0 && value <= MAX_EPOCH_SECONDS) Instant.ofEpochMilli((value * 1000).toLong()) else null
    }
}

/** Who asked. A request that names nobody is shown as such, never as the person's own. */
sealed interface ApprovalRequester {
    data class Agent(val id: String) : ApprovalRequester

    data class Person(val userId: String) : ApprovalRequester

    data object Unknown : ApprovalRequester
}

enum class ApprovalFollowUp(override val wire: String) : WireValue {
    RUNNING("running"),
    COMPLETED("completed"),
    FAILED("failed"),
    OUTCOME_UNKNOWN("outcome_unknown"),
    ;

    companion object {
        fun fromWire(value: String): ApprovalFollowUp? = entries.firstOrNull { it.wire == value }
    }
}

@Serializable
data class ApprovalList(
    val approvals: List<Approval>,
    /** The length of this page, not a count of every match. */
    val total: WireCount,
    @SerialName("contract_version") val contractVersion: String,
)

@Serializable
data class ApprovalEnvelope(val approval: Approval)

/** The approval inside a 409: enough to update a view, never the command or who decided. */
@Serializable
data class ApprovalConflictState(
    val id: String,
    @Serializable(with = ApprovalStatusSerializer::class) val status: ApprovalStatus,
    @SerialName("display_state") val displayState: String,
    val expired: Boolean,
    val actionable: Boolean,
    @SerialName("resolved_at") val resolvedAtSeconds: Double,
) {
    init {
        require(id.isNotEmpty()) { "id is empty" }
    }
}

@Serializable
data class ApprovalConflict(
    val error: ErrorBody,
    val approval: ApprovalConflictState,
) {
    val reason: String?
        get() = error.reason
}

/** Body of an approve or a deny. `reason` is required to deny. */
@Serializable
data class ApprovalDecisionBody(
    @SerialName("command_hash") val commandHash: String? = null,
    val reason: String? = null,
    @SerialName("confirm_unknown_outcome") val confirmUnknownOutcome: Boolean? = null,
)

/** What this person can do with an approval at one moment. A screen reads it again right before it sends. */
sealed interface ApprovalActionability {
    /** [approveBlocked] explains a withheld approve; null with [canApprove] false means no known reason. */
    data class Open(
        val canApprove: Boolean,
        val canDeny: Boolean,
        val approveBlocked: ApproveBlockedReason?,
    ) : ApprovalActionability

    /** Waiting, but someone else decides it. */
    data object WaitingForOthers : ApprovalActionability

    data object Expired : ApprovalActionability

    /** Decided, withdrawn, or in a state this build does not know. */
    data object Closed : ApprovalActionability
}

/**
 * [canDecide] is true only for an approval read with the workspace scope. The device clock can
 * only close a request early; it never reopens one the server closed.
 */
fun Approval.actionabilityAt(now: Instant, canDecide: Boolean): ApprovalActionability {
    val deadline = expiresAt
    if (expired || status == ApprovalStatus.EXPIRED) return ApprovalActionability.Expired
    if (status != ApprovalStatus.PENDING) return ApprovalActionability.Closed
    if (deadline != null && !deadline.isAfter(now)) return ApprovalActionability.Expired
    if (!actionable) return ApprovalActionability.Closed
    if (!canDecide) return ApprovalActionability.WaitingForOthers
    // The person must be able to read what runs, and the server must be told exactly what they read.
    val readable = (command.isNotBlank() && ApprovalDecisions.isCommandHash(commandHash)) || isWorkflow
    return ApprovalActionability.Open(
        canApprove = approveAllowed && readable,
        canDeny = isWorkflow || ApprovalDecisions.isCommandHash(commandHash),
        approveBlocked = if (approveAllowed) null else approveBlockedReason,
    )
}

/** Builds the body of a decision from the approval the person read, or null when it cannot be sent. */
object ApprovalDecisions {
    const val REASON_MAX = 1000

    fun isCommandHash(value: String): Boolean = TextRules.isPrintableAscii(value, 256)

    /** [confirmUnknownOutcome] is set only after the person accepted that an earlier run may already have acted. */
    fun approve(approval: Approval, reason: String? = null, confirmUnknownOutcome: Boolean = false): ApprovalDecisionBody? {
        val hash = hashOf(approval) ?: return null
        val text = reason?.takeIf { it.isNotBlank() }?.let { TextRules.paragraph(it, REASON_MAX) ?: return null }
        return ApprovalDecisionBody(hash.ifEmpty { null }, text, if (confirmUnknownOutcome) true else null)
    }

    fun deny(approval: Approval, reason: String): ApprovalDecisionBody? {
        val hash = hashOf(approval) ?: return null
        val text = TextRules.paragraph(reason, REASON_MAX) ?: return null
        return ApprovalDecisionBody(hash.ifEmpty { null }, text)
    }

    /** Only a workflow approval may be served, and decided, without a hash. */
    private fun hashOf(approval: Approval): String? = when {
        isCommandHash(approval.commandHash) -> approval.commandHash
        approval.commandHash.isEmpty() && approval.isWorkflow -> ""
        else -> null
    }
}

/** The machine reason inside an error's `details`. */
val ErrorBody.reason: String?
    get() = (details?.get("reason") as? JsonPrimitive)?.takeIf { it.isString }?.content
