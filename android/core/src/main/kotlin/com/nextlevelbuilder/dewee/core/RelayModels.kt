package com.nextlevelbuilder.dewee.core

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement

/**
 * Wire models of the Dewee client relay (`/api/client/v1`).
 *
 * Hand-written until the relay publishes its schema (dewee#4257); they are pinned by the shared
 * fixtures in `tests/conformance/` and are meant to be replaced by generated code, so keep them
 * plain data with no behaviour beyond reading the wire safely.
 */
object RelayJson {
    /** Unknown fields are presentation detail and must never break decoding. */
    val json: Json = Json {
        ignoreUnknownKeys = true
        explicitNulls = false
    }
}

/** `GET /meta`: the pre-sign-in server check. */
@Serializable
data class RelayMeta(
    @SerialName("contract_version") val contractVersion: String,
    @SerialName("sign_in") val signIn: SignInInfo? = null,
    val supports: RelaySupports = RelaySupports(),
    @SerialName("console_origin") val consoleOrigin: String? = null,
)

@Serializable
data class SignInInfo(
    @SerialName("authorize_path") val authorizePath: String,
)

/** A missing switch reads as unsupported, never as on. */
@Serializable
data class RelaySupports(
    @SerialName("session_run_status") val sessionRunStatus: Boolean = false,
    @SerialName("runs_continue_after_disconnect") val runsContinueAfterDisconnect: Boolean = false,
    @SerialName("chat_attachments") val chatAttachments: Boolean = false,
)

/** `GET /workspaces`. */
@Serializable
data class WorkspaceList(
    val workspaces: List<Workspace>,
)

@Serializable
data class Workspace(
    val id: String,
    val name: String,
    val role: String = "member",
    val status: String? = null,
)

/** Success body of `auth/exchange` and `auth/refresh`. */
@Serializable
data class TokenResponse(
    @SerialName("access_token") val accessToken: String,
    @SerialName("token_type") val tokenType: String,
    @SerialName("expires_in") val expiresInSeconds: Long,
    @SerialName("refresh_token") val refreshToken: String,
    @SerialName("refresh_expires_in") val refreshExpiresInSeconds: Long = 0,
    val scope: String = "",
) {
    /** A response the client can safely store: a bearer pair with a positive lifetime. */
    val isUsable: Boolean
        get() = tokenType.equals("Bearer", ignoreCase = true) &&
            accessToken.isNotBlank() &&
            refreshToken.isNotBlank() &&
            expiresInSeconds > 0

    /** Never print credentials, even in a debugger or a crash log. */
    override fun toString(): String = "TokenResponse(tokenType=$tokenType, expiresIn=$expiresInSeconds, scope=$scope)"
}

/** `{"error": {"code", "message", "retry_after_seconds"?, "details"?}}` on every relay error. */
@Serializable
data class ErrorEnvelope(
    val error: ErrorBody,
)

@Serializable
data class ErrorBody(
    val code: String,
    val message: String = "",
    @SerialName("retry_after_seconds") val retryAfterSeconds: Long? = null,
    val details: JsonElement? = null,
)
