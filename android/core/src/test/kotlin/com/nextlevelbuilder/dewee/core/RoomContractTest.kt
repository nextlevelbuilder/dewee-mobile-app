package com.nextlevelbuilder.dewee.core

import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Test

/** The mirrored room vectors: what the contract accepts decodes, what it refuses does not. */
class RoomContractTest {
    @Serializable
    private data class Vector(val schema: String, val valid: Boolean, val body: JsonObject)

    private val vectors = Json.decodeFromString(ListSerializer(Vector.serializer()), ConformanceSuite.read("vectors/collab-v0.vectors.json"))

    // Request bodies are closed, so an unknown key is a refusal there.
    private val closed = Json { explicitNulls = false }

    private val requests: Map<String, KSerializer<*>> = mapOf(
        "SendMessage" to RoomSendRequest.serializer(),
        "ReadState" to RoomReadRequest.serializer(),
        "AcceptResult" to RoomAcceptRequest.serializer(),
        "UpdateRoom" to RoomUpdateRequest.serializer(),
    )
    private val answers: Map<String, KSerializer<*>> = mapOf(
        "CollabMessage" to RoomMessage.serializer(),
        "RealtimeEnvelope" to RoomEvent.serializer(),
    )

    @Test
    fun everyVectorMatchesItsExpectation() {
        vectors.forEach { vector ->
            val decode = {
                val request = requests[vector.schema]
                if (request != null) {
                    closed.decodeFromJsonElement(request, vector.body)
                } else {
                    RelayJson.json.decodeFromJsonElement(answers.getValue(vector.schema), vector.body)
                }
            }
            val result = runCatching { decode() }
            assertEquals("${vector.schema} ${vector.body}", vector.valid, result.isSuccess)
        }
    }

    @Test
    fun aRequestLeavesOutWhatItDoesNotHave() {
        val sent = RelayJson.json.encodeToString(RoomSendRequest.serializer(), RoomSendRequest("room", "Hello", "one"))
        assertEquals("""{"room_id":"room","body_md":"Hello","client_message_id":"one"}""", sent)
        assertEquals("{}", RelayJson.json.encodeToString(RoomListRequest.serializer(), RoomListRequest()))
    }

    @Test
    fun aMessageNeverKeepsAFileToken() {
        val message = RoomMessage(
            id = "m",
            roomId = "r",
            sender = RoomSender.AGENT,
            visibility = RoomVisibility.PUBLIC,
            body = "See /v1/files/a.pdf?ft=abc.def",
            anchorPublicSeq = 1,
            createdAt = "2026-12-28T03:00:00Z",
        )
        assertFalse(message.withoutFileTokens().body.contains("ft="))
        assertNull(message.publicSeq)
    }
}
