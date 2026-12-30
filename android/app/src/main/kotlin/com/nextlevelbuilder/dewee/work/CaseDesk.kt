package com.nextlevelbuilder.dewee.work

import com.nextlevelbuilder.dewee.core.DecisionOutcome
import com.nextlevelbuilder.dewee.core.DecisionOutcomes
import com.nextlevelbuilder.dewee.core.DecisionRefusal
import com.nextlevelbuilder.dewee.core.InteractionActions
import com.nextlevelbuilder.dewee.core.InteractionCase
import com.nextlevelbuilder.dewee.core.InteractionDecision
import com.nextlevelbuilder.dewee.core.InteractionDecisions
import com.nextlevelbuilder.dewee.core.InteractionResolveBody
import com.nextlevelbuilder.dewee.core.InteractionState
import com.nextlevelbuilder.dewee.core.actionsAt
import com.nextlevelbuilder.dewee.network.InboxRelay
import com.nextlevelbuilder.dewee.workspace.WorkspaceSession
import java.time.Instant
import kotlinx.coroutines.flow.StateFlow

/** Whether the case waits for this person at [now], here or where the agent asked it. */
fun InteractionCase.waitsForMe(now: Instant): Boolean = offeredAt(now) != InteractionActions() || mustChooseElsewhere(now)

/** A question with set options waits for this person, and this answer does not carry the options. */
fun InteractionCase.mustChooseElsewhere(now: Instant): Boolean =
    needsChoiceElsewhere && state == InteractionState.PENDING && canDecide && kind.isShown && deadlineAt?.isAfter(now) != false

/** What this person can do with the case here. One that mirrors a command approval is decided as that approval. */
fun InteractionCase.offeredAt(now: Instant): InteractionActions = if (mirrorsApproval) InteractionActions() else actionsAt(now)

/** Whether both are the same case to the person who read it. */
fun InteractionCase.isSameCaseAs(other: InteractionCase): Boolean =
    id == other.id && kind == other.kind && actionKind == other.actionKind && actionHash == other.actionHash &&
        actionSummary == other.actionSummary && actionFacts == other.actionFacts && choice == other.choice

/**
 * Reads and answers single cases an agent opened. An answer takes the case as the person read it:
 * the live one is read again first, and nothing is sent when it is no longer that case.
 */
class CaseDesk(
    private val session: WorkspaceSession,
    private val relay: InboxRelay,
    private val now: () -> Instant = Instant::now,
) {
    private val decisions = Decisions<InteractionResolveBody>(session)
    val attempts: StateFlow<Map<String, Attempt<InteractionResolveBody>>> = decisions.attempts

    suspend fun read(id: String): InteractionCase = relay.interaction(session.workspaceId, id)

    /**
     * [response] goes with [InteractionDecision.RESPOND] only. False when the decision cannot be
     * sent as it is, or another one on the case is under way.
     */
    fun decide(read: InteractionCase, decision: InteractionDecision, response: String? = null): Boolean {
        if (!read.offeredAt(now()).allows(decision)) return false
        val body = InteractionDecisions.body(read, decision, response) ?: return false
        return decisions.start(read.id, body, check = { check(read, decision) }) { key ->
            DecisionOutcomes.ofInteraction(decision, relay.resolveInteraction(session.workspaceId, read.id, body, key))
        }
    }

    fun dismiss(id: String) = decisions.dismiss(id)

    private suspend fun check(read: InteractionCase, decision: InteractionDecision): DecisionOutcome? {
        val live = relay.interaction(session.workspaceId, read.id)
        val at = now()
        return when {
            live.state == InteractionState.EXPIRED -> DecisionOutcome.Expired
            live.state != InteractionState.PENDING -> DecisionOutcome.ResolvedElsewhere
            live.deadlineAt?.isAfter(at) == false -> DecisionOutcome.Expired
            !live.isSameCaseAs(read) -> DecisionOutcome.Changed
            !live.canDecide -> DecisionOutcome.Refused(DecisionRefusal.ACCESS)
            !live.offeredAt(at).allows(decision) -> DecisionOutcome.Refused(DecisionRefusal.INVALID)
            else -> null
        }
    }
}

private fun InteractionActions.allows(decision: InteractionDecision): Boolean = when (decision) {
    InteractionDecision.APPROVE -> canApprove
    InteractionDecision.DENY -> canDeny
    InteractionDecision.RESPOND -> canRespond
    InteractionDecision.ASK_MORE -> canAskMore
}
