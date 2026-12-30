package com.nextlevelbuilder.dewee.automation

import com.nextlevelbuilder.dewee.core.AutomationState
import com.nextlevelbuilder.dewee.core.AutomationTotals
import com.nextlevelbuilder.dewee.core.IdempotencyKey
import com.nextlevelbuilder.dewee.network.AutomationRelay
import com.nextlevelbuilder.dewee.network.RelayError
import com.nextlevelbuilder.dewee.workspace.LoadState
import com.nextlevelbuilder.dewee.workspace.offline
import com.nextlevelbuilder.dewee.workspace.refused
import com.nextlevelbuilder.dewee.workspace.session
import java.io.IOException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class AutomationStoreTest {
    private inner class FakeAutomations : AutomationRelay {
        var active = false
        var reads = 0
        var failure: RelayError? = null
        var readFailure: RelayError? = null
        val keys = mutableListOf<IdempotencyKey>()

        private fun state() = AutomationState(
            active = active,
            partialFailure = false,
            canManage = true,
            coverage = listOf("cron"),
            totals = AutomationTotals(0, 0, 0, 0, 0),
            categories = emptyMap(),
        )

        override suspend fun automationStatus(workspaceId: String): AutomationState {
            reads++
            readFailure?.let { throw it }
            return state()
        }

        override suspend fun pauseAllAutomations(workspaceId: String, key: IdempotencyKey, reason: String?) = write(key, true)

        override suspend fun resumeAutomations(workspaceId: String, key: IdempotencyKey) = write(key, false)

        private fun write(key: IdempotencyKey, pause: Boolean): AutomationState {
            keys += key
            failure?.let { throw it }
            active = pause
            return state()
        }
    }

    private val relay = FakeAutomations()

    private fun TestScope.opened(): AutomationStore {
        val store = AutomationStore(session(CoroutineScope(SupervisorJob() + StandardTestDispatcher(testScheduler)), "owner"), relay)
        store.status.ensureLoaded()
        advanceUntilIdle()
        return store
    }

    private fun TestScope.act(store: AutomationStore, action: AutomationAction) {
        store.ask(action)
        store.confirm()
        advanceUntilIdle()
    }

    @Test
    fun nothingIsSentBeforeTheConfirmationAndTheStatusIsReadAgainAfterIt() = runTest {
        val store = opened()
        store.ask(AutomationAction.PAUSE)
        advanceUntilIdle()
        assertEquals(emptyList<IdempotencyKey>(), relay.keys)
        store.confirm()
        store.confirm()
        advanceUntilIdle()
        assertEquals(1, relay.keys.size)
        assertNotNull(store.change.value?.done)
        assertEquals(2, relay.reads)
    }

    @Test
    fun aRetryKeepsItsKeyAndANewActionMakesANewOne() = runTest {
        val store = opened()
        relay.failure = RelayError.Network("req", IOException("synthetic"), mayHaveReachedServer = true)
        act(store, AutomationAction.PAUSE)
        assertEquals(AutomationProblem.UNCONFIRMED, store.change.value?.problem)
        relay.failure = null
        store.retry()
        advanceUntilIdle()
        assertEquals(relay.keys[0], relay.keys[1])
        act(store, AutomationAction.RESUME)
        act(store, AutomationAction.PAUSE)
        assertEquals(3, relay.keys.drop(1).toSet().size)
        assertNotEquals(relay.keys[1], relay.keys[3])
    }

    @Test
    fun refusalsAreToldApartAndOnlyUncertainOnesAreSentAgain() = runTest {
        val store = opened()
        val cases = listOf(
            refused(409, "workspace_spend_exhausted") to AutomationProblem.SPEND_LIMIT,
            refused(409, "conflict") to AutomationProblem.BUSY,
            refused(403, "forbidden") to AutomationProblem.DENIED,
            refused(403, "scope_required") to AutomationProblem.NEEDS_SIGN_IN,
            refused(404, "client_unavailable") to AutomationProblem.UNAVAILABLE,
            refused(400, "invalid_request") to AutomationProblem.REFUSED,
            refused(429, "rate_limited") to AutomationProblem.RATE_LIMITED,
            refused(503, "runtime_unavailable") to AutomationProblem.UNCONFIRMED,
            offline to AutomationProblem.NOT_SENT,
        )
        for ((error, problem) in cases) {
            relay.failure = error
            act(store, AutomationAction.RESUME)
            assertEquals(problem, store.change.value?.problem)
            val sent = relay.keys.size
            store.retry()
            advanceUntilIdle()
            assertEquals(problem.name, sent + if (problem.canRetry) 1 else 0, relay.keys.size)
            store.dismiss()
        }
    }

    @Test
    fun aMissingScopeAndASwitchedOffControlAreStatesOfTheirOwn() = runTest {
        relay.readFailure = refused(403, "scope_required")
        val store = opened()
        assertEquals(AutomationView.NeedsSignIn, (store.status.state.value as LoadState.Content).value)
        relay.readFailure = refused(404, "client_unavailable")
        store.status.refresh()
        advanceUntilIdle()
        assertEquals(AutomationView.Off, (store.status.state.value as LoadState.Content).value)
    }
}
