package com.nextlevelbuilder.dewee.more

import com.nextlevelbuilder.dewee.core.CapAmounts
import com.nextlevelbuilder.dewee.core.CapWindow
import com.nextlevelbuilder.dewee.core.UsageCapPolicy
import com.nextlevelbuilder.dewee.core.followsAgentBudget
import com.nextlevelbuilder.dewee.network.RelayError
import com.nextlevelbuilder.dewee.network.WorkspaceDataRelay
import com.nextlevelbuilder.dewee.workspace.WorkspaceSession
import com.nextlevelbuilder.dewee.workspace.WriteProblem
import com.nextlevelbuilder.dewee.workspace.writeProblemOf
import java.math.BigDecimal
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

/** What the person typed for a cap. An empty field sets no limit of that kind. */
data class CapInput(
    val window: CapWindow = CapWindow.MONTH,
    val cost: String = "",
    val tokens: String = "",
    val isOn: Boolean = true,
)

/** Why the typed limits can't be sent. */
enum class CapInputProblem { NO_LIMIT, BAD_COST, BAD_TOKENS }

/** One change of a spend cap, from the form or the question to what the server answered. */
data class CapChange(
    /** The cap as the person saw it; null for a new one. */
    val policy: UsageCapPolicy?,
    val isRemoval: Boolean = false,
    val input: CapInput = CapInput(),
    val isSending: Boolean = false,
    val problem: WriteProblem? = null,
    val requestId: String? = null,
) {
    /** The fields as they were shown, so only what the person changed is sent. */
    val shownInput: CapInput? get() = policy?.let(::inputOf)

    val inputProblem: CapInputProblem?
        get() {
            if (isRemoval) return null
            val shown = shownInput
            val cost = input.cost.trim()
            val tokens = input.tokens.trim()
            return when {
                cost.isNotEmpty() && cost != shown?.cost && CapAmounts.costMicros(cost) == null -> CapInputProblem.BAD_COST
                tokens.isNotEmpty() && tokens != shown?.tokens && CapAmounts.tokens(tokens) == null -> CapInputProblem.BAD_TOKENS
                cost.isEmpty() && tokens.isEmpty() -> CapInputProblem.NO_LIMIT
                else -> null
            }
        }

    /**
     * Whether the same request may be sent again. A new cap takes no key, so one that may have been
     * made is never sent twice: the person looks at the list first.
     */
    val canSend: Boolean
        get() {
            if (isSending || inputProblem != null) return false
            val failed = problem ?: return true
            return failed == WriteProblem.NOT_SENT || failed == WriteProblem.RATE_LIMITED ||
                (failed == WriteProblem.UNCONFIRMED && (policy != null))
        }
}

/**
 * Creating, changing and removing the workspace's spend caps, for an owner or admin. Nothing is
 * counted as changed until the server says so; the list is read again after every attempt.
 */
class SpendCapStore(private val session: WorkspaceSession, private val relay: WorkspaceDataRelay) {
    private val mutableChange = MutableStateFlow<CapChange?>(null)
    val change: StateFlow<CapChange?> = mutableChange.asStateFlow()

    fun add() = open(CapChange(policy = null, input = CapInput(cost = PRESET_COST)))

    fun edit(policy: UsageCapPolicy) {
        if (!policy.followsAgentBudget) open(CapChange(policy, input = inputOf(policy)))
    }

    fun askRemove(policy: UsageCapPolicy) {
        if (!policy.followsAgentBudget) open(CapChange(policy, isRemoval = true))
    }

    fun type(input: CapInput) {
        val now = change.value ?: return
        if (now.isSending) return
        // A new cap that may exist already stays unsendable, whatever is typed after.
        val keeps = now.problem == WriteProblem.UNCONFIRMED && now.policy == null
        mutableChange.value = now.copy(input = input, problem = now.problem.takeIf { keeps }, requestId = now.requestId.takeIf { keeps })
    }

    /** Kept while a request is on its way: its outcome is still to be told, and no second cap is started. */
    fun dismiss() {
        if (change.value?.isSending == true) return
        mutableChange.value = null
    }

    fun confirm() {
        val asked = change.value ?: return
        if (!asked.canSend) return
        val sending = asked.copy(isSending = true, problem = null, requestId = null)
        mutableChange.value = sending
        session.scope.launch {
            val after = try {
                send(asked)?.let { asked.copy(problem = it) }
            } catch (e: RelayError) {
                asked.copy(problem = writeProblemOf(e), requestId = e.requestId)
            }
            if (change.value === sending) mutableChange.value = after
        }
    }

    private fun open(next: CapChange) {
        if (change.value?.isSending != true) mutableChange.value = next
    }

    /** Null when the server confirmed it. */
    private suspend fun send(asked: CapChange): WriteProblem? {
        val workspace = session.workspaceId
        val shown = asked.policy
        if (shown == null) {
            session.confirmed { relay.createUsageCap(workspace, newCap(asked.input)) }
            return null
        }
        // The server keeps no version, so the cap is read right before it is changed.
        val live = try {
            relay.usageCaps(workspace).policies.firstOrNull { it.id == shown.id }
        } catch (e: RelayError) {
            // The change itself was never sent.
            return writeProblemOf(e).takeIf { it != WriteProblem.UNCONFIRMED } ?: WriteProblem.NOT_SENT
        }
        val problem = when {
            live == null -> WriteProblem.GONE
            live.followsAgentBudget || live.updatedAt != shown.updatedAt -> WriteProblem.CONFLICT
            else -> null
        }
        if (problem != null) {
            session.requestRefresh()
            return problem
        }
        if (asked.isRemoval) {
            session.confirmed { relay.deleteUsageCap(workspace, shown.id) }
        } else {
            val body = changes(asked)
            if (body.isNotEmpty()) session.confirmed { relay.updateUsageCap(workspace, shown.id, body) }
        }
        return null
    }

    private fun newCap(input: CapInput): JsonObject = buildJsonObject {
        put("window", input.window.wire)
        CapAmounts.costMicros(input.cost)?.let { put("max_cost_micros", it) }
        CapAmounts.tokens(input.tokens)?.let { put("max_tokens", it) }
        put("enabled", input.isOn)
    }

    private fun changes(asked: CapChange): JsonObject {
        val before = checkNotNull(asked.shownInput)
        val input = asked.input
        return buildJsonObject {
            if (input.cost.trim() != before.cost) {
                put("max_cost_micros", CapAmounts.costMicros(input.cost)?.let { JsonPrimitive(it) } ?: JsonNull)
            }
            if (input.tokens.trim() != before.tokens) {
                put("max_tokens", CapAmounts.tokens(input.tokens)?.let { JsonPrimitive(it) } ?: JsonNull)
            }
            if (input.isOn != before.isOn) put("enabled", input.isOn)
        }
    }

    private companion object {
        /** A first monthly limit the person can change before saving. */
        const val PRESET_COST = "50"
    }
}

/** The fields of an existing cap, the cost in dollars with all the digits the server holds. */
internal fun inputOf(policy: UsageCapPolicy): CapInput = CapInput(
    window = CapWindow.entries.firstOrNull { it.wire == policy.window } ?: CapWindow.MONTH,
    cost = policy.maxCostMicros?.let { BigDecimal.valueOf(it, 6).stripTrailingZeros().toPlainString() }.orEmpty(),
    tokens = policy.maxTokens?.toString().orEmpty(),
    isOn = policy.enabled,
)
