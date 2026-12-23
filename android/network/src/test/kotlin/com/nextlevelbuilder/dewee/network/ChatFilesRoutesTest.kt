package com.nextlevelbuilder.dewee.network

import com.nextlevelbuilder.dewee.core.ChatFiles
import com.nextlevelbuilder.dewee.core.ChatMediaRef
import com.nextlevelbuilder.dewee.core.RelayErrorKind
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.io.OutputStream
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class ChatFilesRoutesTest {
    private val relay = FakeRelay()
    private val client = RelayClient(relay.transport(), StaticTokens("dfa_SYNTHETIC_a", fresh = "dfa_SYNTHETIC_b"))
    private val session = "agent:assistant:app:a1"
    private val path = "/v1/files/reports/week%2051.pdf"
    private val open = "workspaces/ws_1/chat/files/open"

    private suspend fun open(into: OutputStream, maxBytes: Long = ChatFiles.MAX_DOWNLOAD_BYTES) =
        client.openChatFile("ws_1", session, path, into, maxBytes)

    @Test
    fun uploadIsOneFilePartAndSurvivesARefresh() = runBlocking {
        relay.on(
            "workspaces/ws_1/chat/media",
            FakeRelay.Answer.Body(401, """{"error":{"code":"token_expired","message":"expired"}}"""),
            FakeRelay.Answer.Body(201, FakeRelay.fixture("fixtures/http/media-upload-ok.json")),
        )
        val ref = client.uploadChatFile("ws_1", ChatUpload("notes.txt", "not a type", "xin chao".toByteArray()))
        assertTrue(ref.path.isNotEmpty())
        val sent = relay.requests[1]
        assertTrue(sent.request.body!!.contentType().toString().startsWith("multipart/form-data; boundary="))
        val body = sent.body!!
        assertTrue(body, "name=\"file\"; filename=\"notes.txt\"" in body)
        assertTrue(body, "Content-Type: application/octet-stream" in body)
        assertTrue(body, "xin chao" in body)
        assertEquals("the repeat carries the same bytes", relay.requests[0].body, body)
        assertEquals(null, sent.request.header("Idempotency-Key"))
    }

    @Test
    fun uploadRefusesBadNamesAndSizesBeforeSending() {
        assertThrows(IllegalArgumentException::class.java) { ChatUpload("a/b.txt", null, ByteArray(1)) }
        assertThrows(IllegalArgumentException::class.java) { ChatUpload("a.txt", null, ByteArray(0)) }
        assertThrows(IllegalArgumentException::class.java) {
            ChatUpload("a.txt", null, ByteArray(ChatFiles.MAX_UPLOAD_BYTES.toInt() + 1))
        }
    }

    @Test
    fun messageCarriesItsUploadedFiles() = runBlocking {
        relay.on(
            "workspaces/ws_1/chat/stream",
            FakeRelay.Answer.Body(200, FakeRelay.fixture("fixtures/sse/stream-text-ok.sse"), contentType = "text/event-stream"),
            FakeRelay.Answer.Body(200, FakeRelay.fixture("fixtures/sse/stream-text-ok.sse"), contentType = "text/event-stream"),
        )
        val ref = ChatMediaRef("uploads/1", "notes.txt", "text/plain")
        client.chatStream("ws_1", ChatTurn("hi", media = listOf(ref))).toList()
        client.chatStream("ws_1", ChatTurn("hi")).toList()
        assertEquals(
            """{"message":"hi","media":[{"path":"uploads/1","filename":"notes.txt","mime_type":"text/plain"}]}""",
            relay.requests[0].body,
        )
        assertEquals("""{"message":"hi"}""", relay.requests[1].body)
        assertThrows(IllegalArgumentException::class.java) { ChatTurn("hi", media = List(11) { ref }) }
        Unit
    }

    @Test
    fun openedFileKeepsItsBytesUnderASafeNameAndType() = runBlocking {
        val bytes = ByteArray(200_000) { it.toByte() }
        relay.on(
            open,
            FakeRelay.Answer.Bytes(
                bytes,
                mapOf("Content-Type" to "text/html", "Content-Disposition" to "attachment; filename=\"../../evil.html\""),
            ),
            FakeRelay.Answer.Bytes(bytes, mapOf("Content-Type" to "application/pdf")),
        )
        val into = ByteArrayOutputStream()
        assertEquals(OpenedChatFile("evil.html", "application/octet-stream", 200_000), open(into))
        assertArrayEquals(bytes, into.toByteArray())
        assertEquals(OpenedChatFile("week 51.pdf", "application/pdf", 200_000), open(ByteArrayOutputStream()))
        assertEquals("""{"session_key":"agent:assistant:app:a1","path":"$path"}""", relay.requests[0].body)
    }

    @Test
    fun fileOverTheBoundIsRefusedWithAndWithoutAnAnnouncedLength() = runBlocking {
        relay.on(
            open,
            FakeRelay.Answer.Bytes(ByteArray(11), emptyMap()),
            FakeRelay.Answer.Bytes(ByteArray(11), emptyMap(), announcesLength = false),
            FakeRelay.Answer.Bytes(ByteArray(10), emptyMap(), announcesLength = false),
        )
        repeat(2) {
            val into = ByteArrayOutputStream()
            val error = runCatching { open(into, maxBytes = 10) }.exceptionOrNull()
            assertTrue("got $error", error is RelayError.Malformed && error.tooLarge)
            assertEquals(0, into.size())
        }
        assertEquals(10L, open(ByteArrayOutputStream(), maxBytes = 10).size)
    }

    @Test
    fun failureToSaveIsNotANetworkFailure() = runBlocking {
        relay.on(open, FakeRelay.Answer.Bytes(ByteArray(10), emptyMap()))
        val full = IOException("disk full")
        val error = runCatching {
            open(object : OutputStream() {
                override fun write(b: Int) = throw full
            })
        }.exceptionOrNull()
        // Coroutines may copy the exception to add the caller's trace; its message stays.
        assertEquals(IOException::class, error!!::class)
        assertEquals(full.message, error.message)
    }

    @Test
    fun unsafePathOrSessionIsNeverSentAndARefusedTypeIsNamed() = runBlocking {
        val sink = ByteArrayOutputStream()
        listOf("/etc/passwd", "/v1/files/../x", "$path?ft=token").forEach {
            assertTrue(runCatching { client.openChatFile("ws_1", session, it, sink) }.exceptionOrNull() is IllegalArgumentException)
        }
        assertTrue(runCatching { client.openChatFile("ws_1", "a/b", path, sink) }.exceptionOrNull() is IllegalArgumentException)
        assertEquals(0, relay.requests.size)
        relay.on(open, FakeRelay.Answer.Body(413, """{"error":{"code":"invalid_request","message":"large"}}"""))
        val error = runCatching { open(sink) }.exceptionOrNull() as RelayError.Server
        assertSame(RelayErrorKind.TOO_LARGE, error.kind)
    }

    @Test
    fun sessionStatusEncodesTheKeyAsOneSegment() = runBlocking {
        relay.on("workspaces/ws_1/sessions/agent%3Aassistant%3Aapp%3Aa1/status", FakeRelay.Answer.Body(200, """{"running":true}"""))
        assertTrue(client.sessionStatus("ws_1", session).running)
    }

    @Test
    fun agentSessionsAreFilteredByTheServer() = runBlocking {
        relay.on("workspaces/ws_1/sessions", FakeRelay.Answer.Body(200, FakeRelay.fixture("fixtures/http/sessions-ok.json")))
        client.agentSessions("ws_1", "assistant")
        assertEquals("agent_key=assistant&limit=20&offset=0", relay.requests.single().request.url.query)
        assertTrue(runCatching { client.agentSessions("ws_1", "Not A Key") }.exceptionOrNull() is IllegalArgumentException)
    }

    @Test
    fun oversizedJsonAnswerIsRefusedWithoutBeingHeld() = runBlocking {
        relay.on("workspaces", FakeRelay.Answer.Bytes(ByteArray(17 * 1024 * 1024) { ' '.code.toByte() }, emptyMap(), announcesLength = false))
        val error = runCatching { client.workspaces() }.exceptionOrNull()
        assertTrue("got $error", error is RelayError.Malformed && error.tooLarge)
    }
}
