package com.nextlevelbuilder.dewee.core

import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

/**
 * A `dewee.ui-action.v1` card carried by a tool call. The envelope is closed: an unknown field,
 * kind, status or schema drops the card instead of rendering something this build cannot judge.
 * The payload is untrusted model output and stays opaque here.
 */
data class UiAction(
    val id: String,
    val kind: String,
    val status: String,
    val title: String,
    val body: String?,
    val payload: JsonObject,
    val createdAt: String,
    val expiresAt: String,
) {
    sealed interface Parsed {
        data class Valid(val action: UiAction) : Parsed

        /** [field] names the first check that failed. */
        data class Dropped(val field: String) : Parsed
    }

    companion object {
        const val SCHEMA = "dewee.ui-action.v1"

        private val FIELDS = setOf("schema", "id", "kind", "status", "title", "body", "payload", "created_at", "expires_at")
        private val KINDS = setOf(
            "choice_request", "secret_request", "oauth_request", "permission_request", "install_request", "upload_request",
            "plan_review", "connection_test", "command_preview", "setup_progress", "handoff", "support_ticket_review",
        )
        private val STATUSES = setOf("pending", "resolved", "cancelled", "expired", "failed")

        fun parse(element: JsonElement): Parsed {
            val card = element as? JsonObject ?: return Parsed.Dropped("ui_action")
            card.keys.firstOrNull { it !in FIELDS }?.let { return Parsed.Dropped(it) }
            if (card.string("schema") != SCHEMA) return Parsed.Dropped("schema")
            val id = card.string("id")?.takeIf { it.isNotEmpty() } ?: return Parsed.Dropped("id")
            val kind = card.string("kind")?.takeIf { it in KINDS } ?: return Parsed.Dropped("kind")
            val status = card.string("status")?.takeIf { it in STATUSES } ?: return Parsed.Dropped("status")
            val title = card.string("title") ?: return Parsed.Dropped("title")
            val body = if ("body" in card) card.string("body") ?: return Parsed.Dropped("body") else null
            val payload = card["payload"] as? JsonObject ?: return Parsed.Dropped("payload")
            val createdAt = card.string("created_at")?.takeIf { it.isNotEmpty() } ?: return Parsed.Dropped("created_at")
            val expiresAt = card.string("expires_at")?.takeIf { it.isNotEmpty() } ?: return Parsed.Dropped("expires_at")
            return Parsed.Valid(UiAction(id, kind, status, title, body, payload, createdAt, expiresAt))
        }

        private fun JsonObject.string(key: String): String? = (this[key] as? JsonPrimitive)?.takeIf { it.isString }?.content
    }
}
