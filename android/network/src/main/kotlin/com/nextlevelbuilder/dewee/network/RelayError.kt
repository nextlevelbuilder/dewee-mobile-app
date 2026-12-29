package com.nextlevelbuilder.dewee.network

import com.nextlevelbuilder.dewee.core.ApprovalConflictState
import com.nextlevelbuilder.dewee.core.DecisionOutcome
import com.nextlevelbuilder.dewee.core.DecisionOutcomes
import com.nextlevelbuilder.dewee.core.ErrorBody
import com.nextlevelbuilder.dewee.core.InteractionCase
import com.nextlevelbuilder.dewee.core.RelayErrorKind
import com.nextlevelbuilder.dewee.core.SetupAction
import com.nextlevelbuilder.dewee.core.TeamTask
import com.nextlevelbuilder.dewee.core.reason
import kotlinx.serialization.json.JsonPrimitive

/**
 * Every relay failure the UI can explain. Each carries the request id the person can copy into a
 * support request; none carries a credential or a response body beyond the server's own message.
 */
sealed class RelayError(message: String, cause: Throwable? = null) : Exception(message, cause) {
    abstract val requestId: String?

    /** The server answered with the error envelope (or a status without one). */
    open class Server(
        val status: Int,
        val code: String,
        val serverMessage: String,
        val retryAfterSeconds: Long?,
        override val requestId: String?,
        /** The machine reason in the error's `details`, when the server gave one. */
        val reason: String? = null,
    ) : RelayError("HTTP $status $code") {
        /** The sign-in is gone for good: refreshing again cannot help. */
        val endsSignIn: Boolean
            get() = status == 401 || (status == 400 && code == "invalid_grant")

        val kind: RelayErrorKind
            get() = RelayErrorKind.of(status, code)
    }

    /** 409 of an approval decision, with the approval as it stands now. */
    class ApprovalConflict internal constructor(error: ErrorBody, requestId: String?, val approval: ApprovalConflictState) :
        Server(409, error.code, error.message, error.retryAfterSeconds, requestId, error.reason)

    /** 409 of a case decision, with the case as it stands now. */
    class InteractionConflict internal constructor(error: ErrorBody, requestId: String?, val case: InteractionCase) :
        Server(409, error.code, error.message, error.retryAfterSeconds, requestId, error.reason)

    /** 409 of a team review, with the task as it stands now. */
    class ReviewConflict internal constructor(error: ErrorBody, requestId: String?, val task: TeamTask) :
        Server(409, error.code, error.message, error.retryAfterSeconds, requestId, error.reason)

    /** 409 of a setup card's answer, with the card as it stands when the relay names it. */
    class SetupConflict internal constructor(
        error: ErrorBody,
        requestId: String?,
        val action: SetupAction?,
    ) : Server(409, error.code, error.message, error.retryAfterSeconds, requestId, error.reason) {
        /** Where a card that needs a secret is finished; check it against the server's console origin. */
        val consoleUrl: String? = (error.details?.get("console_url") as? JsonPrimitive)?.takeIf { it.isString }?.content
    }

    /**
     * No readable answer: offline, DNS, TLS, timeout or a connection lost mid-answer.
     * [mayHaveReachedServer] is false only when the request provably never left the device
     * (no route, DNS or connect failure, TLS handshake); otherwise the server may have acted on it.
     */
    class Network(
        override val requestId: String?,
        cause: Throwable,
        val mayHaveReachedServer: Boolean = true,
    ) : RelayError("network failure", cause) {
        companion object {
            /** Whether an I/O failure from executing a call could have happened after the request was sent. */
            fun mayHaveReachedServer(e: java.io.IOException): Boolean = when (e) {
                is java.net.UnknownHostException,
                is java.net.ConnectException,
                is java.net.NoRouteToHostException,
                is javax.net.ssl.SSLHandshakeException,
                -> false
                else -> true
            }
        }
    }

    /** An answer this build cannot read, or one larger than it accepts ([tooLarge]). */
    class Malformed(
        override val requestId: String?,
        cause: Throwable?,
        val tooLarge: Boolean = false,
    ) : RelayError("unreadable response", cause)

    /** No usable sign-in on this device. */
    class SignedOut : RelayError("signed out") {
        override val requestId: String? = null
    }
}

/**
 * What a failed decision means for the person. Only a failure that provably never left the device,
 * or a definite refusal, says that nothing happened; every other one is unknown.
 */
fun RelayError.toDecisionOutcome(): DecisionOutcome = when (this) {
    is RelayError.Server -> DecisionOutcomes.ofRefusal(status, code, reason)
    is RelayError.Network -> if (mayHaveReachedServer) DecisionOutcome.Unknown else DecisionOutcome.NotSent
    is RelayError.Malformed -> DecisionOutcome.Unknown
    is RelayError.SignedOut -> DecisionOutcome.SignedOut
}
