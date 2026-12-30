package com.nextlevelbuilder.dewee.core

import java.time.Instant
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.doubleOrNull

/**
 * Setup cards as the workspace lists them (`GET /actions`). `kind` and `status` are open strings:
 * a kind this build does not know is shown read-only and a status it does not know takes no answer.
 * A card of another schema version, or one that cannot be bound to its chat, is refused.
 *
 * A card is answered only from this list or from an answer's reply, never from a streamed card.
 */
@Serializable
data class SetupAction(
    val schema: String,
    val id: String,
    val kind: String,
    val status: String,
    val title: String,
    val body: String? = null,
    val payload: JsonObject,
    @SerialName("created_at") val createdAt: String,
    @SerialName("expires_at") val expiresAt: String,
    @SerialName("session_key") val sessionKey: String,
    @SerialName("attempt_count") val attemptCount: Int,
    val result: JsonObject? = null,
    /** The answer is stored and the agent has not had it yet. */
    @SerialName("continuation_owed") val continuationOwed: Boolean = false,
) {
    init {
        require(schema == UiAction.SCHEMA) { "schema is not supported" }
        require(id.isNotEmpty()) { "id is empty" }
        require(sessionKey.isNotEmpty()) { "session_key is empty" }
        require(attemptCount >= 0) { "attempt_count is negative" }
    }

    /** A card past its expiry stays `pending` for a while but takes no answer. */
    fun isOpen(now: Instant): Boolean = status == STATUS_PENDING && wireInstantOrNull(expiresAt)?.isAfter(now) == true

    /** What the card asks, or null when this build cannot read all of it; then it is read-only. */
    val ask: SetupAsk? get() = SetupAsk.of(kind, payload)

    companion object {
        const val STATUS_PENDING = "pending"
        const val STATUS_RESOLVED = "resolved"
    }
}

@Serializable
data class SetupActionList(
    val actions: List<SetupAction>,
    val truncated: Boolean = false,
)

/** What one answer holds. There is no field for a secret, and none may ever be added. */
@Serializable
data class SetupResponse(
    val selected: List<String>? = null,
    @SerialName("free_text") val freeText: String? = null,
    val decision: String? = null,
    val files: List<String>? = null,
)

@Serializable
data class SetupRespondRequest(val response: SetupResponse) {
    companion object {
        /** The relay's largest answer, in bytes of `response`. */
        const val MAX_BYTES = 8 * 1024
        const val MAX_FREE_TEXT = 2000
        const val MAX_FILES = 10
    }
}

/** The turn that hands an answered card to the agent; it carries no message. */
@Serializable
data class SetupContinuation(
    @SerialName("session_key") val sessionKey: String,
    @SerialName("agent_key") val agentKey: String,
    @SerialName("setup_action_id") val actionId: String,
) {
    init {
        require(sessionKey.isNotEmpty()) { "session_key is empty" }
        require(agentKey.isNotEmpty()) { "agent_key is empty" }
        require(actionId.isNotEmpty()) { "setup_action_id is empty" }
    }
}

@Serializable
data class SetupRespondResult(
    val action: SetupAction,
    val replayed: Boolean,
    val continuation: SetupContinuation? = null,
)

/** A 409 of an answer, with the card as it stands. */
@Serializable
data class SetupActionConflictBody(
    val error: ErrorBody,
    val action: SetupAction? = null,
)

data class SetupOption(val id: String, val label: String, val description: String)

/**
 * The cards a person can answer in the app. Every field of a payload must be known: a card with
 * anything else in it is finished in the Dewee console.
 */
sealed interface SetupAsk {
    data class Choice(
        val options: List<SetupOption>,
        val multi: Boolean,
        val freeText: Boolean,
        val suggested: List<String>,
    ) : SetupAsk

    /** [runnable] is false for a command shown only in part or one the workspace's policy blocks. */
    data class Command(val command: String, val description: String, val runnable: Boolean) : SetupAsk

    data class ConnectionTest(val target: String) : SetupAsk

    data class Upload(val accept: List<String>, val maxBytes: Long, val multiple: Boolean) : SetupAsk {
        /** By extension, type or type family, as the server checks it. */
        fun accepts(name: String, mimeType: String?): Boolean {
            if (accept.isEmpty()) return true
            val file = name.lowercase()
            val type = mimeType.orEmpty().lowercase()
            return accept.map { it.lowercase() }.any {
                when {
                    it.startsWith(".") -> file.endsWith(it)
                    it.endsWith("/*") -> type.startsWith(it.dropLast(1))
                    else -> type == it
                }
            }
        }
    }

    companion object {
        private const val MAX_OPTIONS = 12
        private const val TRUNCATED = "...[truncated]"
        private val OPTION_ID = Regex("^[a-z0-9][a-z0-9_.:-]{0,63}$")
        private val ACCEPT = Regex("^[\\w.+*/-]{1,100}$")
        private val SHELL_SAFE = Regex("^[A-Za-z0-9_@%+=:,./-]+$")

        fun of(kind: String, payload: JsonObject): SetupAsk? = when (kind) {
            "choice_request" -> choice(payload)
            "command_preview" -> command(payload)
            "connection_test" -> test(payload)
            "upload_request" -> upload(payload)
            else -> null
        }

        private fun choice(p: JsonObject): Choice? {
            if (!p.only("purpose", "options", "multi", "allow_free_text", "suggested")) return null
            val multi = p.flag("multi") ?: return null
            val freeText = p.flag("allow_free_text") ?: return null
            val rows = p["options"] as? JsonArray ?: return null
            if (rows.isEmpty() || rows.size > MAX_OPTIONS) return null
            val options = rows.map { row ->
                val option = row as? JsonObject ?: return null
                if (!option.only("id", "label", "description")) return null
                val id = option.string("id")?.takeIf(OPTION_ID::matches) ?: return null
                val label = SetupText.clean(option.string("label"), 80)?.takeIf { it.isNotEmpty() } ?: return null
                val description = option.optional("description", 200) ?: return null
                SetupOption(id, label, description)
            }
            if (options.distinctBy { it.id }.size != options.size) return null
            val wanted = (p["suggested"] as? JsonArray).orEmpty().mapNotNull { it.text() }
            val suggested = options.map { it.id }.filter { it in wanted }
            return Choice(options, multi, freeText, if (multi || suggested.size == 1) suggested else emptyList())
        }

        private fun command(p: JsonObject): Command? {
            if (!p.only("command", "description", "policy_class", "policy_outcome")) return null
            val description = p.optional("description", 300) ?: return null
            val argv = (p["command"] as? JsonArray)?.map { it.text() ?: return null } ?: return null
            val outcome = p["policy_outcome"]
            val whole = argv.isNotEmpty() && argv.none { it.endsWith(TRUNCATED) }
            val allowed = outcome == null || outcome.text().let { it != null && it != "blocked" }
            return Command(argv.joinToString(" ", transform = ::shellWord), description, whole && allowed)
        }

        private fun test(p: JsonObject): ConnectionTest? {
            if (!p.only("target", "step_id", "credential_ref")) return null
            val target = p["target"] as? JsonObject ?: return null
            val name = SetupText.clean(target.string("name"), 200).orEmpty()
                .ifEmpty { SetupText.clean(target.string("id"), 200).orEmpty() }
            return name.takeIf { it.isNotEmpty() }?.let(::ConnectionTest)
        }

        private fun upload(p: JsonObject): Upload? {
            if (!p.only("purpose", "accept", "max_bytes", "multiple")) return null
            val multiple = p.flag("multiple") ?: return null
            val accept = when (val list = p["accept"]) {
                null -> emptyList()
                is JsonArray -> list.map { it.text()?.takeIf(ACCEPT::matches) ?: return null }
                else -> return null
            }
            val max = (p["max_bytes"] as? JsonPrimitive)?.takeIf { !it.isString }?.doubleOrNull?.takeIf { it >= 1 } ?: return null
            return Upload(accept, max.toLong(), multiple)
        }

        /** One argument as a shell would take it, with every character a person could not see spelled out. */
        private fun shellWord(arg: String): String {
            if (SHELL_SAFE.matches(arg)) return arg
            if (arg.none(SetupText::isUnseen)) return "'" + arg.replace("'", "'\\''") + "'"
            val shown = buildString {
                arg.replace("\\", "\\\\").forEach { c ->
                    if (SetupText.isUnseen(c)) append("\\u%04x".format(c.code)) else append(c)
                }
            }
            return "$'" + shown.replace("'", "\\'") + "'"
        }

        private fun JsonObject.only(vararg fields: String) = keys.all { it in fields }

        private fun JsonElement.text(): String? = (this as? JsonPrimitive)?.takeIf { it.isString }?.content

        private fun JsonObject.string(key: String): String? = this[key]?.text()

        /** An absent flag is false; anything that is not a boolean is unreadable. */
        private fun JsonObject.flag(key: String): Boolean? = when (val value = this[key]) {
            null -> false
            is JsonPrimitive -> value.takeIf { !it.isString }?.booleanOrNull
            else -> null
        }

        /** Empty when absent; null when it is there but is not text of at most [max]. */
        private fun JsonObject.optional(key: String, max: Int): String? =
            if (key !in this) "" else SetupText.clean(string(key), max)
    }
}

/** Card words are untrusted: nothing invisible may reorder or hide them. */
object SetupText {
    fun isUnseen(c: Char): Boolean = TextRules.isControl(c) ||
        Character.getType(c).toByte() == Character.FORMAT ||
        c == '\u2028' || c == '\u2029' || c == '\u2800' || c == '\u3164' || c == '\u115F' || c == '\u1160' || c == '\uFFA0'

    /** Text of at most [max] code points with its line breaks kept; null for anything else. */
    fun clean(value: String?, max: Int): String? {
        if (value == null || TextRules.codePoints(value) > max) return null
        return ChatFiles.withoutFileTokens(value).replace("\r\n", "\n")
            .split('\n', '\r', '\u2028', '\u2029')
            .joinToString("\n") { line -> line.filterNot { isUnseen(it) && it != '\t' && it != '\u200D' } }
            .trim()
    }
}
