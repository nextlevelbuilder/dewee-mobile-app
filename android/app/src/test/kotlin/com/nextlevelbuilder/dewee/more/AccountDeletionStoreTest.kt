package com.nextlevelbuilder.dewee.more

import com.nextlevelbuilder.dewee.core.AccountDeletionCancelled
import com.nextlevelbuilder.dewee.core.AccountDeletionCodeSent
import com.nextlevelbuilder.dewee.core.AccountDeletionOverview
import com.nextlevelbuilder.dewee.core.AccountDeletionSubmit
import com.nextlevelbuilder.dewee.core.AccountDeletionSubmitted
import com.nextlevelbuilder.dewee.network.AccountRelay
import com.nextlevelbuilder.dewee.network.RelayError
import com.nextlevelbuilder.dewee.workspace.LoadState
import com.nextlevelbuilder.dewee.workspace.fixture
import com.nextlevelbuilder.dewee.workspace.offline
import com.nextlevelbuilder.dewee.workspace.refused
import com.nextlevelbuilder.dewee.workspace.unexpected
import java.io.IOException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.withContext
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class AccountDeletionStoreTest {
    private class FakeAccount : AccountRelay by unexpected() {
        var overview = "account-deletion-ok.json"
        var reads = 0
        var readFailure: RelayError? = null
        val submits = mutableListOf<AccountDeletionSubmit>()
        var cancels = 0
        var code: () -> AccountDeletionCodeSent = { fixture("account-deletion-code-sent.json", AccountDeletionCodeSent.serializer()) }
        var submit: suspend () -> AccountDeletionSubmitted = { fixture("account-deletion-submitted.json", AccountDeletionSubmitted.serializer()) }
        var cancel: () -> AccountDeletionCancelled = { fixture("account-deletion-cancelled.json", AccountDeletionCancelled.serializer()) }

        override suspend fun accountDeletion(): AccountDeletionOverview {
            reads += 1
            readFailure?.let { throw it }
            return fixture(overview, AccountDeletionOverview.serializer())
        }

        override suspend fun sendAccountDeletionCode() = code()

        override suspend fun submitAccountDeletion(submit: AccountDeletionSubmit): AccountDeletionSubmitted {
            submits += submit
            return submit()
        }

        override suspend fun cancelAccountDeletion(): AccountDeletionCancelled {
            cancels += 1
            return cancel()
        }
    }

    private val relay = FakeAccount()
    private var signedOut = 0
    private val closing = setOf("wsp_synthetic_0001")
    private val code = DeletionProof.EmailedCode(" 123456 ")
    private val lost = RelayError.Network("req-lost", IOException("synthetic"), mayHaveReachedServer = true)

    private fun TestScope.opened(): AccountDeletionStore {
        val scope = CoroutineScope(SupervisorJob() + StandardTestDispatcher(testScheduler))
        val store = AccountDeletionStore(relay, scope) { signedOut += 1 }
        store.refresh()
        advanceUntilIdle()
        return store
    }

    @Test
    fun nothingIsSubmittedWithoutEveryAgreementAndAProof() = runTest {
        val store = opened()
        assertFalse(store.state.value.canSubmit(emptySet(), code))
        assertFalse(store.state.value.canSubmit(closing, DeletionProof.EmailedCode("  ")))
        assertFalse(store.state.value.canSubmit(closing, null))
        store.submit(emptySet(), code)
        advanceUntilIdle()
        assertTrue(relay.submits.isEmpty())
    }

    @Test
    fun aBlockedAccountCannotBeSubmitted() = runTest {
        relay.overview = "account-deletion-blocked.json"
        val store = opened()
        assertFalse(store.state.value.canSubmit(closing, code))
    }

    @Test
    fun aSubmitSendsWhatWasAgreedAndEndsTheSignInWithoutReadingUnderIt() = runTest {
        val store = opened()
        store.submit(closing + "not_shown", code)
        store.submit(closing, code)
        advanceUntilIdle()
        assertEquals(AccountDeletionSubmit(code = "123456", confirmWorkspaceIds = closing.toList()), relay.submits.single())
        assertEquals(1, signedOut)
        assertEquals(1, relay.reads)
        store.reset()
        assertEquals(AccountDeletionStore.State(), store.state.value)
    }

    @Test
    fun aPasswordIsSentAsTyped() = runTest {
        val store = opened()
        store.submit(closing, DeletionProof.Password(" pass word "))
        advanceUntilIdle()
        assertEquals(" pass word ", relay.submits.single().password)
        assertNull(relay.submits.single().code)
    }

    @Test
    fun anUnknownOutcomeReadsTheLiveStateAndIsNeverSentAgain() = runTest {
        val store = opened()
        relay.submit = { throw lost }
        relay.overview = "account-deletion-pending.json"
        store.submit(closing, code)
        advanceUntilIdle()
        assertEquals(DeletionNotice.Unconfirmed("req-lost"), store.state.value.notice)
        assertEquals(1, relay.submits.size)
        assertEquals(2, relay.reads)
        assertFalse(store.state.value.canSubmit(closing, code))
        assertTrue(store.state.value.canCancel)
        assertEquals(0, signedOut)
    }

    @Test
    fun nothingCanBeSubmittedWhileTheStateIsNotKnown() = runTest {
        val store = opened()
        relay.submit = { throw lost }
        relay.readFailure = offline
        store.submit(closing, code)
        advanceUntilIdle()
        assertTrue(store.state.value.overview is LoadState.Offline)
        assertFalse(store.state.value.canSubmit(closing, code))
        assertFalse(store.state.value.canCancel)
    }

    @Test
    fun eachRefusalSaysWhatHappenedAndKeepsItsRequestId() = runTest {
        val store = opened()
        val expected = listOf(
            refused(403, "forbidden") to DeletionNotice.ProofRefused("req-403"),
            refused(429, "rate_limited") to DeletionNotice.TooMany("req-429"),
            refused(409, "conflict") to DeletionNotice.Changed("req-409"),
            refused(500, "internal") to DeletionNotice.Unconfirmed("req-500"),
            offline to DeletionNotice.NotSent("req-offline"),
        )
        for ((error, notice) in expected) {
            relay.submit = { throw error }
            store.submit(closing, code)
            advanceUntilIdle()
            assertEquals(notice, store.state.value.notice)
            assertNull(store.state.value.working)
        }
        assertEquals(0, signedOut)
    }

    @Test
    fun aCodeIsReportedSentOnlyWhenTheServerSaysSo() = runTest {
        val store = opened()
        store.sendCode()
        assertFalse(store.state.value.canAct)
        advanceUntilIdle()
        assertEquals(DeletionNotice.CodeSent("2026-12-19T00:10:00Z"), store.state.value.notice)
        relay.code = { AccountDeletionCodeSent(sent = false, expiresAt = "") }
        store.sendCode()
        advanceUntilIdle()
        assertEquals(DeletionNotice.CodeNotSent(null), store.state.value.notice)
        relay.code = { throw refused(429, "rate_limited") }
        store.sendCode()
        advanceUntilIdle()
        assertEquals(DeletionNotice.TooMany("req-429"), store.state.value.notice)
    }

    @Test
    fun aPendingDeletionIsCancelledOnceAndReadAgain() = runTest {
        relay.overview = "account-deletion-pending.json"
        val store = opened()
        relay.overview = "account-deletion-ok.json"
        store.cancelDeletion()
        store.cancelDeletion()
        advanceUntilIdle()
        assertEquals(1, relay.cancels)
        assertEquals(DeletionNotice.Cancelled, store.state.value.notice)
        assertFalse(store.state.value.canCancel)
        assertTrue(store.state.value.canSubmit(closing, code))
    }

    @Test
    fun anAnswerAfterTheSignOutChangesNothing() = runTest {
        val store = opened()
        val gate = CompletableDeferred<Unit>()
        relay.submit = {
            withContext(NonCancellable) { gate.await() }
            throw refused(403, "forbidden")
        }
        store.submit(closing, code)
        testScheduler.runCurrent()
        store.reset()
        gate.complete(Unit)
        advanceUntilIdle()
        assertEquals(AccountDeletionStore.State(), store.state.value)
        assertEquals(1, relay.reads)
    }

    @Test
    fun aProofIsNeverPrinted() {
        assertFalse(DeletionProof.Password("synthetic-word").toString().contains("synthetic-word"))
    }
}
