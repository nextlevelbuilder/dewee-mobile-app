package com.nextlevelbuilder.dewee.devbox

import com.nextlevelbuilder.dewee.core.DevBox
import com.nextlevelbuilder.dewee.core.DevBoxControlRequest
import com.nextlevelbuilder.dewee.core.DevBoxControlResult
import com.nextlevelbuilder.dewee.core.DevBoxList
import com.nextlevelbuilder.dewee.core.DevBoxTaskList
import com.nextlevelbuilder.dewee.network.DevBoxAction
import com.nextlevelbuilder.dewee.network.DevBoxRelay
import com.nextlevelbuilder.dewee.network.RelayError
import com.nextlevelbuilder.dewee.workspace.session
import java.io.IOException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class DevBoxDetailTest {
    private val relay = FakeBoxes()

    private class FakeBoxes : DevBoxRelay {
        var box = DevBox("b", "build", "ready", "small", revision = "r1", canControl = true)
        var offline = false
        val sent = mutableListOf<Pair<DevBoxAction, DevBoxControlRequest>>()
        var answer: (DevBoxAction) -> DevBoxControlResult = { error("no answer set") }

        override suspend fun devBoxes(workspaceId: String) = DevBoxList(listOf(box), truncated = false)

        override suspend fun devBox(workspaceId: String, devBoxId: String): DevBox {
            if (offline) throw RelayError.Network("r", IOException())
            return box
        }

        override suspend fun devBoxTasks(workspaceId: String, devBoxId: String) = DevBoxTaskList(emptyList())

        override suspend fun controlDevBox(
            workspaceId: String,
            devBoxId: String,
            action: DevBoxAction,
            request: DevBoxControlRequest,
        ): DevBoxControlResult {
            sent += action to request
            return answer(action)
        }
    }

    private fun TestScope.opened(): DevBoxDetail {
        val detail = DevBoxStore(session(CoroutineScope(SupervisorJob() + StandardTestDispatcher(testScheduler))), relay).detail("b")
        detail.onShown()
        runCurrent()
        return detail
    }

    private fun refusal(status: Int, code: String, reason: String? = null) = RelayError.Server(status, code, "", null, "req", reason)

    @Test
    fun runningWorkIsInterruptedOnlyAfterThePersonConfirms() = runTest {
        val detail = opened()
        relay.answer = { throw refusal(409, "devbox_tasks_running") }
        detail.press(DevBoxAction.STOP)
        detail.press(DevBoxAction.STOP)
        runCurrent()
        assertEquals(1, relay.sent.size)
        assertNull(relay.sent.single().second.interruptTasks)
        assertEquals("r1", detail.control.value.confirm?.revision)

        relay.answer = {
            relay.box = relay.box.copy(state = "stopped", revision = "r2")
            DevBoxControlResult(relay.box)
        }
        detail.confirm()
        runCurrent()
        assertEquals(true, relay.sent.last().second.interruptTasks)
        assertEquals("r1", relay.sent.last().second.revision)
        assertEquals(ControlNote.Kind.OFF, detail.control.value.note?.kind)
    }

    @Test
    fun keepingItRunningSendsNothingMore() = runTest {
        val detail = opened()
        relay.answer = { throw refusal(409, "devbox_tasks_running") }
        detail.press(DevBoxAction.SLEEP)
        runCurrent()
        detail.keep()
        runCurrent()
        assertEquals(1, relay.sent.size)
        assertEquals(ControlNote.Kind.KEPT, detail.control.value.note?.kind)
    }

    @Test
    fun anUnknownResultIsReadBackBeforeAnythingMoreIsOffered() = runTest {
        val detail = opened()
        relay.answer = {
            relay.offline = true
            throw refusal(503, "runtime_unavailable", "devbox_result_unknown")
        }
        detail.press(DevBoxAction.SLEEP)
        runCurrent()
        assertEquals(ControlNote.Kind.UNKNOWN, detail.control.value.note?.kind)
        assertTrue(detail.control.value.mustRead)
        detail.press(DevBoxAction.SLEEP)
        runCurrent()
        assertEquals(1, relay.sent.size)

        relay.offline = false
        detail.readAgain()
        runCurrent()
        assertEquals(false, detail.control.value.mustRead)
    }

    @Test
    fun aWokenBoxIsFollowedUntilItIsReady() = runTest {
        relay.box = relay.box.copy(state = "sleeping")
        val detail = opened()
        relay.answer = {
            relay.box = relay.box.copy(state = "provisioning")
            DevBoxControlResult(relay.box)
        }
        detail.press(DevBoxAction.WAKE)
        runCurrent()
        assertEquals(ControlNote.Kind.STARTING, detail.control.value.note?.kind)
        relay.box = relay.box.copy(state = "ready")
        advanceTimeBy(DevBoxDetail.FOLLOW_EVERY)
        advanceUntilIdle()
        assertEquals(ControlNote.Kind.ON, detail.control.value.note?.kind)
    }
}
