package com.nextlevelbuilder.dewee.core

import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerializationException
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

/** Every HTTP fixture of the golden suite: accept decodes, reject fails on the same field. */
class HttpConformanceTest {
    private val serializers: Map<String, KSerializer<*>> = mapOf(
        "schemas/meta.schema.json" to RelayMeta.serializer(),
        "schemas/workspaces.schema.json" to WorkspaceList.serializer(),
        "schemas/capabilities.schema.json" to WorkspaceCapabilities.serializer(),
        "schemas/token-response.schema.json" to TokenResponse.serializer(),
        "schemas/error-envelope.schema.json" to ErrorEnvelope.serializer(),
        "schemas/sessions.schema.json" to ChatSessionList.serializer(),
        "schemas/chat-history.schema.json" to ChatHistoryPage.serializer(),
        "schemas/chat-abort.schema.json" to ChatAbortResult.serializer(),
    )

    private fun decode(entry: ConformanceSuite.Entry): Any? {
        val serializer = serializers[entry.schema] ?: error("No decoder for ${entry.schema}")
        return RelayJson.json.decodeFromString(serializer, ConformanceSuite.read(entry))
    }

    @Test
    fun everyHttpFixtureMatchesItsExpectation() {
        val http = ConformanceSuite.entries.filter { it.file.startsWith("fixtures/http/") }
        assertTrue("the suite has HTTP fixtures", http.size >= 20)
        http.forEach { entry ->
            if (entry.accepted) {
                decode(entry)
            } else {
                val blamed = ConformanceSuite.blamedField(requireNotNull(entry.expectError) { "${entry.file} has no expect_error" })
                try {
                    decode(entry)
                    fail("${entry.file} was accepted but must be rejected: ${entry.case}")
                } catch (e: SerializationException) {
                    assertTrue("${entry.file}: '${e.message}' should blame $blamed", blames(e, blamed))
                } catch (e: IllegalArgumentException) {
                    assertTrue("${entry.file}: '${e.message}' should blame $blamed", blames(e, blamed))
                }
            }
        }
    }

    private fun blames(e: Exception, field: String): Boolean = ConformanceSuite.blames(e.message.orEmpty(), field)

    @Test
    fun everyIndexEntryIsHandledByAPlatformTest() {
        val unhandled = ConformanceSuite.entries.filterNot {
            (it.file.startsWith("fixtures/http/") && it.schema in serializers) || it.file.startsWith("fixtures/sse/")
        }
        assertEquals(emptyList<ConformanceSuite.Entry>(), unhandled)
    }

    @Test
    fun olderServerReadsAsUnsupportedWithoutHandoff() {
        val meta = RelayJson.json.decodeFromString(RelayMeta.serializer(), ConformanceSuite.read("fixtures/http/meta-older-server.json"))
        assertFalse(meta.supports.sessionRunStatus)
        assertFalse(meta.supports.chatAttachments)
        assertNull(meta.consoleOrigin)
    }

    @Test
    fun capabilitiesIgnoreUnknownGroupsAndReadMissingOnesAsUnsupported() {
        val caps = RelayJson.json.decodeFromString(
            WorkspaceCapabilities.serializer(),
            ConformanceSuite.read("fixtures/http/capabilities-unknown-group.json"),
        )
        assertTrue(caps.isUsable(CapabilityGroup.CHAT))
        assertEquals(FeatureState.UNSUPPORTED, caps.feature(CapabilityGroup.WORK).state)
        assertFalse(caps.feature(CapabilityGroup.CHAT).child("attachments").isUsable)
    }

    @Test
    fun workspacesKeepVietnameseNames() {
        val list = RelayJson.json.decodeFromString(WorkspaceList.serializer(), ConformanceSuite.read("fixtures/http/workspaces-ok.json"))
        assertEquals("Nhóm Thử Nghiệm", list.workspaces[1].name)
    }

    @Test
    fun tokenResponseNeverPrintsCredentials() {
        val token = RelayJson.json.decodeFromString(TokenResponse.serializer(), ConformanceSuite.read("fixtures/http/auth-exchange-ok.json"))
        assertFalse(token.toString().contains(token.accessToken))
        assertFalse(token.toString().contains(token.refreshToken))
    }

    @Test
    fun blamedFieldReadsTheValidatorMessages() {
        assertEquals("console_origin", ConformanceSuite.blamedField("$.console_origin: does not match"))
        assertEquals("id", ConformanceSuite.blamedField("$.workspaces[0]: missing required 'id'"))
        assertEquals("state", ConformanceSuite.blamedField("$.features.chat.children.attachments.state: "))
        assertEquals("kind", ConformanceSuite.blamedField("frame 1 (tool.call.completed).ui_action.kind: "))
        assertEquals("data is not JSON", ConformanceSuite.blamedField("frame 1 (message.delta): data is not JSON"))
        assertTrue(ConformanceSuite.blames("$.workspaces[0].id: missing", "id"))
        assertFalse(ConformanceSuite.blames("ui_action is invalid", "id"))
        assertFalse(ConformanceSuite.blames("unkind frame", "kind"))
    }

    @Test
    fun unknownGroupWithAnUnknownStateRejectsTheWholeAnswer() {
        val answer = """{"contract_version":"2026-12-03","features":{"chat":{"state":"on"},"future_group":{"state":"paused"}}}"""
        val result = runCatching { RelayJson.json.decodeFromString(WorkspaceCapabilities.serializer(), answer) }
        // SerializationException extends IllegalArgumentException, so this covers both decode paths.
        assertTrue("got $result", result.exceptionOrNull() is IllegalArgumentException)
    }
}
