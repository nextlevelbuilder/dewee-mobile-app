package com.nextlevelbuilder.dewee.core

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

/** `GET /me`: who is signed in and what this sign-in may ask for. */
@Serializable
data class Me(
    val user: AccountUser,
    val auth: SignInGrant,
)

@Serializable
data class AccountUser(
    val id: String,
    val email: String,
    @SerialName("display_name") val displayName: String?,
) {
    init {
        require(id.isNotEmpty()) { "id is empty" }
    }

    /** Never print a person's address, even in a debugger or a crash log. */
    override fun toString(): String = "AccountUser(id=$id)"
}

@Serializable
data class SignInGrant(
    val mode: String,
    @SerialName("client_id") val clientId: String,
    val scopes: List<String>,
    @SerialName("expires_at") val expiresAt: String,
)

/** `GET /account/deletion`: what deleting the account would do now, and a request already waiting. */
@Serializable
data class AccountDeletionOverview(
    @SerialName("grace_days") val graceDays: WireCount,
    val pending: AccountDeletionRequest?,
    val blocked: Boolean,
    /** Workspaces that close with the account; the person confirms each one by id. */
    @SerialName("confirm_workspace_ids") val confirmWorkspaceIds: List<String>,
    @SerialName("step_up_methods") val stepUpMethods: List<@Serializable(with = StepUpMethodSerializer::class) StepUpMethod>,
    val workspaces: List<AccountDeletionWorkspace>,
) {
    /** A workspace whose outcome this build cannot explain also stops the request. */
    val canSubmit: Boolean
        get() = !blocked && pending == null && workspaces.none { it.outcome.stopsDeletion } &&
            stepUpMethods.any { it != StepUpMethod.UNKNOWN }
}

enum class StepUpMethod(override val wire: String) : WireValue {
    EMAIL_CODE("email_code"),
    PASSWORD("password"),
    UNKNOWN("unknown"),
}

object StepUpMethodSerializer :
    OpenEnumSerializer<StepUpMethod>("StepUpMethod", StepUpMethod.entries, StepUpMethod.UNKNOWN)

@Serializable
data class AccountDeletionWorkspace(
    val id: String,
    val name: String,
    val role: String,
    @Serializable(with = WorkspaceDeletionOutcomeSerializer::class) val outcome: WorkspaceDeletionOutcome,
    @SerialName("member_count") val memberCount: WireCount? = null,
    @SerialName("other_owner_count") val otherOwnerCount: WireCount? = null,
    @SerialName("subscription_status") val subscriptionStatus: String? = null,
)

/** What happens to one workspace when the account is deleted. */
enum class WorkspaceDeletionOutcome(override val wire: String) : WireValue {
    LEAVE("leave"),
    CLOSE("close"),
    BLOCKED_TRANSFER_OWNERSHIP("blocked_transfer_ownership"),
    BLOCKED_ACTIVE_SUBSCRIPTION("blocked_active_subscription"),
    UNKNOWN("unknown"),
    ;

    /** Only the two outcomes a person can be told about in advance let a deletion go ahead. */
    val stopsDeletion: Boolean
        get() = this != LEAVE && this != CLOSE
}

object WorkspaceDeletionOutcomeSerializer : OpenEnumSerializer<WorkspaceDeletionOutcome>(
    "WorkspaceDeletionOutcome",
    WorkspaceDeletionOutcome.entries,
    WorkspaceDeletionOutcome.UNKNOWN,
)

@Serializable
data class AccountDeletionRequest(
    val id: String,
    @Serializable(with = AccountDeletionStatusSerializer::class) val status: AccountDeletionStatus,
    @SerialName("scheduled_for") val scheduledFor: String,
    @SerialName("requested_at") val requestedAt: String? = null,
    @SerialName("cancelled_at") val cancelledAt: String? = null,
    val source: String? = null,
)

enum class AccountDeletionStatus(override val wire: String) : WireValue {
    PENDING("pending"),
    FINALIZING("finalizing"),
    COMPLETED("completed"),
    CANCELLED("cancelled"),
    UNKNOWN("unknown"),
}

object AccountDeletionStatusSerializer : OpenEnumSerializer<AccountDeletionStatus>(
    "AccountDeletionStatus",
    AccountDeletionStatus.entries,
    AccountDeletionStatus.UNKNOWN,
)

/** `POST /account/deletion/code`. */
@Serializable
data class AccountDeletionCodeSent(
    val sent: Boolean,
    @SerialName("expires_at") val expiresAt: String,
)

/** Body of `POST /account/deletion`: one step-up proof and the workspaces the person agreed to close. */
@Serializable
data class AccountDeletionSubmit(
    val code: String? = null,
    val password: String? = null,
    @SerialName("confirm_workspace_ids") val confirmWorkspaceIds: List<String>? = null,
) {
    init {
        require((code == null) != (password == null)) { "exactly one of code and password is needed" }
    }

    /** Never print a proof, even in a debugger or a crash log. */
    override fun toString(): String = "AccountDeletionSubmit(confirmWorkspaceIds=$confirmWorkspaceIds)"
}

@Serializable
data class AccountDeletionSubmitted(
    val request: AccountDeletionRequest,
    @SerialName("signed_out_everywhere") val signedOutEverywhere: Boolean,
)

/** `POST /account/deletion/cancel`. `request` is null when nothing was waiting. */
@Serializable
data class AccountDeletionCancelled(
    val request: AccountDeletionRequest?,
)
