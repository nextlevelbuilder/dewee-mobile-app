package com.nextlevelbuilder.dewee.core

import java.time.Instant
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

enum class InteractionKind(override val wire: String) : WireValue {
    APPROVAL("approval"),
    CONSULTATION("consultation"),
    TAKEOVER("takeover"),
    UNKNOWN("unknown"),
    ;

    /** The kinds this app can show and answer. */
    val isShown: Boolean
        get() = this == APPROVAL || this == CONSULTATION
}

object InteractionKindSerializer :
    OpenEnumSerializer<InteractionKind>("InteractionKind", InteractionKind.entries, InteractionKind.UNKNOWN)

enum class InteractionState(override val wire: String) : WireValue {
    PENDING("pending"),
    APPROVED("approved"),
    DENIED("denied"),
    RESPONDED("responded"),
    EXPIRED("expired"),
    CANCELLED("cancelled"),
    REVOKED("revoked"),
    EXECUTING("executing"),
    COMPLETED("completed"),
    FAILED("failed"),
    UNKNOWN("unknown"),
}

object InteractionStateSerializer :
    OpenEnumSerializer<InteractionState>("InteractionState", InteractionState.entries, InteractionState.UNKNOWN)

enum class InteractionRisk(override val wire: String) : WireValue {
    LOW("low"),
    MEDIUM("medium"),
    HIGH("high"),
    CRITICAL("critical"),
    NONE(""),
    UNKNOWN("unknown"),
}

object InteractionRiskSerializer :
    OpenEnumSerializer<InteractionRisk>("InteractionRisk", InteractionRisk.entries, InteractionRisk.UNKNOWN)

/** One fact of the action. A withheld fact cannot be shown, so the action cannot be approved here. */
@Serializable
data class InteractionFact(
    val label: String,
    val value: String,
    val withheld: Boolean,
)

@Serializable
data class InteractionDelivery(
    val status: String,
    val reason: String,
)

@Serializable
data class InteractionOption(
    val id: String,
    val label: String,
    val description: String,
)

/**
 * A private choice. The server sends it with a single case only, and only to the person it asks.
 * Option ids are sent back and never shown.
 */
@Serializable
data class InteractionChoice(
    val title: String,
    val body: String,
    val multi: Boolean,
    val options: List<InteractionOption>,
) {
    /** False for a choice this app could not send back as it was meant. */
    val isAnswerable: Boolean
        get() {
            val ids = options.map { it.id }
            return ids.isNotEmpty() && ids.toSet().size == ids.size && ids.none { it.isBlank() || (multi && ',' in it) }
        }

    /** The selected ids in the order offered, as `response` takes them; null when nothing valid is selected. */
    fun response(selected: Collection<String>): String? {
        if (!isAnswerable) return null
        val chosen = options.map { it.id }.filter { it in selected }
        if (chosen.isEmpty() || chosen.size != selected.toSet().size || (!multi && chosen.size != 1)) return null
        return chosen.joinToString(",")
    }

    /** The names behind a `response`; empty when it names an option this case does not have. */
    fun labels(response: String): List<String> {
        val ids = if (multi) response.split(',') else listOf(response)
        return ids.map { id -> options.firstOrNull { it.id == id }?.label ?: return emptyList() }
    }
}

@Serializable
data class InteractionExecution(
    val outcome: String,
    @SerialName("executed_at") val executedAt: String,
)

/**
 * One case waiting for, or decided by, a person. List rows and details share this shape; the
 * fields from [requesterUserId] on are served with a single case only. Times are ISO text, empty
 * when unset.
 */
@Serializable
data class InteractionCase(
    val id: String,
    val code: String,
    @Serializable(with = InteractionKindSerializer::class) val kind: InteractionKind,
    @Serializable(with = InteractionStateSerializer::class) val state: InteractionState,
    @SerialName("agent_id") val agentId: String,
    @SerialName("agent_key") val agentKey: String,
    @SerialName("agent_name") val agentName: String,
    @SerialName("action_kind") val actionKind: String,
    @SerialName("action_hash") val actionHash: String,
    @SerialName("action_summary") val actionSummary: String,
    @SerialName("action_facts") val actionFacts: List<InteractionFact>,
    @Serializable(with = InteractionRiskSerializer::class) val risk: InteractionRisk,
    val deadline: String,
    val decision: String,
    @SerialName("decided_by") val decidedBy: String,
    @SerialName("decided_at") val decidedAt: String,
    val delivery: InteractionDelivery,
    @SerialName("can_decide") val canDecide: Boolean,
    @SerialName("can_ask_more") val canAskMore: Boolean,
    @SerialName("trace_id") val traceId: String,
    @SerialName("created_at") val createdAt: String,
    @SerialName("updated_at") val updatedAt: String,
    /** Whether an approved command ran; null for every other case. */
    @SerialName("command_execution") val commandExecution: InteractionExecution?,
    @SerialName("requester_user_id") val requesterUserId: String? = null,
    @SerialName("run_id") val runId: String? = null,
    @SerialName("grant_expires_at") val grantExpiresAt: String? = null,
    val response: String? = null,
    @SerialName("execution_result") val executionResult: String? = null,
    @SerialName("executed_at") val executedAt: String? = null,
    @SerialName("closed_reason") val closedReason: String? = null,
    @SerialName("closed_at") val closedAt: String? = null,
    val choice: InteractionChoice? = null,
) {
    init {
        require(id.isNotEmpty()) { "id is empty" }
    }

    /** A single case always says how it was answered and why it closed, even when both are empty. */
    internal fun requireDetail() {
        requireNotNull(response) { "response is missing" }
        requireNotNull(closedReason) { "closed_reason is missing" }
    }

    val hasWithheldFact: Boolean
        get() = actionFacts.any { it.withheld }

    /** Mirrors a command approval that the approvals list already shows and decides. */
    val mirrorsApproval: Boolean
        get() = actionKind == "exec.command"

    /** A question with set options; only the options answer it, never typed words. */
    val isChoice: Boolean
        get() = actionKind == "ui_action.choice"

    /** The options are not in this answer (a list row, or an older server), so none can be picked from it. */
    val needsChoiceElsewhere: Boolean
        get() = isChoice && choice?.isAnswerable != true

    val deadlineAt: Instant?
        get() = wireInstantOrNull(deadline)
}

@Serializable
data class InteractionList(
    val cases: List<InteractionCase>,
    @SerialName("next_cursor") val nextCursor: String? = null,
    val truncated: Boolean = false,
) {
    /** Whether the server holds cases this page does not show. */
    val hasMore: Boolean
        get() = truncated || !nextCursor.isNullOrEmpty()

    /**
     * The open cases a person may act on: pending, of a kind this app shows, not already in the
     * approvals list, each once, the soonest deadline first and then the oldest.
     */
    fun waiting(): List<InteractionCase> = cases
        .filter { it.state == InteractionState.PENDING && it.kind.isShown && !it.mirrorsApproval }
        .distinctBy { it.id }
        .sortedWith(
            compareBy<InteractionCase> { it.deadlineAt ?: Instant.MAX }
                .thenBy { wireInstantOrNull(it.createdAt) ?: Instant.MIN },
        )
}

@Serializable
data class InteractionEnvelope(
    @SerialName("case") val case: InteractionCase,
) {
    init {
        case.requireDetail()
    }
}

/** 409 of a case decision: the error plus the case as it stands. */
@Serializable
data class InteractionConflict(
    val error: ErrorBody,
    @SerialName("case") val case: InteractionCase,
) {
    init {
        case.requireDetail()
    }

    val reason: String?
        get() = error.reason
}

enum class InteractionDecision(override val wire: String) : WireValue {
    APPROVE("approve"),
    DENY("deny"),
    RESPOND("respond"),
    ASK_MORE("ask_more"),
    ;

    /** Whether [state] shows that this decision stands. An approved case goes on to run. */
    fun standsIn(state: InteractionState): Boolean = when (this) {
        APPROVE -> state == InteractionState.APPROVED || state == InteractionState.EXECUTING ||
            state == InteractionState.COMPLETED || state == InteractionState.FAILED
        DENY -> state == InteractionState.DENIED
        RESPOND -> state == InteractionState.RESPONDED
        // Asking for more leaves the case open; the server's 200 is the confirmation.
        ASK_MORE -> state == InteractionState.PENDING
    }
}

object InteractionDecisionSerializer :
    OpenEnumSerializer<InteractionDecision>("InteractionDecision", InteractionDecision.entries, InteractionDecision.DENY)

/** Body of `POST /interactions/{id}/resolve`. */
@Serializable
data class InteractionResolveBody(
    @Serializable(with = InteractionDecisionSerializer::class) val decision: InteractionDecision,
    @SerialName("expected_action_hash") val expectedActionHash: String,
    val response: String? = null,
)

/** What this person can do with a case at one moment. All false means it is only to be read. */
data class InteractionActions(
    val canApprove: Boolean = false,
    val canDeny: Boolean = false,
    val canRespond: Boolean = false,
    val canAskMore: Boolean = false,
)

fun InteractionCase.actionsAt(now: Instant): InteractionActions {
    val closed = state != InteractionState.PENDING || !canDecide || !kind.isShown ||
        !InteractionDecisions.isActionHash(actionHash) || deadlineAt?.isAfter(now) == false
    if (closed) return InteractionActions()
    return when (kind) {
        InteractionKind.APPROVAL -> InteractionActions(canApprove = !hasWithheldFact, canDeny = true, canAskMore = canAskMore)
        // A private choice takes one of its options and nothing else.
        InteractionKind.CONSULTATION ->
            InteractionActions(canRespond = !needsChoiceElsewhere, canAskMore = canAskMore && !isChoice)
        else -> InteractionActions()
    }
}

/** Builds the body of a case decision from the case the person read, or null when it cannot be sent. */
object InteractionDecisions {
    const val RESPONSE_MAX = 4000

    fun isActionHash(value: String): Boolean = TextRules.isPrintableAscii(value, 128)

    fun body(case: InteractionCase, decision: InteractionDecision, response: String? = null): InteractionResolveBody? {
        if (!isActionHash(case.actionHash)) return null
        if (decision == InteractionDecision.APPROVE && case.hasWithheldFact) return null
        if (decision != InteractionDecision.RESPOND) {
            return if (response == null) InteractionResolveBody(decision, case.actionHash) else null
        }
        val text = TextRules.paragraph(response.orEmpty(), RESPONSE_MAX) ?: return null
        if (case.isChoice) {
            val choice = case.choice ?: return null
            val selected = if (choice.multi) text.split(',') else listOf(text)
            if (choice.response(selected) != text) return null
        }
        return InteractionResolveBody(decision, case.actionHash, text)
    }
}
