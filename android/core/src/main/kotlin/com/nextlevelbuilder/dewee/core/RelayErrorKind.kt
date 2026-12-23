package com.nextlevelbuilder.dewee.core

/** What a refused request means for the person, whatever route it came from. */
enum class RelayErrorKind {
    SIGNED_OUT,
    DENIED,
    NOT_A_MEMBER,
    NOT_FOUND,
    UNSUPPORTED,
    INVALID,

    /** The request met a state that changed since it was read; read it again. */
    CONFLICT,
    TOO_LARGE,
    MEDIA_REFUSED,
    RATE_LIMITED,
    UNAVAILABLE,

    /** The server cannot say whether a decision was applied. */
    OUTCOME_UNKNOWN,

    /** A code this build does not know, or an internal error: never read as success or as a refusal. */
    UNKNOWN,
    ;

    /** Whether reading again may work without the person changing anything. */
    val isTransientOnRead: Boolean
        get() = this == RATE_LIMITED || this == UNAVAILABLE

    companion object {
        /** The code decides; the HTTP status only decides for a code this build does not know. */
        fun of(status: Int, code: String): RelayErrorKind = when {
            code == "invalid_request" && status == 413 -> TOO_LARGE
            code == "invalid_request" && status == 415 -> MEDIA_REFUSED
            else -> BY_CODE[code] ?: byStatus(status)
        }

        private fun byStatus(status: Int): RelayErrorKind = when (status) {
            400, 422 -> INVALID
            401 -> SIGNED_OUT
            403 -> DENIED
            404 -> NOT_FOUND
            405, 501 -> UNSUPPORTED
            409 -> CONFLICT
            413 -> TOO_LARGE
            415 -> MEDIA_REFUSED
            429 -> RATE_LIMITED
            502, 503, 504 -> UNAVAILABLE
            else -> UNKNOWN
        }

        private val BY_CODE: Map<String, RelayErrorKind> = buildMap {
            fun put(kind: RelayErrorKind, vararg codes: String) = codes.forEach { put(it, kind) }
            put(
                SIGNED_OUT,
                "unauthenticated", "token_expired", "token_revoked", "invalid_grant",
                "UNAUTHENTICATED", "IDENTITY_REQUIRED", "IDENTITY_LINK_REQUIRED", "LINK_EXPIRED", "LINK_REVOKED", "NOT_PAIRED",
            )
            put(
                DENIED,
                "forbidden", "scope_required", "origin_not_allowed", "workspace_approvals_forbidden",
                "interaction_forbidden", "file_forbidden", "resource_grant_provider_not_granted",
                "UNAUTHORIZED", "PERMISSION_DENIED", "POLICY_DENIED", "IDENTITY_CONFLICT",
            )
            put(NOT_A_MEMBER, "membership_suspended", "workspace_inactive", "TENANT_ACCESS_REVOKED")
            put(NOT_FOUND, "not_found", "file_not_found", "NOT_FOUND", "TENANT_NOT_FOUND")
            put(
                UNSUPPORTED,
                "client_unavailable", "unsupported",
                "NOT_IMPLEMENTED", "INCOMPATIBLE_VERSION", "CLIENT_OUTDATED", "METHOD_NOT_FOUND",
            )
            put(
                INVALID,
                "invalid_request", "invalid_client", "invalid_scope", "unsupported_grant_type",
                "INVALID_REQUEST", "TENANT_SELECTION_REQUIRED", "IDEMPOTENCY_KEY_REUSED", "IDEMPOTENCY_KEY_INVALID",
            )
            put(
                CONFLICT,
                "conflict", "run_in_progress", "response_conflict", "approval_conflict", "approval_expired",
                "interaction_conflict", "action_closed",
            )
            put(TOO_LARGE, "file_too_large", "request_too_large", "REQUEST_TOO_LARGE")
            put(MEDIA_REFUSED, "media_type_refused")
            put(RATE_LIMITED, "rate_limited", "RATE_LIMITED", "RESOURCE_EXHAUSTED")
            put(
                UNAVAILABLE,
                "runtime_unavailable", "runtime_session_scope_unavailable", "app_db_unavailable",
                "UNAVAILABLE", "SOURCE_UNAVAILABLE", "AGENT_TIMEOUT", "WORKSPACE_UNCONFIRMED",
            )
            put(OUTCOME_UNKNOWN, "decision_outcome_unknown")
            put(UNKNOWN, "internal_error", "INTERNAL", "CANCELLED", "CHALLENGE_REQUIRED")
        }
    }
}
