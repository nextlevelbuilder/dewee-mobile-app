package com.nextlevelbuilder.dewee.workspace

import com.nextlevelbuilder.dewee.core.RelayErrorKind
import com.nextlevelbuilder.dewee.network.RelayError
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class WorkspaceSessionTest {
    private fun TestScope.account() = CoroutineScope(SupervisorJob() + StandardTestDispatcher(testScheduler))

    // Confirmed writes

    @Test
    fun aConfirmedWriteOutlivesItsScreenAndTheListsAreReadAgain() = runTest {
        val session = session(account())
        var refreshed = 0
        session.onRefresh { refreshed += 1 }
        val server = CompletableDeferred<Unit>()
        var written = false
        val screen = launch {
            session.confirmed {
                server.await()
                written = true
            }
        }
        runCurrent()
        screen.cancel()
        server.complete(Unit)
        advanceUntilIdle()
        assertTrue(written)
        assertEquals(1, refreshed)
    }

    @Test
    fun aConfirmedWriteOutlivesASwitchButNotTheAccount() = runTest {
        val account = account()
        val session = session(account)
        val server = CompletableDeferred<Unit>()
        var written = false
        val decided = async {
            session.confirmed {
                server.await()
                written = true
                "decided"
            }
        }
        runCurrent()
        session.close()
        server.complete(Unit)
        advanceUntilIdle()
        assertTrue(written)
        assertEquals("decided", decided.await())

        var ended = false
        launch {
            session.confirmed {
                try {
                    awaitCancellation()
                } finally {
                    ended = true
                }
            }
        }
        runCurrent()
        account.cancel()
        advanceUntilIdle()
        assertTrue("no retry runs under the next sign-in", ended)
    }

    @Test
    fun aFailedWriteReachesTheCallerAndStillReadsTheLiveState() = runTest {
        val session = session(account())
        var refreshed = 0
        session.onRefresh { refreshed += 1 }
        runCurrent()
        val result = async { runCatching { session.confirmed { throw refused(409, "conflict") } } }
        advanceUntilIdle()
        assertThrows(RelayError.Server::class.java) { result.getCompleted().getOrThrow() }
        assertEquals(1, refreshed)
    }

    // Live reads

    @Test
    fun aFailedRefreshKeepsAndMarksTheContentUntilTheAccessEnds() = runTest {
        val session = session(account())
        var answer: () -> List<String> = { listOf("a") }
        val live = LiveRead(session, List<String>::isEmpty) { answer() }
        assertEquals(LoadState.Loading, live.state.value)
        live.ensureLoaded()
        advanceUntilIdle()
        assertEquals(LoadState.Content(listOf("a")), live.state.value)

        answer = { throw offline }
        session.requestRefresh()
        advanceUntilIdle()
        assertEquals(LoadState.Content(listOf("a"), LoadState.Offline("req-offline")), live.state.value)
        assertFalse(live.isRefreshing.value)

        answer = { emptyList() }
        live.refresh()
        advanceUntilIdle()
        assertEquals(LoadState.Empty, live.state.value)

        answer = { listOf("b") }
        live.refresh()
        advanceUntilIdle()
        answer = { throw refused(403, "forbidden") }
        live.refresh()
        advanceUntilIdle()
        assertEquals(LoadState.Failed(RelayErrorKind.DENIED, "req-403"), live.state.value)
    }

    @Test
    fun aListNobodyOpenedIsNotReadOnRefresh() = runTest {
        val session = session(account())
        var reads = 0
        LiveRead(session) { reads += 1 }
        session.requestRefresh()
        advanceUntilIdle()
        assertEquals(0, reads)
    }

    @Test
    fun aNewerReadReplacesAnOlderOneAndNothingIsShownAfterTheWorkspaceCloses() = runTest {
        val session = session(account())
        val answers = List(3) { CompletableDeferred<String>() }
        var reads = 0
        val live = LiveRead(session) { answers[reads++].await() }
        live.ensureLoaded()
        runCurrent()
        live.refresh()
        runCurrent()
        answers[1].complete("new")
        advanceUntilIdle()
        answers[0].complete("old")
        advanceUntilIdle()
        assertEquals(LoadState.Content("new"), live.state.value)

        live.refresh()
        runCurrent()
        session.close()
        answers[2].complete("late")
        advanceUntilIdle()
        assertEquals(LoadState.Content("new"), live.state.value)
    }

    @Test
    fun aClosedReadLeavesTheWorkspaceOpen() = runTest {
        val session = session(account())
        var reads = 0
        val live = LiveRead(session) { reads += 1 }
        live.ensureLoaded()
        advanceUntilIdle()
        live.close()
        session.requestRefresh()
        advanceUntilIdle()
        assertEquals(1, reads)
        assertTrue(session.isOpen)
    }
}
