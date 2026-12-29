package com.nextlevelbuilder.dewee.chat

import com.nextlevelbuilder.dewee.core.ChatStreamEvent
import com.nextlevelbuilder.dewee.core.RecoveryAction
import com.nextlevelbuilder.dewee.network.RelayError

/**
 * Why a chat action did not finish, what the person can do next, and the request id to copy.
 *
 * The recovery never resends a turn the Gateway may already have accepted: such a turn is
 * reconciled through history first (UX-AX standards, "never claim automatic blind retry on
 * uncertain effects").
 */
data class ChatFailure(val kind: Kind, val recovery: Recovery, val requestId: String?) {
    enum class Kind {
        /** No connection; nothing was sent. */
        OFFLINE,

        /** The sign-in, membership or permission ended (or `chat.stopped`: access changed mid-reply). */
        ACCESS_ENDED,

        /** Too many requests; wait, then retry. */
        RATE_LIMITED,

        /** The connection ended before the reply finished; history decides what was saved. */
        UNKNOWN_OUTCOME,

        /** The reply failed on the Gateway. */
        REPLY_FAILED,

        /** The Gateway asks for a new chat (this one cannot continue). */
        START_NEW_CHAT,

        /** The workspace's AI provider needs the owner's attention. */
        PROVIDER_SETTINGS,

        /** The stop request could not be confirmed. */
        STOP_UNCONFIRMED,

        /** Earlier messages could not be read. */
        HISTORY_UNAVAILABLE,

        /**
         * A new chat's turn may have been accepted but its chat was never named, so this device
         * cannot read it back; the chat list may already show it.
         */
        CHECK_CHATS,

        /** This chat is already replying, so the message was refused before anything ran. */
        RUN_IN_PROGRESS,

        /** The files' references were already used or no longer open; they must be attached again. */
        FILES_USED,

        /** The agent chosen for a new chat cannot be reached any more. */
        AGENT_UNAVAILABLE,

        /** The chat is longer than one load reads; the newest messages are still to come. */
        HISTORY_INCOMPLETE,

        /** The reply to a setup card's answer did not finish; the card says whether to send it again. */
        HAND_OVER_UNFINISHED,

        /** The chat is replying, so a setup card's answer was not handed over. */
        HAND_OVER_BUSY,
    }

    sealed interface Recovery {
        /** The turn never reached the Gateway: sending it again is safe. */
        data class Resend(val text: String) : Recovery

        /** The turn may have landed: read history, and only give the text back if it did not. */
        data class Reconcile(val text: String) : Recovery

        /** Ask the Gateway to stop this chat's run again. */
        data object StopAgain : Recovery

        /** Read the chat's history again. */
        data object ReloadHistory : Recovery

        /** Read on from the last message shown. */
        data object ContinueHistory : Recovery

        /** Nothing to retry here; the sentence says what to do instead. */
        data object None : Recovery
    }

    val canRetry: Boolean get() = recovery != Recovery.None

    companion object {
        /**
         * A thrown error from a call. [mayHaveLanded] is true once the Gateway may hold the turn
         * (the stream opened, or the request may have left the device).
         */
        fun from(error: Throwable, turnText: String?, mayHaveLanded: Boolean): ChatFailure {
            val retry: Recovery = when {
                turnText == null -> Recovery.None
                mayHaveLanded -> Recovery.Reconcile(turnText)
                else -> Recovery.Resend(turnText)
            }
            return when (error) {
                is RelayError.SignedOut -> ChatFailure(Kind.ACCESS_ENDED, Recovery.None, null)
                is RelayError.Network ->
                    ChatFailure(if (mayHaveLanded) Kind.UNKNOWN_OUTCOME else Kind.OFFLINE, retry, error.requestId)
                is RelayError.Server -> when (error.status) {
                    409 -> if (turnText == null) {
                        ChatFailure(Kind.REPLY_FAILED, Recovery.None, error.requestId)
                    } else {
                        // A conflict means the chat is not what this device thought: read it.
                        ChatFailure(Kind.UNKNOWN_OUTCOME, Recovery.Reconcile(turnText), error.requestId)
                    }
                    429 -> ChatFailure(Kind.RATE_LIMITED, retry, error.requestId)
                    // A server error, or a proxy that answers for one or gave up waiting (408), can
                    // arrive after the Gateway already accepted the turn, so a turn is read back
                    // rather than sent again.
                    408, in 500..599 -> if (turnText == null) {
                        ChatFailure(Kind.REPLY_FAILED, Recovery.None, error.requestId)
                    } else {
                        ChatFailure(Kind.UNKNOWN_OUTCOME, Recovery.Reconcile(turnText), error.requestId)
                    }
                    401, 403, 404 -> ChatFailure(Kind.ACCESS_ENDED, Recovery.None, error.requestId)
                    else -> ChatFailure(Kind.REPLY_FAILED, retry, error.requestId)
                }
                is RelayError.Malformed ->
                    ChatFailure(if (mayHaveLanded) Kind.UNKNOWN_OUTCOME else Kind.REPLY_FAILED, retry, error.requestId)
                else -> ChatFailure(Kind.REPLY_FAILED, retry, null)
            }
        }

        /** A `chat.error` frame. The run started, so an accepted turn is reconciled, never resent. */
        fun from(frame: ChatStreamEvent.Failed, turnText: String, requestId: String?): ChatFailure {
            val retry: Recovery = if (frame.turnAccepted) Recovery.Reconcile(turnText) else Recovery.Resend(turnText)
            return when (frame.recoveryAction) {
                RecoveryAction.RETRY ->
                    ChatFailure(if (frame.turnAccepted) Kind.UNKNOWN_OUTCOME else Kind.REPLY_FAILED, retry, requestId)
                RecoveryAction.WAIT_AND_RETRY -> ChatFailure(Kind.RATE_LIMITED, retry, requestId)
                RecoveryAction.START_NEW_CHAT -> ChatFailure(Kind.START_NEW_CHAT, Recovery.None, requestId)
                RecoveryAction.REVIEW_PROVIDER_SETTINGS, RecoveryAction.CONTACT_WORKSPACE_ADMIN ->
                    ChatFailure(Kind.PROVIDER_SETTINGS, Recovery.None, requestId)
                // Nothing is acted on, but an accepted turn may still be read back from history.
                RecoveryAction.CONTINUE_IN_CHAT, RecoveryAction.UNKNOWN -> ChatFailure(
                    Kind.REPLY_FAILED,
                    if (frame.turnAccepted) Recovery.Reconcile(turnText) else Recovery.None,
                    requestId,
                )
            }
        }
    }
}
