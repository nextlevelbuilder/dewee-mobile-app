package com.nextlevelbuilder.dewee.network

import com.nextlevelbuilder.dewee.core.ConformanceSuite
import com.nextlevelbuilder.dewee.core.DevBoxControlRequest
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Test

class DevBoxRoutesTest {
    private val relay = FakeRelay()
    private val client = RelayClient(relay.transport(), StaticTokens("dfa_SYNTHETIC_a"))
    private val box = "00000000-0000-4000-8000-0000000000b1"

    private fun body(file: String) =
        ConformanceSuite.readStaged(ConformanceSuite.stagedEntries.single { it.file == "fixtures/upstream/$file" })

    @Test
    fun anActionNamesTheBoxAsItWasReadAndInterruptsOnlyWhenAsked() = runBlocking {
        relay.on(
            "workspaces/ws_1/devboxes/$box/sleep",
            FakeRelay.Answer.Body(409, body("devboxes-control-tasks-running.json")),
            FakeRelay.Answer.Body(200, body("devboxes-control-sleep-ok.json")),
        )
        val refusal = runCatching { client.controlDevBox("ws_1", box, DevBoxAction.SLEEP, DevBoxControlRequest("rev1")) }
            .exceptionOrNull() as RelayError.Server
        assertEquals("devbox_tasks_running", refusal.code)
        val done = client.controlDevBox("ws_1", box, DevBoxAction.SLEEP, DevBoxControlRequest("rev1", interruptTasks = true))
        assertEquals(true, done.checksWaiting)
        assertEquals(
            listOf("""{"revision":"rev1"}""", """{"revision":"rev1","interrupt_tasks":true}"""),
            relay.requests.map { it.body },
        )
    }

    @Test
    fun readsAskForTheBoxAndItsTasks() = runBlocking {
        relay.on("workspaces/ws_1/devboxes", FakeRelay.Answer.Body(200, body("devboxes-list-truncated.json")))
        relay.on("workspaces/ws_1/devboxes/$box", FakeRelay.Answer.Body(200, body("devboxes-get-control-ok.json")))
        relay.on("workspaces/ws_1/devboxes/$box/tasks", FakeRelay.Answer.Body(200, body("devboxes-tasks-ok.json")))
        assertEquals(true, client.devBoxes("ws_1").truncated)
        assertEquals(true, client.devBox("ws_1", box).canControl)
        assertEquals(2, client.devBoxTasks("ws_1", box).tasks.size)
    }
}
