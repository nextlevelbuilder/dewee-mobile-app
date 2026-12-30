package com.nextlevelbuilder.dewee.network

import com.nextlevelbuilder.dewee.core.RoomListRequest
import com.nextlevelbuilder.dewee.core.RoomPageRequest
import com.nextlevelbuilder.dewee.core.RoomSendRequest
import com.nextlevelbuilder.dewee.core.RoomVisibility
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class RoomRoutesTest {
    private val relay = FakeRelay()
    private val client = RelayClient(relay.transport(), StaticTokens("dfa_SYNTHETIC_a"))

    private fun answer(text: String, status: Int = 200) = FakeRelay.Answer.Body(status, text)

    @Test
    fun everyOperationIsAPostWithAClosedBodyAndNoQuery() = runBlocking {
        relay.on("workspaces/ws_1/rooms/directory", answer("""{"users":[],"self_user_id":"u"}"""))
        relay.on("workspaces/ws_1/rooms/list", answer("""{"rooms":[],"self_user_id":"u"}"""))
        client.roomDirectory("ws_1")
        client.rooms("ws_1", RoomListRequest())
        assertEquals(listOf("{}", "{}"), relay.requests.map { it.body })
        assertTrue(relay.requests.all { it.request.method == "POST" && it.request.url.query == null })
    }

    @Test
    fun aSendCarriesExactlyWhatWasFrozen() = runBlocking {
        relay.on("workspaces/ws_1/rooms/send", answer("""{"error":{"code":"idempotency_conflict","message":""}}""", 409))
        val request = RoomSendRequest("room", "Hello", "one", RoomVisibility.PRIVATE, listOf("u2"), "m1")
        val error = runCatching { client.sendRoomMessage("ws_1", request) }.exceptionOrNull() as RelayError.Server
        assertEquals("idempotency_conflict", error.code)
        assertEquals(
            """{"room_id":"room","body_md":"Hello","client_message_id":"one","visibility":"addressed_private",""" +
                """"recipient_user_ids":["u2"],"reply_to_message_id":"m1"}""",
            relay.requests.single().body,
        )
    }

    @Test
    fun aSyncWithoutACursorIsNotSent() = runBlocking {
        assertTrue(runCatching { client.syncRoom("ws_1", RoomPageRequest("room")) }.exceptionOrNull() is IllegalArgumentException)
        assertNull(relay.requests.firstOrNull())
    }
}
