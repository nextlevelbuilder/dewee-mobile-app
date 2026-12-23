package com.nextlevelbuilder.dewee.work

import com.nextlevelbuilder.dewee.core.ApprovalList
import com.nextlevelbuilder.dewee.core.ApprovalScope
import com.nextlevelbuilder.dewee.core.ApprovalStatus
import com.nextlevelbuilder.dewee.core.InteractionKind
import com.nextlevelbuilder.dewee.core.InteractionList
import com.nextlevelbuilder.dewee.core.InteractionState
import com.nextlevelbuilder.dewee.core.NativeTaskFilter
import com.nextlevelbuilder.dewee.core.NativeTaskList
import com.nextlevelbuilder.dewee.core.NativeTaskState
import com.nextlevelbuilder.dewee.core.RelayErrorKind
import com.nextlevelbuilder.dewee.navigation.AppRoute
import com.nextlevelbuilder.dewee.network.InboxRelay
import com.nextlevelbuilder.dewee.network.RelayError
import com.nextlevelbuilder.dewee.network.WorkRelay
import com.nextlevelbuilder.dewee.workspace.LoadState
import com.nextlevelbuilder.dewee.workspace.fixture
import com.nextlevelbuilder.dewee.workspace.offline
import com.nextlevelbuilder.dewee.workspace.refused
import com.nextlevelbuilder.dewee.workspace.session
import com.nextlevelbuilder.dewee.workspace.unexpected
import java.time.Instant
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
class WorkStoresTest {
    private class FakeInbox : InboxRelay by unexpected() {
        val scopes = mutableListOf<ApprovalScope>()
        val statuses = mutableListOf<ApprovalStatus?>()
        var approvals: (ApprovalScope) -> ApprovalList = { fixture("approvals-ok.json", ApprovalList.serializer()) }
        var cases: () -> InteractionList = { fixture("interactions-ok.json", InteractionList.serializer()) }

        override suspend fun approvals(workspaceId: String, scope: ApprovalScope, status: ApprovalStatus?, limit: Int, offset: Int): ApprovalList {
            assertEquals("ws_a", workspaceId)
            scopes += scope
            statuses += status
            return approvals(scope)
        }

        override suspend fun interactions(workspaceId: String, state: InteractionState?, kind: InteractionKind?, limit: Int, cursor: String?): InteractionList {
            assertEquals(InteractionState.PENDING, state)
            return cases()
        }
    }

    private val relay = FakeInbox()

    /** Inside the approval's and the cases' time, one second before the first deadline of the fixtures. */
    private val now: Instant = Instant.ofEpochSecond(1797638401)

    private fun TestScope.scope() = CoroutineScope(SupervisorJob() + StandardTestDispatcher(testScheduler))

    private fun TestScope.read(role: String): LoadState<InboxItems> {
        val store = InboxStore(session(scope(), role), relay)
        store.items.ensureLoaded()
        advanceUntilIdle()
        return store.items.state.value
    }

    private fun content(state: LoadState<InboxItems>) = (state as LoadState.Content).value

    @Test
    fun anAdminReadsTheWorkspacesApprovalsAndCountsWhatWaitsForThem() = runTest {
        val items = content(read("admin"))
        assertEquals(listOf(ApprovalScope.WORKSPACE), relay.scopes)
        assertEquals(listOf<ApprovalStatus?>(ApprovalStatus.PENDING), relay.statuses)
        assertTrue(items.canDecideApprovals)
        assertTrue(items.openApprovals(now).any { it.id == "apr_synthetic_0001" })
        assertEquals(
            "decidable approvals and the one question this person may answer",
            items.copy(cases = emptyList()).waitingForMe(now) + 1,
            items.waitingForMe(now),
        )
        assertTrue(items.copy(cases = emptyList()).waitingForMe(now) >= 1)
    }

    @Test
    fun aMemberReadsTheirOwnRequestsWhichSomeoneElseDecides() = runTest {
        for (role in listOf("member", "a_role_from_the_future")) {
            relay.scopes.clear()
            val items = content(read(role))
            assertEquals(listOf(ApprovalScope.MINE), relay.scopes)
            assertFalse(items.canDecideApprovals)
            assertTrue("shown, so the person sees it waits", items.openApprovals(now).isNotEmpty())
            assertEquals("but not counted as theirs", 0, items.copy(cases = emptyList()).waitingForMe(now))
        }
    }

    @Test
    fun anAdminTheServerRefusesFallsBackToTheirOwnRequests() = runTest {
        relay.approvals = { scope ->
            if (scope == ApprovalScope.WORKSPACE) throw refused(403, "forbidden")
            fixture("approvals-ok.json", ApprovalList.serializer())
        }
        val items = content(read("owner"))
        assertEquals(listOf(ApprovalScope.WORKSPACE, ApprovalScope.MINE), relay.scopes)
        assertFalse(items.canDecideApprovals)
        assertNull(items.approvalsProblem)
    }

    @Test
    fun anItemLeavesTheListAndTheCountWhenItsDeadlinePasses() = runTest {
        val items = content(read("owner"))
        val later = Instant.ofEpochSecond(1797642000)
        assertFalse(items.openApprovals(later).any { it.id == "apr_synthetic_0001" })
        assertTrue(items.openCases(Instant.parse("2027-01-01T00:00:00Z")).isEmpty())
        assertEquals(0, items.waitingForMe(Instant.parse("2027-01-01T00:00:00Z")))
    }

    @Test
    fun oneMissingHalfIsSaidAndNeverReadsAsNothingToDo() = runTest {
        relay.approvals = { fixture("approvals-empty.json", ApprovalList.serializer()) }
        relay.cases = { throw refused(503, "runtime_unavailable") }
        val items = content(read("owner"))
        assertEquals(LoadState.Failed(RelayErrorKind.UNAVAILABLE, "req-503"), items.casesProblem)

        relay.approvals = { throw offline }
        relay.cases = { throw offline }
        assertEquals(LoadState.Offline("req-offline"), read("owner"))

        relay.approvals = { fixture("approvals-empty.json", ApprovalList.serializer()) }
        relay.cases = { InteractionList(emptyList()) }
        assertEquals(LoadState.Empty, read("owner"))
    }

    @Test
    fun theQueueIsOneListWithWhatWaitsForThePersonFirst() {
        val (mine, foreign) = fixture("approvals-ok.json", ApprovalList.serializer()).approvals
        val blocked = foreign.copy(commandHash = "", expiresAtSeconds = now.epochSecond + 10.0)
        val late = case().copy(id = "case-late", deadline = "")
        val soon = case().copy(id = "case-soon", deadline = "2026-12-19T00:30:00Z")
        val items = InboxItems(listOf(blocked, mine), listOf(late, soon), canDecideApprovals = true, hasMore = false)
        val queue = items.queue(now)
        assertEquals(listOf("case:case-soon", "approval:${mine.id}", "case:case-late", "approval:${blocked.id}"), queue.map { it.key })
        assertEquals(3, items.waitingForMe(now))

        assertEquals(AppRoute.Case("case-soon"), items.nextAfter(AppRoute.Approval(mine.id), now))
        assertEquals("never the one just dealt with", AppRoute.Approval(mine.id), items.nextAfter(AppRoute.Case("case-soon"), now))
        val last = items.copy(approvals = listOf(blocked), cases = listOf(soon))
        assertNull("one that is not theirs is not next", last.nextAfter(AppRoute.Case("case-soon"), now))
    }

    @Test
    fun aCaseThatMirrorsAnApprovalIsNotListedTwice() = runTest {
        relay.cases = { InteractionList(listOf(case(), case().copy(id = "case-mirror", actionKind = "exec.command"))) }
        assertEquals(listOf(case().id), content(read("owner")).cases.map { it.id })
    }

    @Test
    fun theDecidedListIsThePersonsOwnAndLatestFirst() = runTest {
        val pending = approval()
        val denied = pending.copy(id = "apr-denied", status = ApprovalStatus.DENIED, resolvedAtSeconds = 1797638500.0)
        val approved = pending.copy(id = "apr-approved", status = ApprovalStatus.APPROVED, resolvedAtSeconds = 1797638600.0)
        val expired = pending.copy(id = "apr-expired", expired = true, expiresAtSeconds = 1797638400.0)
        relay.approvals = { ApprovalList(listOf(pending, expired, denied, approved), 4, "2026-12-16") }
        val store = InboxStore(session(scope(), "owner"), relay)
        store.decided.ensureLoaded()
        advanceUntilIdle()
        assertEquals(listOf("apr-approved", "apr-denied", "apr-expired"), (store.decided.state.value as LoadState.Content).value.map { it.id })
        assertEquals("even for an owner", listOf(ApprovalScope.MINE), relay.scopes)
        assertEquals(listOf<ApprovalStatus?>(null), relay.statuses)
    }

    @Test
    fun tasksShowTheMembersListAndAnUnknownStatusStaysReadable() = runTest {
        var file = "tasks-ok.json"
        var failure: RelayError? = null
        val work = object : WorkRelay by unexpected() {
            override suspend fun tasks(workspaceId: String, status: NativeTaskFilter?, limit: Int, offset: Int): NativeTaskList {
                assertEquals("ws_a", workspaceId)
                failure?.let { throw it }
                return fixture(file, NativeTaskList.serializer())
            }
        }
        val store = TasksStore(session(scope()), work)
        store.list.ensureLoaded()
        advanceUntilIdle()
        val shown = (store.list.state.value as LoadState.Content).value
        assertEquals(listOf(NativeTaskState.RUNNING, NativeTaskState.COMPLETED), shown.tasks.take(2).map { it.state })

        file = "tasks-unknown-status.json"
        store.list.refresh()
        advanceUntilIdle()
        assertTrue((store.list.state.value as LoadState.Content).value.tasks.any { it.state == NativeTaskState.UNKNOWN })

        failure = refused(404, "not_a_member")
        store.list.refresh()
        advanceUntilIdle()
        assertTrue("the list goes when the access ends", store.list.state.value is LoadState.Failed)
    }
}
