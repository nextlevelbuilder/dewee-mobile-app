package com.nextlevelbuilder.dewee.network

import com.nextlevelbuilder.dewee.core.AccountDeletionCancelled
import com.nextlevelbuilder.dewee.core.AccountDeletionCodeSent
import com.nextlevelbuilder.dewee.core.AccountDeletionOverview
import com.nextlevelbuilder.dewee.core.AccountDeletionSubmit
import com.nextlevelbuilder.dewee.core.AccountDeletionSubmitted
import com.nextlevelbuilder.dewee.core.Me

/** The signed-in person and the deletion of their account. */
interface AccountRelay {
    suspend fun me(): Me

    suspend fun accountDeletion(): AccountDeletionOverview

    /** Emails the person a code. The server limits how often. */
    suspend fun sendAccountDeletionCode(): AccountDeletionCodeSent

    /**
     * Schedules the deletion. The contract takes no idempotency key here: after an unknown outcome
     * read [accountDeletion] again instead of sending this again.
     */
    suspend fun submitAccountDeletion(submit: AccountDeletionSubmit): AccountDeletionSubmitted

    suspend fun cancelAccountDeletion(): AccountDeletionCancelled
}

internal class AccountRoutes(private val calls: MemberCalls) : AccountRelay {
    override suspend fun me(): Me = calls.get(calls.url("me"), Me.serializer())

    override suspend fun accountDeletion(): AccountDeletionOverview =
        calls.get(calls.url("account", "deletion"), AccountDeletionOverview.serializer())

    override suspend fun sendAccountDeletionCode(): AccountDeletionCodeSent =
        calls.post(calls.url("account", "deletion", "code"), emptyJsonBody(), AccountDeletionCodeSent.serializer())

    override suspend fun submitAccountDeletion(submit: AccountDeletionSubmit): AccountDeletionSubmitted = calls.post(
        calls.url("account", "deletion"),
        jsonBody(AccountDeletionSubmit.serializer(), submit),
        AccountDeletionSubmitted.serializer(),
    )

    override suspend fun cancelAccountDeletion(): AccountDeletionCancelled =
        calls.post(calls.url("account", "deletion", "cancel"), emptyJsonBody(), AccountDeletionCancelled.serializer())
}
