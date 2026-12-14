package com.nextlevelbuilder.dewee.core

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException

/**
 * One frame of `POST /workspaces/{id}/chat/stream`. A stream always ends with [Completed],
 * [Failed] or [Stopped]; event types this build does not know are surfaced as [Ignored] so the
 * caller can skip them without breaking the stream.
 */
sealed interface ChatStreamEvent {
    val isTerminal: Boolean get() = false

    data class Started(val runId: String?, val sessionKey: String?) : ChatStreamEvent

    data class Delta(val text: String) : ChatStreamEvent

    data class Completed(val sessionKey: String?) : ChatStreamEvent {
        override val isTerminal: Boolean get() = true
    }

    data class Failed(
        val code: String,
        val message: String,
        val recoveryAction: String?,
        /** The runtime took the turn before failing: do not post it again without checking. */
        val turnAccepted: Boolean,
    ) : ChatStreamEvent {
        override val isTerminal: Boolean get() = true
    }

    data object Stopped : ChatStreamEvent {
        override val isTerminal: Boolean get() = true
    }

    data class Ignored(val type: String) : ChatStreamEvent

    companion object {
        /** Synthesised when the stream closes without a terminal frame. */
        fun closedWithoutEnd(): Failed = Failed(
            code = "stream_closed",
            message = "The stream ended before the answer finished.",
            recoveryAction = "retry",
            turnAccepted = true,
        )

        /** Decodes one SSE frame. A malformed payload of a known type is an error, not a skip. */
        fun decode(type: String?, data: String): ChatStreamEvent {
            val payload = if (data.isBlank()) {
                FramePayload()
            } else {
                try {
                    RelayJson.json.decodeFromString(FramePayload.serializer(), data)
                } catch (e: SerializationException) {
                    return malformed(type)
                } catch (e: IllegalArgumentException) {
                    return malformed(type)
                }
            }
            return when (type ?: payload.type) {
                "chat.started" -> Started(payload.runId, payload.sessionKey)
                "message.delta" -> Delta(payload.delta.orEmpty())
                "message.completed" -> Completed(payload.sessionKey)
                "chat.error" -> Failed(
                    code = payload.code ?: "unknown_error",
                    message = payload.message.orEmpty(),
                    recoveryAction = payload.recoveryAction,
                    turnAccepted = payload.turnAccepted ?: false,
                )
                "chat.stopped" -> Stopped
                else -> Ignored(type ?: payload.type ?: "")
            }
        }

        private fun malformed(type: String?): Failed = Failed(
            code = "malformed_frame",
            message = "The server sent a frame this app cannot read (${type ?: "untyped"}).",
            recoveryAction = "retry",
            turnAccepted = true,
        )
    }
}

@Serializable
private data class FramePayload(
    val type: String? = null,
    @SerialName("run_id") val runId: String? = null,
    @SerialName("session_key") val sessionKey: String? = null,
    val delta: String? = null,
    val message: String? = null,
    val code: String? = null,
    @SerialName("recovery_action") val recoveryAction: String? = null,
    @SerialName("turn_accepted") val turnAccepted: Boolean? = null,
)
