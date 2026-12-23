package com.nextlevelbuilder.dewee.core

import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.JsonElement

/**
 * One frame of `POST /workspaces/{id}/chat/stream`, decoded by the shared SSE frame rules:
 *
 * - Only a dotted event name this build knows is parsed; anything else (including the SSE default
 *   `message`) is [Skipped] without reading its data.
 * - A known event whose data is not JSON or breaks its shape ends the stream as a [Violation].
 * - A stream ends with [Completed], [Failed] or [Stopped]; one that closes without them is a
 *   [Violation] too.
 */
sealed interface ChatStreamEvent {
    val isTerminal: Boolean get() = false

    data class Started(val runId: String, val sessionKey: String, val agentKey: String) : ChatStreamEvent

    data class Delta(val text: String) : ChatStreamEvent

    /** Reasoning text; shown only where the UI chooses to. */
    data class Thinking(val text: String) : ChatStreamEvent

    /**
     * A tool call frame. [uiAction] is present only when the card passed every closed check;
     * otherwise it is dropped and [droppedUiAction] names the failing field.
     */
    data class ToolCall(
        val phase: String,
        val toolName: String?,
        val uiAction: UiAction?,
        val droppedUiAction: String?,
    ) : ChatStreamEvent

    /** [media] are the files the agent delivered with this turn. */
    data class Completed(val content: String, val media: List<ChatFileRef> = emptyList()) : ChatStreamEvent {
        override val isTerminal: Boolean get() = true
    }

    /** The server's `chat.error`. [code] is empty when the server named none. */
    data class Failed(
        val code: String,
        val recoveryAction: RecoveryAction,
        /** The runtime took the turn before failing: do not post it again without checking. */
        val turnAccepted: Boolean,
        val retryAfterSeconds: Long?,
    ) : ChatStreamEvent {
        override val isTerminal: Boolean get() = true
    }

    data object Stopped : ChatStreamEvent {
        override val isTerminal: Boolean get() = true
    }

    data class Skipped(val event: String) : ChatStreamEvent

    /** The stream broke the contract; [detail] names the frame or field. Treat the turn as unknown. */
    data class Violation(val detail: String) : ChatStreamEvent {
        override val isTerminal: Boolean get() = true
    }

    companion object {
        const val MISSING_TERMINAL = "stream does not end with message.completed, chat.error or chat.stopped"

        fun closedWithoutEnd(): Violation = Violation(MISSING_TERMINAL)

        /** [type] is the SSE `event:` name; okhttp-sse passes null when the frame has none. */
        fun decode(type: String?, data: String): ChatStreamEvent {
            val name = type ?: "message"
            if ('.' !in name || name !in KNOWN_EVENTS) return Skipped(name)
            val element = try {
                RelayJson.json.parseToJsonElement(data)
            } catch (e: SerializationException) {
                return Violation("$name: data is not JSON")
            }
            return try {
                decodeKnown(name, element)
            } catch (e: SerializationException) {
                Violation("$name: ${e.message.orEmpty()}")
            } catch (e: IllegalArgumentException) {
                Violation("$name: ${e.message.orEmpty()}")
            }
        }

        private fun decodeKnown(name: String, data: JsonElement): ChatStreamEvent = when (name) {
            "chat.started" -> parse(StartedFrame.serializer(), data).let { Started(it.runId, it.sessionKey, it.agentKey) }
            "message.delta" -> Delta(parse(DeltaFrame.serializer(), data).delta)
            "thinking.delta" -> Thinking(parse(DeltaFrame.serializer(), data).delta)
            "tool.call.started", "tool.call.completed", "tool.call.error" -> toolCall(name, data)
            "message.completed" -> parse(CompletedFrame.serializer(), data).let {
                Completed(it.message.content, it.media.take(ChatFiles.MAX_FILES_PER_MESSAGE))
            }
            "chat.error" -> parse(ErrorFrame.serializer(), data).let {
                Failed(
                    code = it.code.orEmpty(),
                    recoveryAction = RecoveryAction.fromWire(it.recoveryAction),
                    turnAccepted = it.turnAccepted ?: false,
                    retryAfterSeconds = it.retryAfterSeconds,
                )
            }
            "chat.stopped" -> {
                parse(JsonObject.serializer(), data)
                Stopped
            }
            else -> Skipped(name)
        }

        private fun toolCall(name: String, data: JsonElement): ToolCall {
            val frame = data as? JsonObject ?: throw IllegalArgumentException("tool call data is not an object")
            val toolCall = frame["tool_call"] as? JsonObject ?: throw IllegalArgumentException("tool_call is missing")
            val toolName = (toolCall["name"] as? JsonPrimitive)?.takeIf { it.isString }?.content
            val card = frame["ui_action"]
            if (card == null || name == "tool.call.started") return ToolCall(name, toolName, null, null)
            return when (val result = UiAction.parse(card)) {
                is UiAction.Parsed.Valid -> ToolCall(name, toolName, result.action, null)
                is UiAction.Parsed.Dropped -> ToolCall(name, toolName, null, result.field)
            }
        }

        private fun <T> parse(serializer: KSerializer<T>, data: JsonElement): T = RelayJson.json.decodeFromJsonElement(serializer, data)

        private val KNOWN_EVENTS = setOf(
            "chat.started", "message.delta", "thinking.delta", "tool.call.started", "tool.call.completed",
            "tool.call.error", "message.completed", "chat.error", "chat.stopped",
        )
    }
}

/** What the server suggests after a failed turn. The frame ends the stream whatever this says. */
enum class RecoveryAction(val wire: String) {
    RETRY("retry"),
    WAIT_AND_RETRY("wait_and_retry"),
    START_NEW_CHAT("start_new_chat"),
    REVIEW_PROVIDER_SETTINGS("review_provider_settings"),
    CONTACT_WORKSPACE_ADMIN("contact_workspace_admin"),
    CONTINUE_IN_CHAT("continue_in_chat"),

    /** Missing, or a suggestion this build does not know: offer no special action. */
    UNKNOWN("unknown"),
    ;

    companion object {
        fun fromWire(value: String?): RecoveryAction = entries.firstOrNull { it.wire == value } ?: UNKNOWN
    }
}

private val ERROR_CODE = Regex("^[A-Za-z][A-Za-z0-9_]*$")

@Serializable
private data class StartedFrame(
    @SerialName("run_id") val runId: String,
    @SerialName("session_key") val sessionKey: String,
    @SerialName("agent_key") val agentKey: String,
) {
    init {
        require(runId.isNotEmpty()) { "run_id is empty" }
        require(sessionKey.isNotEmpty()) { "session_key is empty" }
        require(AgentKeys.isValid(agentKey)) { "agent_key is malformed" }
    }
}

@Serializable
private data class DeltaFrame(val delta: String = "")

@Serializable
private data class CompletedMessage(
    val role: String,
    val content: String,
    @SerialName("created_at") val createdAt: String,
) {
    init {
        require(role == "assistant") { "message.role is not assistant" }
        require(createdAt.isNotEmpty()) { "message.created_at is empty" }
    }
}

@Serializable
private data class CompletedFrame(
    val message: CompletedMessage,
    @Serializable(with = ChatFileRefsSerializer::class)
    val media: List<ChatFileRef> = emptyList(),
)

@Serializable
private data class ErrorFrame(
    val code: String? = null,
    @SerialName("recovery_action") val recoveryAction: String? = null,
    @SerialName("turn_accepted") val turnAccepted: Boolean? = null,
    @SerialName("retry_after_seconds") val retryAfterSeconds: Long? = null,
) {
    init {
        require(code == null || ERROR_CODE.matches(code)) { "code is malformed" }
        require(retryAfterSeconds == null || retryAfterSeconds in 1..900) { "retry_after_seconds is out of range" }
    }
}
