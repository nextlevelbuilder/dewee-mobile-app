package com.nextlevelbuilder.dewee.core

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject

/**
 * Wire models of the Dewee client relay (`/api/client/v1`).
 *
 * Hand-written from the relay's published OpenAPI document and checked against the shared golden
 * suite in `tests/conformance/`. Required fields are required and unknown fields are ignored. A
 * value outside a known set reads as an explicit unknown case that is never usable or actionable;
 * a value that would weaken sign-in (an origin, a token type) makes decoding fail with an
 * `IllegalArgumentException` naming the field.
 */
object RelayJson {
    val json: Json = Json {
        ignoreUnknownKeys = true
        explicitNulls = false
    }
}

private val CONTRACT_VERSION = Regex("^[0-9]{4}-[0-9]{2}-[0-9]{2}$")
// Relay codes are lower case; a code passed on from the runtime behind it is upper case.
private val ERROR_CODE = Regex("^[A-Za-z][A-Za-z0-9_]*$")
private val CONSOLE_ORIGIN = Regex("^https://[^/?#@\\s]+$")

/** `GET /meta`: the pre-sign-in server check. */
@Serializable
data class RelayMeta(
    @SerialName("contract_version") val contractVersion: String,
    @SerialName("sign_in") val signIn: SignInInfo,
    val supports: RelaySupports = RelaySupports(),
    /** https origin only; null disables console handoff links. */
    @SerialName("console_origin") val consoleOrigin: String?,
) {
    init {
        require(CONTRACT_VERSION.matches(contractVersion)) { "contract_version is not a date" }
        require(consoleOrigin == null || CONSOLE_ORIGIN.matches(consoleOrigin)) { "console_origin is not a bare https origin" }
    }
}

@Serializable
data class SignInInfo(
    @SerialName("authorize_path") val authorizePath: String,
) {
    init {
        // A path on the same server; `//host` would leave it.
        require(authorizePath.length > 1 && authorizePath[0] == '/' && authorizePath[1] != '/') { "authorize_path is not a local path" }
    }
}

/** A missing switch reads as unsupported, never as on. */
@Serializable
data class RelaySupports(
    @SerialName("session_run_status") val sessionRunStatus: Boolean = false,
    @SerialName("runs_continue_after_disconnect") val runsContinueAfterDisconnect: Boolean = false,
    @SerialName("chat_attachments") val chatAttachments: Boolean = false,
    @SerialName("chat_files") val chatFiles: Boolean = false,
    @SerialName("workspace_search") val workspaceSearch: Boolean = false,
    @SerialName("session_last_run") val sessionLastRun: Boolean = false,
    @SerialName("setup_actions") val setupActions: Boolean = false,
    val devbox: Boolean = false,
    @SerialName("devbox_control") val devboxControl: Boolean = false,
    /** Rooms for Dewee Desktop and web chat. It says nothing about the mobile apps. */
    val collab: Boolean = false,
    /** Rooms for the iOS and Android apps. */
    @SerialName("collab_mobile") val collabMobile: Boolean = false,
    /** Pause all and Resume. */
    @SerialName("automation_controls") val automationControls: Boolean = false,
    /** Spend caps can be changed, and a sign-in may ask for `usage_write`. */
    @SerialName("usage_write") val usageWrite: Boolean = false,
    /** A text document can be added, and a sign-in may ask for `knowledge_write`. */
    @SerialName("knowledge_write") val knowledgeWrite: Boolean = false,
)

/** `GET /workspaces`. Role and status are display hints; the server enforces access. */
@Serializable
data class WorkspaceList(
    val workspaces: List<Workspace>,
)

@Serializable
data class Workspace(
    val id: String,
    val name: String,
    val role: String,
    val status: String,
) {
    init {
        require(id.isNotEmpty()) { "id is empty" }
    }

    val memberRole: WorkspaceRole
        get() = WorkspaceRole.fromWire(role)

    val lifecycle: WorkspaceStatus
        get() = WorkspaceStatusSerializer.fromWire(status)

    /** Whether the app may open this workspace. An unknown status is not open. */
    val isOpen: Boolean
        get() = lifecycle == WorkspaceStatus.ACTIVE
}

/** Success body of `auth/exchange` and `auth/refresh`. Tokens are opaque and never parsed. */
@Serializable
data class TokenResponse(
    @SerialName("access_token") val accessToken: String,
    @SerialName("token_type") val tokenType: String,
    @SerialName("expires_in") val expiresInSeconds: Long,
    @SerialName("refresh_token") val refreshToken: String,
    @SerialName("refresh_expires_in") val refreshExpiresInSeconds: Long,
    val scope: String,
) {
    init {
        require(tokenType == "Bearer") { "token_type is not Bearer" }
        require(accessToken.isNotEmpty()) { "access_token is empty" }
        require(refreshToken.isNotEmpty()) { "refresh_token is empty" }
        require(expiresInSeconds >= 1) { "expires_in is not positive" }
        require(refreshExpiresInSeconds >= 0) { "refresh_expires_in is negative" }
    }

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
    val message: String,
    @SerialName("retry_after_seconds") val retryAfterSeconds: Long? = null,
    val details: JsonObject? = null,
) {
    init {
        require(ERROR_CODE.matches(code)) { "code is malformed" }
    }
}
