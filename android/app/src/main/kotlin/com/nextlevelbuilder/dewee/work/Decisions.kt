package com.nextlevelbuilder.dewee.work

import com.nextlevelbuilder.dewee.core.DecisionOutcome
import com.nextlevelbuilder.dewee.core.IdempotencyKey
import com.nextlevelbuilder.dewee.network.RelayError
import com.nextlevelbuilder.dewee.network.toDecisionOutcome
import com.nextlevelbuilder.dewee.workspace.WorkspaceSession
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

/** One decision the person confirmed. [outcome] is null while the server has not answered. */
data class Attempt<out D>(
    val decision: D,
    val outcome: DecisionOutcome? = null,
    /** The request id of a failure, for the person to copy. */
    val requestId: String? = null,
)

/**
 * The decisions made on one kind of item in the open workspace, by item id. It is held with the
 * workspace, so a screen that was left and opened again finds the decision still under way or its
 * outcome, and the same item never takes two decisions at once.
 *
 * Nothing is ever sent again by itself. When the person repeats a decision whose outcome is
 * unknown, the same idempotency key goes with it.
 */
class Decisions<D : Any>(private val session: WorkspaceSession) {
    private val mutableAttempts = MutableStateFlow<Map<String, Attempt<D>>>(emptyMap())
    val attempts: StateFlow<Map<String, Attempt<D>>> = mutableAttempts.asStateFlow()

    /** The last decision per item that the server may hold without having said so. */
    private val unsettled = mutableMapOf<String, Pair<D, IdempotencyKey>>()

    /**
     * Reads the live state with [check] and, unless that already gives an outcome, sends the
     * decision with [send]. The write finishes even when the screen or the workspace is left, but
     * one that has not been sent by then is dropped. False when a decision on [id] is under way.
     */
    fun start(
        id: String,
        decision: D,
        check: suspend () -> DecisionOutcome?,
        send: suspend (IdempotencyKey) -> DecisionOutcome,
    ): Boolean {
        val running = attempts.value[id]
        if (running != null && running.outcome == null) return false
        put(id, Attempt(decision))
        session.scope.launch {
            val stopped = try {
                check()?.let { Attempt(decision, it) }
            } catch (e: RelayError) {
                Attempt(decision, unsent(e), e.requestId)
            }
            if (stopped != null) {
                put(id, stopped)
                session.requestRefresh()
            } else {
                put(id, write(id, decision, send))
            }
        }
        return true
    }

    /** The person has read the outcome and looks at the live item again. */
    fun dismiss(id: String) {
        if (attempts.value[id]?.outcome != null) mutableAttempts.update { it - id }
    }

    private suspend fun write(id: String, decision: D, send: suspend (IdempotencyKey) -> DecisionOutcome): Attempt<D> {
        val key = unsettled[id]?.takeIf { it.first == decision }?.second ?: IdempotencyKey.create()
        unsettled[id] = decision to key
        val done = try {
            Attempt(decision, session.confirmed { send(key) })
        } catch (e: RelayError) {
            Attempt(decision, e.toDecisionOutcome(), e.requestId)
        }
        // A request that never left says nothing about an earlier one with the same key.
        if (done.outcome != DecisionOutcome.Unknown && done.outcome != DecisionOutcome.NotSent) unsettled.remove(id)
        return done
    }

    /** The live state could not be read, so the decision itself was never sent. */
    private fun unsent(error: RelayError): DecisionOutcome =
        error.toDecisionOutcome().takeIf { it != DecisionOutcome.Unknown } ?: DecisionOutcome.NotSent

    private fun put(id: String, attempt: Attempt<D>) = mutableAttempts.update { it + (id to attempt) }
}
