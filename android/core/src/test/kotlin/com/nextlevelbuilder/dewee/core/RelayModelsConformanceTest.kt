package com.nextlevelbuilder.dewee.core

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class RelayModelsConformanceTest {
    private fun fixture(name: String): String {
        val dir = requireNotNull(System.getProperty("dewee.conformanceDir")) { "dewee.conformanceDir is not set" }
        return File(dir, name).readText()
    }

    @Test
    fun metaDecodesAndIgnoresUnknownFields() {
        val meta = RelayJson.json.decodeFromString(RelayMeta.serializer(), fixture("meta.json"))
        assertEquals("2026-12-03", meta.contractVersion)
        assertEquals("/oauth/client/authorize", meta.signIn?.authorizePath)
        assertTrue(meta.supports.sessionRunStatus)
        assertFalse(meta.supports.chatAttachments)
    }

    @Test
    fun metaWithoutSupportsReadsAsUnsupported() {
        val meta = RelayJson.json.decodeFromString(RelayMeta.serializer(), """{"contract_version":"2026-01-01"}""")
        assertFalse(meta.supports.sessionRunStatus)
        assertFalse(meta.supports.runsContinueAfterDisconnect)
        assertNull(meta.consoleOrigin)
    }

    @Test
    fun workspacesDecodeWithUnknownFields() {
        val list = RelayJson.json.decodeFromString(WorkspaceList.serializer(), fixture("workspaces.json"))
        assertEquals(listOf("ws_synthetic_0001", "ws_synthetic_0002"), list.workspaces.map { it.id })
        assertEquals("Không gian thử nghiệm B", list.workspaces[1].name)
        assertEquals("owner", list.workspaces[0].role)
    }

    @Test
    fun capabilitiesFailClosedOnUnknownOrMissingState() {
        val caps = RelayJson.json.decodeFromString(WorkspaceCapabilities.serializer(), fixture("capabilities.json"))
        assertTrue(caps.isUsable(CapabilityGroup.CHAT))
        assertFalse(caps.feature(CapabilityGroup.CHAT).child("attachments").isUsable)
        assertTrue(caps.feature(CapabilityGroup.CHAT).child("run_status").isUsable)
        assertEquals(FeatureState.SCOPE_REQUIRED, caps.feature(CapabilityGroup.WORK).state)
        assertEquals(FeatureState.FORBIDDEN, caps.feature("usage").state)
        assertEquals(FeatureState.UNKNOWN, caps.feature("connectors").state)
        assertFalse(caps.isUsable("connectors"))
        assertFalse(caps.isUsable("group_the_server_never_sent"))
        assertFalse(caps.feature(CapabilityGroup.CHAT).child("child_the_server_never_sent").isUsable)
    }

    @Test
    fun tokenResponseDecodesAndHidesCredentialsFromToString() {
        val token = RelayJson.json.decodeFromString(TokenResponse.serializer(), fixture("token-response.json"))
        assertTrue(token.isUsable)
        assertEquals(900L, token.expiresInSeconds)
        assertFalse(token.toString().contains("SYNTHETIC"))
    }

    @Test
    fun tokenResponseWithoutLifetimeIsNotUsable() {
        val token = TokenResponse("dfa_x", "Bearer", 0, "dfr_x")
        assertFalse(token.isUsable)
        assertFalse(TokenResponse("dfa_x", "mac", 900, "dfr_x").isUsable)
    }

    @Test
    fun errorEnvelopeDecodes() {
        val root = RelayJson.json.parseToJsonElement(fixture("error-refresh-replay.json"))
        val body = (root as kotlinx.serialization.json.JsonObject)["body"].toString()
        val envelope = RelayJson.json.decodeFromString(ErrorEnvelope.serializer(), body)
        assertEquals("token_revoked", envelope.error.code)
    }
}
