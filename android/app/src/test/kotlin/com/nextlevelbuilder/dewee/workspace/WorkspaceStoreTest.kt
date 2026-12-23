package com.nextlevelbuilder.dewee.workspace

import com.nextlevelbuilder.dewee.core.CapabilityGroup
import com.nextlevelbuilder.dewee.core.Me
import com.nextlevelbuilder.dewee.core.RelayErrorKind
import com.nextlevelbuilder.dewee.core.RelayJson
import com.nextlevelbuilder.dewee.core.RelaySupports
import com.nextlevelbuilder.dewee.core.WorkspaceRole
import com.nextlevelbuilder.dewee.network.RelayError
import com.nextlevelbuilder.dewee.workspace.WorkspaceStore.Access
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.withContext
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class WorkspaceStoreTest {
    private class MemoryPreference(override var selectedWorkspaceId: String? = null) : WorkspacePreference

    private class Features(val session: WorkspaceSession, private val log: MutableList<String>) : WorkspaceScoped {
        override fun close() {
            log += "close ${session.workspaceId}"
        }
    }

    private val relay = FakeWorkspaceRelay(workspace("ws_a", "owner"), workspace("ws_b"))
    private val preference = MemoryPreference()
    private val log = mutableListOf<String>()
    private var readAccount: suspend () -> Me = { me("usr_1") }

    private fun me(id: String): Me = RelayJson.json.decodeFromString(
        Me.serializer(),
        """{"user":{"id":"$id","email":"$id@example.test","display_name":"$id"},"auth":{"mode":"oauth","client_id":"app","scopes":[],"expires_at":""}}""",
    )

    private fun TestScope.store() = WorkspaceStore(
        relay,
        { readAccount() },
        preference,
        CoroutineScope(SupervisorJob() + StandardTestDispatcher(testScheduler)),
    ) { session ->
        log += "open ${session.workspaceId}"
        Features(session, log)
    }

    private fun TestScope.loaded() = store().also {
        it.ensureLoaded()
        advanceUntilIdle()
    }

    private val WorkspaceStore<Features>.now get() = state.value
    private val WorkspaceStore<Features>.open get() = (now.access as Access.Ready).session

    @Test
    fun opensTheFirstUsableWorkspaceAndSharesWhatItAllows() = runTest {
        relay.workspaces = listOf(workspace("ws_setup", status = "not_ready")) + relay.workspaces
        relay.features["ws_a"] = mapOf("chat" to "on", "work" to "scope_required")
        relay.supports = RelaySupports(workspaceSearch = true)
        val store = loaded()
        val access = store.open.access.value
        assertEquals("ws_a", store.open.workspaceId)
        assertEquals("ws_a", preference.selectedWorkspaceId)
        assertEquals(WorkspaceRole.OWNER, access.role)
        assertTrue(access.isOn(CapabilityGroup.CHAT))
        assertFalse(access.isOn(CapabilityGroup.WORK))
        assertTrue(access.supports.workspaceSearch)
        assertEquals("usr_1", (store.now.account as LoadState.Content).value.user.id)

        store.ensureLoaded()
        advanceUntilIdle()
        assertEquals("read once", listOf("ws_a"), relay.capabilityReads)
    }

    @Test
    fun theLastUsedWorkspaceReopensAndAMissingOneFallsBack() = runTest {
        preference.selectedWorkspaceId = "ws_b"
        assertEquals("ws_b", loaded().open.workspaceId)
        preference.selectedWorkspaceId = "ws_gone"
        assertEquals("ws_a", loaded().open.workspaceId)
    }

    @Test
    fun unknownFeaturesOfTheRelayStayClosed() = runTest {
        relay.metaFailure = offline
        val store = loaded()
        assertEquals(RelaySupports(), store.open.access.value.supports)

        relay.metaFailure = null
        relay.supports = RelaySupports(workspaceSearch = true)
        store.onForeground()
        advanceUntilIdle()
        assertTrue("asked again on return", store.open.access.value.supports.workspaceSearch)
    }

    @Test
    fun aWorkspaceThatCannotOpenIsExplainedAndCheckedAgain() = runTest {
        relay.workspaces = listOf(workspace("ws_a", status = "not_ready"))
        val store = loaded()
        assertEquals(Access.NotReady(relay.workspaces.single()), store.now.access)
        assertTrue("nothing is read from it", relay.capabilityReads.isEmpty())

        relay.workspaces = listOf(workspace("ws_a", status = "a_state_from_the_future"))
        store.reload()
        advanceUntilIdle()
        assertTrue(store.now.access is Access.NotReady)

        relay.workspaces = listOf(workspace("ws_a"))
        store.onForeground()
        advanceUntilIdle()
        assertEquals("ws_a", store.open.workspaceId)
    }

    @Test
    fun noWorkspaceAndFailuresAreDistinct() = runTest {
        relay.workspaces = emptyList()
        val store = loaded()
        assertEquals(Access.NoWorkspace, store.now.access)

        relay.failure = offline
        store.reload()
        advanceUntilIdle()
        assertEquals(Access.Failed(LoadState.Offline("req-offline")), store.now.access)

        relay.failure = refused(503, "runtime_unavailable")
        store.reload()
        advanceUntilIdle()
        assertEquals(Access.Failed(LoadState.Failed(RelayErrorKind.UNAVAILABLE, "req-503")), store.now.access)
    }

    @Test
    fun switchingClosesTheOldWorkspaceBeforeTheNextIsRead() = runTest {
        val store = loaded()
        val old = store.open
        relay.gates["ws_b"] = CompletableDeferred()
        store.select("ws_b")
        assertEquals("gone at once", Access.Loading, store.now.access)
        assertFalse(old.isOpen)
        assertEquals(listOf("open ws_a", "close ws_a"), log)
        assertEquals("ws_b", store.now.selected?.id)

        relay.gates.getValue("ws_b").complete(Unit)
        advanceUntilIdle()
        assertEquals("ws_b", store.open.workspaceId)
        assertEquals("ws_b", preference.selectedWorkspaceId)
    }

    @Test
    fun aLateAnswerOfAnAbandonedSwitchIsDropped() = runTest {
        relay.workspaces += workspace("ws_c")
        val store = loaded()
        val slow = CompletableDeferred<Unit>()
        relay.gates["ws_b"] = slow
        store.select("ws_b")
        runCurrent()
        store.select("ws_c")
        advanceUntilIdle()
        slow.complete(Unit)
        advanceUntilIdle()
        assertEquals("ws_c", store.open.workspaceId)
        assertEquals("ws_c", preference.selectedWorkspaceId)
        assertEquals(listOf("open ws_a", "close ws_a", "open ws_c"), log)
    }

    @Test
    fun signOutDropsEverythingAtOnceAndEveryLateAnswer() = runTest {
        val slow = CompletableDeferred<Unit>()
        relay.gates["ws_a"] = slow
        readAccount = { withContext(NonCancellable) { slow.await() }; me("usr_old") }
        val store = store()
        store.ensureLoaded()
        runCurrent()
        store.reset()
        assertEquals(WorkspaceStore.State<Features>(), store.now)
        slow.complete(Unit)
        advanceUntilIdle()
        assertEquals(WorkspaceStore.State<Features>(), store.now)
        assertTrue(log.isEmpty())
    }

    @Test
    fun theNextAccountNeverShowsTheOldOne() = runTest {
        val store = loaded()
        val old = store.open
        store.reset()
        assertFalse(old.isOpen)

        relay.workspaces = listOf(workspace("ws_other"))
        readAccount = { me("usr_2") }
        store.ensureLoaded()
        assertEquals(LoadState.Loading, store.now.account)
        assertTrue(store.now.workspaces.isEmpty())
        advanceUntilIdle()
        assertEquals("ws_other", store.open.workspaceId)
        assertEquals("usr_2", (store.now.account as LoadState.Content).value.user.id)
    }

    @Test
    fun aRoleOrFeatureChangeReachesTheOpenWorkspaceWithoutClosingIt() = runTest {
        relay.features["ws_a"] = mapOf("work" to "on")
        val store = loaded()
        val session = store.open
        var refreshed = 0
        session.onRefresh { refreshed += 1 }
        runCurrent()

        relay.workspaces = listOf(workspace("ws_a", "member"), workspace("ws_b"))
        relay.features["ws_a"] = mapOf("work" to "forbidden")
        store.onForeground()
        advanceUntilIdle()
        assertSame(session, store.open)
        assertEquals(1, refreshed)
        assertEquals(WorkspaceRole.MEMBER, session.access.value.role)
        assertFalse(session.access.value.isOn(CapabilityGroup.WORK))
    }

    @Test
    fun aRefreshThatCannotReachTheServerKeepsWhatIsShown() = runTest {
        val store = loaded()
        val session = store.open
        relay.failure = offline
        store.onForeground()
        advanceUntilIdle()
        assertSame(session, store.open)
        assertTrue(session.isOpen)
    }

    @Test
    fun aLostMembershipClosesTheWorkspaceAndSaysSo() = runTest {
        val store = loaded()
        val old = store.open
        relay.workspaces = listOf(workspace("ws_b"))
        store.onForeground()
        advanceUntilIdle()
        assertFalse(old.isOpen)
        assertEquals("ws_b", store.open.workspaceId)
        assertEquals("Name of ws_a", store.now.lostWorkspace)
        store.dismissLostWorkspace()
        assertNull(store.now.lostWorkspace)
    }

    @Test
    fun anEndedAccessClosesTheWorkspace() = runTest {
        val store = loaded()
        val old = store.open
        relay.failure = refused(403, "forbidden")
        store.onForeground()
        advanceUntilIdle()
        assertFalse(old.isOpen)
        assertTrue(store.now.access is Access.Failed)
    }

    @Test
    fun aSuspendedWorkspaceClosesAndIsExplained() = runTest {
        val store = loaded()
        relay.workspaces = listOf(workspace("ws_a", status = "suspended"), workspace("ws_b"))
        store.onForeground()
        advanceUntilIdle()
        assertTrue(store.now.access is Access.NotReady)
        assertNull("the membership did not end", store.now.lostWorkspace)
    }

    @Test
    fun switchingBackOpensAFreshWorkspace() = runTest {
        val store = loaded()
        val first = store.open
        store.select("ws_b")
        advanceUntilIdle()
        store.select("ws_a")
        advanceUntilIdle()
        assertNotSame(first, store.open)
        store.select("ws_unknown")
        advanceUntilIdle()
        assertEquals("only a listed workspace opens", "ws_a", store.open.workspaceId)
    }

    @Test
    fun aFailedAccountReadDoesNotHoldBackTheWorkspace() = runTest {
        readAccount = { throw RelayError.Server(500, "internal", "", null, "req-500") }
        val store = loaded()
        assertEquals("ws_a", store.open.workspaceId)
        assertEquals("req-500", (store.now.account as Problem).requestId)
        readAccount = { me("usr_1") }
        store.refresh()
        advanceUntilIdle()
        assertTrue(store.now.account is LoadState.Content)
    }
}
