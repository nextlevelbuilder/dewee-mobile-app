package com.nextlevelbuilder.dewee.more

import com.nextlevelbuilder.dewee.core.DecisionOutcome
import com.nextlevelbuilder.dewee.core.DecisionRefusal

/** What to tell the person about a write they confirmed: a revoke, or a changed feature. */
enum class WriteResult {
    DONE,

    /** It may or may not have happened; the live state is read again. */
    UNCONFIRMED,

    /** The item is gone or changed meanwhile, so there was nothing left to do. */
    GONE,

    /** Nothing left the device. */
    NOT_SENT,
    SIGNED_OUT,
    DENIED,

    /** Refused for good: trying the same again changes nothing. */
    REFUSED,
}

fun DecisionOutcome.toWriteResult(): WriteResult = when (this) {
    DecisionOutcome.Resolved -> WriteResult.DONE
    DecisionOutcome.Unknown, DecisionOutcome.PriorOutcomeUnknown -> WriteResult.UNCONFIRMED
    DecisionOutcome.NotSent -> WriteResult.NOT_SENT
    DecisionOutcome.SignedOut -> WriteResult.SIGNED_OUT
    DecisionOutcome.Changed, DecisionOutcome.ResolvedElsewhere, DecisionOutcome.Expired -> WriteResult.GONE
    is DecisionOutcome.Refused -> when (reason) {
        DecisionRefusal.ACCESS, DecisionRefusal.MEMBERSHIP -> WriteResult.DENIED
        DecisionRefusal.INVALID, DecisionRefusal.UNSUPPORTED, DecisionRefusal.NOT_ACCEPTED -> WriteResult.REFUSED
    }
}
