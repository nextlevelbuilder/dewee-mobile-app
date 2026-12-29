package com.nextlevelbuilder.dewee.network

import com.nextlevelbuilder.dewee.core.ConformanceSuite
import com.nextlevelbuilder.dewee.core.RelayJson
import com.nextlevelbuilder.dewee.core.SetupResponse
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.JsonObject
import org.junit.Assert.assertEquals
import org.junit.Test

class SetupActionRoutesTest {
    private val relay = FakeRelay()
    private val client = RelayClient(relay.transport(), StaticTokens("dfa_SYNTHETIC_a"))

    private fun body(file: String) =
        ConformanceSuite.readStaged(ConformanceSuite.stagedEntries.single { it.file == "fixtures/upstream/$file" })

    private fun json(text: String) = RelayJson.json.decodeFromString(JsonObject.serializer(), text)

    private val card = "00000000-0000-4000-8000-0000000000a1"

    @Test
    fun cardsAreAskedForOneChat() = runBlocking {
        relay.on("workspaces/ws_1/actions", FakeRelay.Answer.Body(200, body("actions-list-ok.json")))
        assertEquals("pending", client.setupActions("ws_1", "agent:helper:app:direct:x").actions.single().status)
        assertEquals("agent:helper:app:direct:x", relay.requests.single().request.url.queryParameter("session_key"))
    }

    @Test
    fun anAnswerIsSentAsThePublishedRequest() = runBlocking {
        relay.on("workspaces/ws_1/actions/$card/respond", FakeRelay.Answer.Body(200, body("actions-respond-replayed.json")))
        val result = client.respondSetupAction("ws_1", card, SetupResponse(selected = listOf("friendly")))
        assertEquals("helper", result.continuation?.agentKey)
        assertEquals(json(body("actions-respond-request.json")), json(relay.requests.single().body!!))
    }

    @Test
    fun aConflictCarriesTheCardAndTheConsoleLink() = runBlocking {
        relay.on("workspaces/ws_1/actions/$card/respond", FakeRelay.Answer.Body(409, body("actions-respond-console-required.json")))
        val refusal = runCatching { client.respondSetupAction("ws_1", card, SetupResponse()) }.exceptionOrNull()
        refusal as RelayError.SetupConflict
        assertEquals("console_required", refusal.code)
        assertEquals("secret_request", refusal.action?.kind)
        assertEquals("https://console.example/workspaces/wsp-1", refusal.consoleUrl)
    }

    @Test
    fun theHandOverTurnCarriesNoMessage() {
        val fixture = ConformanceSuite.read("fixtures/http/chat-stream-request-continuation.json")
        val sent = json(fixture)
        val turn = ChatTurn(
            sessionKey = sent["session_key"].toString().trim('"'),
            agentKey = sent["agent_key"].toString().trim('"'),
            setupActionId = sent["setup_action_id"].toString().trim('"'),
        )
        assertEquals(sent, json(RelayJson.json.encodeToString(ChatTurn.serializer(), turn)))
    }
}
