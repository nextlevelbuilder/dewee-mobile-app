package com.nextlevelbuilder.dewee.core

/**
 * What is known after a person decided something: an approval, a case, a review, a stop or a
 * revoke. Nothing counts as decided until the server's own answer says so.
 */
sealed interface DecisionOutcome {
    /** The server confirmed this person's decision. */
    data object Resolved : DecisionOutcome

    /** Someone else, or an earlier request, already decided it. Show the live state. */
    data object ResolvedElsewhere : DecisionOutcome

    data object Expired : DecisionOutcome

    /** It is no longer the request the person read, or no longer waits. Read it again; nothing ran. */
    data object Changed : DecisionOutcome

    /** An earlier run may already have acted; approving again needs the person's explicit consent. */
    data object PriorOutcomeUnknown : DecisionOutcome

    /** A definite refusal: nothing ran, and sending it again would be refused again. */
    data class Refused(
        val reason: DecisionRefusal,
        val approveBlocked: ApproveBlockedReason? = null,
    ) : DecisionOutcome

    /** The request never left the device. */
    data object NotSent : DecisionOutcome

    data object SignedOut : DecisionOutcome

    /**
     * The decision may or may not have been applied. Retry only with the same idempotency key, or
     * read the live state; never send a new decision.
     */
    data object Unknown : DecisionOutcome

    val mayHaveBeenApplied: Boolean
        get() = this == Resolved || this == Unknown
}

enum class DecisionRefusal {
    ACCESS,
    MEMBERSHIP,
    INVALID,
    UNSUPPORTED,

    /** The server refused it for a reason this build cannot name. */
    NOT_ACCEPTED,
}

/** Maps the relay's answers to a [DecisionOutcome]. Pure, so the inbox and the tasks screens agree. */
object DecisionOutcomes {
    /** A 200 confirms only when the returned approval carries this person's own decision. */
    fun ofApproval(approved: Boolean, answer: Approval): DecisionOutcome {
        val expected = if (approved) ApprovalStatus.APPROVED else ApprovalStatus.DENIED
        return if (answer.status == expected) DecisionOutcome.Resolved else DecisionOutcome.Unknown
    }

    fun ofInteraction(decision: InteractionDecision, answer: InteractionCase): DecisionOutcome =
        if (decision.standsIn(answer.state)) DecisionOutcome.Resolved else DecisionOutcome.Unknown

    fun ofReview(approved: Boolean, answer: TeamTask): DecisionOutcome {
        val expected = if (approved) TeamTaskStatus.COMPLETED else TeamTaskStatus.CANCELLED
        return if (answer.status == expected) DecisionOutcome.Resolved else DecisionOutcome.Unknown
    }

    /** A task that finished by itself before the stop reached it was not stopped by this person. */
    fun ofStop(answer: NativeTask): DecisionOutcome = when (answer.state) {
        NativeTaskState.STOPPED -> DecisionOutcome.Resolved
        NativeTaskState.COMPLETED, NativeTaskState.FAILED -> DecisionOutcome.ResolvedElsewhere
        else -> DecisionOutcome.Unknown
    }

    fun ofDeviceRevoke(answer: Device): DecisionOutcome =
        if (answer.state == DeviceState.REVOKED) DecisionOutcome.Resolved else DecisionOutcome.Unknown

    fun ofGrantRevoke(answer: DeviceGrant): DecisionOutcome =
        if (answer.state == DeviceGrantState.REVOKED) DecisionOutcome.Resolved else DecisionOutcome.Unknown

    /** [reason] is the machine reason in the error's `details`, when there is one. */
    fun ofRefusal(status: Int, code: String, reason: String?): DecisionOutcome {
        if (reason == KEY_REUSED || code == "IDEMPOTENCY_KEY_REUSED") return DecisionOutcome.Unknown
        return when (code) {
            "approval_expired" -> DecisionOutcome.Expired
            "approval_conflict" -> approvalConflict(reason)
            "interaction_conflict" -> interactionConflict(reason)
            "action_closed" -> if (reason == "retry_budget_exhausted") {
                DecisionOutcome.Refused(DecisionRefusal.NOT_ACCEPTED)
            } else {
                DecisionOutcome.ResolvedElsewhere
            }
            else -> ofKind(RelayErrorKind.of(status, code))
        }
    }

    private fun approvalConflict(reason: String?): DecisionOutcome {
        val blocked = ApproveBlockedReasonSerializer.fromWire(reason)
        if (blocked != ApproveBlockedReason.UNKNOWN) return DecisionOutcome.Refused(DecisionRefusal.NOT_ACCEPTED, blocked)
        return when (reason) {
            "expired" -> DecisionOutcome.Expired
            "already_decided" -> DecisionOutcome.ResolvedElsewhere
            "command_changed", "approval_run_not_waiting" -> DecisionOutcome.Changed
            "approval_prior_outcome_unknown" -> DecisionOutcome.PriorOutcomeUnknown
            "approve_not_allowed", "confirmation_not_applicable" -> DecisionOutcome.Refused(DecisionRefusal.INVALID)
            else -> DecisionOutcome.Refused(DecisionRefusal.NOT_ACCEPTED)
        }
    }

    private fun interactionConflict(reason: String?): DecisionOutcome = when (reason) {
        "case_expired" -> DecisionOutcome.Expired
        "already_resolved", "already_decided", "invalid_transition" -> DecisionOutcome.ResolvedElsewhere
        // Any other conflict comes with the case as it stands, so the person reads that.
        else -> DecisionOutcome.Changed
    }

    private fun ofKind(kind: RelayErrorKind): DecisionOutcome = when (kind) {
        RelayErrorKind.SIGNED_OUT -> DecisionOutcome.SignedOut
        RelayErrorKind.DENIED -> DecisionOutcome.Refused(DecisionRefusal.ACCESS)
        RelayErrorKind.NOT_A_MEMBER -> DecisionOutcome.Refused(DecisionRefusal.MEMBERSHIP)
        RelayErrorKind.INVALID, RelayErrorKind.TOO_LARGE, RelayErrorKind.MEDIA_REFUSED ->
            DecisionOutcome.Refused(DecisionRefusal.INVALID)
        RelayErrorKind.UNSUPPORTED -> DecisionOutcome.Refused(DecisionRefusal.UNSUPPORTED)
        RelayErrorKind.NOT_FOUND, RelayErrorKind.CONFLICT -> DecisionOutcome.Changed
        RelayErrorKind.RATE_LIMITED, RelayErrorKind.UNAVAILABLE, RelayErrorKind.OUTCOME_UNKNOWN, RelayErrorKind.UNKNOWN ->
            DecisionOutcome.Unknown
    }

    private const val KEY_REUSED = "idempotency_key_reused"
}
