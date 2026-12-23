package com.nextlevelbuilder.dewee.more

import com.nextlevelbuilder.dewee.core.DecisionOutcome
import com.nextlevelbuilder.dewee.core.FeatureFlagSource
import com.nextlevelbuilder.dewee.core.WorkspaceFeatureFlag
import com.nextlevelbuilder.dewee.core.WorkspaceFeatureFlags
import com.nextlevelbuilder.dewee.core.WorkspaceFeatureResult
import com.nextlevelbuilder.dewee.core.WorkspaceRole
import com.nextlevelbuilder.dewee.network.RelayError
import com.nextlevelbuilder.dewee.network.WorkspaceControlRelay
import com.nextlevelbuilder.dewee.workspace.LoadState
import com.nextlevelbuilder.dewee.workspace.fixture
import com.nextlevelbuilder.dewee.workspace.offline
import com.nextlevelbuilder.dewee.workspace.refused
import com.nextlevelbuilder.dewee.workspace.session
import com.nextlevelbuilder.dewee.workspace.unexpected
import java.io.IOException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class FeatureFlagsStoreTest {
    private val flag = fixture("feature-flags-ok.json", WorkspaceFeatureFlags.serializer()).flags.first().copy(id = "synthetic_feature")

    private inner class FakeControl : WorkspaceControlRelay by unexpected() {
        var current = flag
        val sent = mutableListOf<Boolean?>()
        var set: (Boolean?) -> WorkspaceFeatureFlag = { enabled -> flag.copy(override = enabled).also { current = it } }

        override suspend fun featureFlags(workspaceId: String) = WorkspaceFeatureFlags(listOf(current), ignoreOverrides = false)

        override suspend fun setFeatureFlag(workspaceId: String, flagId: String, enabled: Boolean?): WorkspaceFeatureResult {
            assertEquals(flag.id, flagId)
            sent += enabled
            return WorkspaceFeatureResult(set(enabled), ignoreOverrides = false)
        }
    }

    private val relay = FakeControl()

    private fun TestScope.opened(role: String = "admin"): FeatureFlagsStore {
        val store = FeatureFlagsStore(session(CoroutineScope(SupervisorJob() + StandardTestDispatcher(testScheduler)), role), relay)
        store.flags.ensureLoaded()
        advanceUntilIdle()
        return store
    }

    private fun shown(store: FeatureFlagsStore) = (store.flags.state.value as LoadState.Content).value.flags.single()

    @Test
    fun aConfirmedChangeShowsTheServersValue() = runTest {
        val store = opened()
        store.ask(flag, false, ignoreOverrides = false)
        advanceUntilIdle()
        assertTrue(relay.sent.isEmpty())
        store.confirm()
        store.confirm()
        assertNull(shown(store).override)
        advanceUntilIdle()
        assertEquals(listOf<Boolean?>(false), relay.sent)
        assertEquals(DecisionOutcome.Resolved, store.change.value?.outcome)
        assertEquals(false, shown(store).override)
    }

    @Test
    fun aMemberIsNeverAskedToChangeAnything() = runTest {
        for (role in listOf("member", "a_later_role")) {
            val store = opened(role)
            store.ask(flag, true, ignoreOverrides = false)
            assertNull(store.change.value)
        }
    }

    @Test
    fun anUnknownOutcomeIsNeverSentAgain() = runTest {
        val store = opened()
        relay.set = { throw RelayError.Network("req-lost", IOException("synthetic"), mayHaveReachedServer = true) }
        store.ask(flag, true, ignoreOverrides = false)
        store.confirm()
        advanceUntilIdle()
        assertEquals(DecisionOutcome.Unknown, store.change.value?.outcome)
        store.confirm()
        advanceUntilIdle()
        assertEquals(1, relay.sent.size)
    }

    @Test
    fun anAnswerWithAnotherValueIsNotASuccess() = runTest {
        val store = opened()
        relay.set = { flag }
        store.ask(flag, true, ignoreOverrides = false)
        store.confirm()
        advanceUntilIdle()
        assertEquals(DecisionOutcome.Unknown, store.change.value?.outcome)
    }

    @Test
    fun aRefusalIsFinalAndOnlyAnUnsentChangeIsSentAgain() = runTest {
        val store = opened()
        relay.set = { throw refused(403, "forbidden") }
        store.ask(flag, true, ignoreOverrides = false)
        store.confirm()
        advanceUntilIdle()
        assertEquals(WriteResult.DENIED, store.change.value?.outcome?.toWriteResult())
        assertEquals("req-403", store.change.value?.requestId)
        store.confirm()
        advanceUntilIdle()
        assertEquals(1, relay.sent.size)
        store.dismiss()
        relay.set = { throw offline }
        store.ask(flag, true, ignoreOverrides = false)
        store.confirm()
        advanceUntilIdle()
        assertEquals(WriteResult.NOT_SENT, store.change.value?.outcome?.toWriteResult())
        store.confirm()
        advanceUntilIdle()
        assertEquals(3, relay.sent.size)
    }

    @Test
    fun aChangeIsOfferedOnlyWhereTheWorkspaceDecides() {
        assertTrue(flag.isOfferedTo(WorkspaceRole.OWNER, ignoreOverrides = false))
        assertFalse(flag.isOfferedTo(WorkspaceRole.OWNER, ignoreOverrides = true))
        assertFalse(flag.isOfferedTo(WorkspaceRole.UNKNOWN, ignoreOverrides = false))
        assertFalse(flag.copy(scope = "system").isOfferedTo(WorkspaceRole.OWNER, ignoreOverrides = false))
        assertFalse(flag.copy(killed = true).isOfferedTo(WorkspaceRole.OWNER, ignoreOverrides = false))
        assertFalse(flag.copy(id = "../x").isOfferedTo(WorkspaceRole.OWNER, ignoreOverrides = false))
    }

    @Test
    fun theMostImportantReasonIsNamed() {
        assertNull(flag.limit(false))
        assertEquals(FeatureLimit.STOPPED, flag.copy(killed = true, cappedBySystem = true).limit(true))
        assertEquals(FeatureLimit.OVERRIDES_IGNORED, flag.limit(true))
        assertEquals(FeatureLimit.OFF_ON_SERVER, flag.copy(cappedBySystem = true).limit(false))
        assertEquals(FeatureLimit.NEEDS_ANOTHER, flag.copy(blockedBy = listOf("other")).limit(false))
        assertEquals(FeatureLimit.UNKNOWN_SOURCE, flag.copy(source = FeatureFlagSource.UNKNOWN).limit(false))
    }
}
