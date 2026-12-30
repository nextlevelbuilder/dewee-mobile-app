package com.nextlevelbuilder.dewee.core

import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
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
        "schemas/approvals.schema.json#/$DEFS/list" to ApprovalList.serializer(),
        "schemas/approvals.schema.json#/$DEFS/envelope" to ApprovalEnvelope.serializer(),
        "schemas/approvals.schema.json#/$DEFS/conflict" to ApprovalConflict.serializer(),
        "schemas/interactions.schema.json#/$DEFS/list" to InteractionList.serializer(),
        "schemas/interactions.schema.json#/$DEFS/envelope" to InteractionEnvelope.serializer(),
        "schemas/interactions.schema.json#/$DEFS/conflict" to InteractionConflict.serializer(),
        "schemas/tasks.schema.json#/$DEFS/list" to NativeTaskList.serializer(),
        "schemas/tasks.schema.json#/$DEFS/envelope" to NativeTaskEnvelope.serializer(),
        "schemas/tasks.schema.json#/$DEFS/team-list" to TeamList.serializer(),
        "schemas/tasks.schema.json#/$DEFS/team-task-list" to TeamTaskList.serializer(),
        "schemas/tasks.schema.json#/$DEFS/team-task-conflict" to ErrorEnvelope.serializer(),
        "schemas/run-timeline.schema.json#/$DEFS/timeline" to RunTimeline.serializer(),
        "schemas/account-deletion.schema.json#/$DEFS/overview" to AccountDeletionOverview.serializer(),
        "schemas/account-deletion.schema.json#/$DEFS/code-sent" to AccountDeletionCodeSent.serializer(),
        "schemas/account-deletion.schema.json#/$DEFS/submitted" to AccountDeletionSubmitted.serializer(),
        "schemas/account-deletion.schema.json#/$DEFS/cancelled" to AccountDeletionCancelled.serializer(),
        "schemas/usage.schema.json#/$DEFS/usage" to Usage.serializer(),
        "schemas/usage.schema.json#/$DEFS/caps" to UsageCaps.serializer(),
        "schemas/usage.schema.json#/$DEFS/quota" to UsageQuota.serializer(),
        "schemas/usage.schema.json#/$DEFS/cap-written" to UsageCapWritten.serializer(),
        "schemas/usage.schema.json#/$DEFS/cap-deleted" to UsageCapDeleted.serializer(),
        "schemas/knowledge.schema.json#/$DEFS/created" to KnowledgeDocumentCreated.serializer(),
        "schemas/search.schema.json#/$DEFS/results" to WorkspaceSearchResults.serializer(),
        "schemas/devices.schema.json#/$DEFS/list" to DeviceList.serializer(),
        "schemas/devices.schema.json#/$DEFS/grant-list" to DeviceGrantList.serializer(),
        "schemas/devices.schema.json#/$DEFS/envelope" to DeviceEnvelope.serializer(),
        "schemas/devices.schema.json#/$DEFS/grant-envelope" to DeviceGrantEnvelope.serializer(),
        "schemas/feature-flags.schema.json#/$DEFS/flags" to WorkspaceFeatureFlags.serializer(),
        "schemas/agents.schema.json#/$DEFS/list" to AgentList.serializer(),
        "schemas/media-upload.schema.json#/$DEFS/upload" to ChatMediaRef.serializer(),
        "schemas/session-status.schema.json#/$DEFS/status" to ChatSessionStatus.serializer(),
        "schemas/workspace-admin.schema.json#/$DEFS/agent-pending" to AgentApprovalEnvelope.serializer(),
        "schemas/workspace-admin.schema.json#/$DEFS/agent-create-result" to AgentCreated.serializer(),
        "schemas/workspace-admin.schema.json#/$DEFS/connector-reconnect" to ConnectorHandoff.serializer(),
        "schemas/workspace-admin.schema.json#/$DEFS/google-status" to GoogleStatus.serializer(),
        "schemas/workspace-admin.schema.json#/$DEFS/google-connect-start" to GoogleConnectStart.serializer(),
        "schemas/workspace-admin.schema.json#/$DEFS/google-sheet-pick-status" to SheetPickStatus.serializer(),
        "schemas/workspace-admin.schema.json#/$DEFS/sources-bindings" to SourceBindingList.serializer(),
        "schemas/workspace-admin.schema.json#/$DEFS/sources-events" to SourceEvents.serializer(),
        "schemas/workspace-admin.schema.json#/$DEFS/sources-rows" to SourceRows.serializer(),
        "schemas/workspace-admin.schema.json#/$DEFS/knowledge-entities" to KnowledgeEntityList.serializer(),
        "schemas/automation.schema.json#/$DEFS/state" to AutomationState.serializer(),
        "schemas/automation.schema.json" to AutomationState.serializer(),
        "schemas/agent-changes.schema.json#/$DEFS/created" to AgentCreated.serializer(),
        "schemas/agent-changes.schema.json#/$DEFS/pending" to AgentApprovalEnvelope.serializer(),
        "schemas/integrations.schema.json#/$DEFS/reconnect" to ConnectorHandoff.serializer(),
        "schemas/integrations.schema.json#/$DEFS/googleStatus" to GoogleStatus.serializer(),
        "schemas/integrations.schema.json#/$DEFS/googleConnect" to GoogleConnectStart.serializer(),
        "schemas/integrations.schema.json#/$DEFS/pickStart" to SheetPickStart.serializer(),
        "schemas/integrations.schema.json#/$DEFS/pickStatus" to SheetPickStatus.serializer(),
        "schemas/integrations.schema.json#/$DEFS/bindings" to SourceBindingList.serializer(),
        "schemas/integrations.schema.json#/$DEFS/events" to SourceEvents.serializer(),
        "schemas/integrations.schema.json#/$DEFS/rows" to SourceRows.serializer(),
        "schemas/integrations.schema.json#/$DEFS/entities" to KnowledgeEntityList.serializer(),
    )

    /** Answers read by a parser of their own rather than a serializer. */
    private val parsers: Map<String, (JsonObject) -> Any> = mapOf(
        "schemas/workspace-admin.schema.json#/$DEFS/agent-tools-preview" to ToolPolicy::parse,
        "schemas/workspace-admin.schema.json#/$DEFS/connector-detail" to ConnectorDetail::parse,
        "schemas/workspace-admin.schema.json#/$DEFS/installed" to InstalledList::parse,
        "schemas/workspace-admin.schema.json#/$DEFS/activity" to ActivityPage::parse,
        "schemas/workspace-admin.schema.json#/$DEFS/trace" to Trace::parse,
        "schemas/agent-changes.schema.json#/$DEFS/toolsPreview" to ToolPolicy::parse,
        "schemas/agent-changes.schema.json#/$DEFS/oversight" to AgentChangeAnswer::parse,
        "schemas/integrations.schema.json#/$DEFS/connector" to ConnectorDetail::parse,
        "schemas/integrations.schema.json#/$DEFS/installed" to InstalledList::parse,
        "schemas/integrations.schema.json#/$DEFS/activity" to ActivityPage::parse,
    )

    /** What the app writes itself: a mirror here pins the fields it may send. */
    private val requests: Map<String, KSerializer<*>> = mapOf(
        "schemas/workspace-admin.schema.json#/$DEFS/agent-create-request" to SentAgent.serializer(),
        "schemas/workspace-admin.schema.json#/$DEFS/agent-tools-request" to SentTools.serializer(),
        "schemas/workspace-admin.schema.json#/$DEFS/agent-oversight-request" to SentOversight.serializer(),
        "schemas/workspace-admin.schema.json#/$DEFS/google-sheet-pick-request" to SheetPickRequest.serializer(),
        "schemas/automation.schema.json#/$DEFS/pause-request" to AutomationPauseRequest.serializer(),
    )

    private val strict = Json { ignoreUnknownKeys = false }

    private fun serializer(entry: ConformanceSuite.Entry): KSerializer<*> =
        serializers[entry.schema] ?: error("No decoder for ${entry.schema}")

    private fun check(entry: ConformanceSuite.Entry, decode: () -> Any?) {
        if (entry.accepted) {
            decode()
            return
        }
        val blamed = ConformanceSuite.blamedField(requireNotNull(entry.expectError) { "${entry.file} has no expect_error" })
        // SerializationException extends IllegalArgumentException, so this covers both decode paths.
        val refusal = runCatching(decode).exceptionOrNull() as? IllegalArgumentException
            ?: throw AssertionError("${entry.file} must be rejected: ${entry.case}")
        val message = refusal.message.orEmpty()
        // For a wrong type the validator names the rule; the field is in the path before it.
        val field = if (blamed == "expected type") requireNotNull(entry.expectError).substringBefore(':').substringAfterLast('.') else blamed
        assertTrue("${entry.file}: '$message' should blame $field", ConformanceSuite.blames(message, field))
    }

    @Test
    fun everyHttpFixtureMatchesItsExpectation() {
        val http = ConformanceSuite.entries.filter { it.file.startsWith("fixtures/http/") }
        assertTrue("the suite has HTTP fixtures", http.size >= 20)
        (http + ConformanceSuite.relayEntries).forEach { entry ->
            check(entry) {
                parsers[entry.schema]?.invoke(RelayJson.json.parseToJsonElement(ConformanceSuite.read(entry)).jsonObject)
                    ?: RelayJson.json.decodeFromString(serializer(entry), ConformanceSuite.read(entry))
            }
        }
    }

    @Test
    fun everyPublishedFixtureMatchesItsExpectation() {
        assertTrue("the suite has published fixtures", ConformanceSuite.upstreamEntries.isNotEmpty())
        ConformanceSuite.upstreamEntries.forEach { entry ->
            val body = ConformanceSuite.readUpstream(entry)
            check(entry) {
                when {
                    entry.schema in requests -> strict.decodeFromJsonElement(requests.getValue(entry.schema), body)
                    // The request this app sends itself; it only ever writes it.
                    entry.schema.startsWith("schemas/auth-exchange-request.") -> Unit
                    entry.schema == "schemas/chat-stream-frame.schema.json" -> {
                        val frame = ChatStreamEvent.decode(body.getValue("event").jsonPrimitive.content, body.getValue("data").toString())
                        assertFalse("${entry.file}: $frame", frame is ChatStreamEvent.Violation)
                    }
                    else -> RelayJson.json.decodeFromJsonElement(serializer(entry), body)
                }
            }
        }
    }

    @Test
    fun everyIndexEntryIsHandledByAPlatformTest() {
        val unhandled = ConformanceSuite.entries.filterNot {
            (it.file.startsWith("fixtures/http/") && (it.schema in serializers || it.schema in parsers)) || it.file.startsWith("fixtures/sse/")
        }
        assertEquals(emptyList<ConformanceSuite.Entry>(), unhandled)
        assertEquals(emptyList<ConformanceSuite.Entry>(), ConformanceSuite.relayEntries.filterNot { it.schema in serializers || it.schema in parsers })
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
    fun aiProcessorIsOnlyEverWhatTheServerNamed() {
        fun read(file: String) = RelayJson.json.decodeFromJsonElement(
            WorkspaceCapabilities.serializer(),
            ConformanceSuite.readUpstream(ConformanceSuite.upstreamEntries.first { it.file.endsWith("/$file") }),
        )
        assertEquals(AiProcessor("Anthropic", listOf("OpenAI"), otherProviders = true), read("capabilities-ai-processor.json").aiProcessor)
        assertNull(read("capabilities-reject-unnamed-ai-processor.json").aiProcessor)
        assertNull(read("capabilities-ok.json").aiProcessor)
    }

    @Test
    fun anUnreadDailyLimitIsNotNoLimit() {
        fun limit(cap: String, known: Boolean) =
            RelayJson.json.decodeFromString(AutomationSpend.serializer(), """{"daily_cap_usd":$cap,"cap_known":$known,"budget_paused":false}""").limit
        assertEquals(DailyLimit.Unknown, limit("null", known = false))
        assertEquals(DailyLimit.None, limit("null", known = true))
        assertEquals(DailyLimit.Amount(10.0), limit("10", known = true))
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
    fun unknownStateOrReasonMakesOnlyThatGroupUnusable() {
        val answer = """{"contract_version":"2026-12-16","features":{
            "chat":{"state":"on","children":{"attachments":{"state":"beta"},"history":{"state":"on"}}},
            "work":{"state":"paused","children":{"tasks":{"state":"on"}}},
            "usage":{"state":"on","reason":"later"}},"computer_use":{"state":"maybe"}}"""
        val caps = RelayJson.json.decodeFromString(WorkspaceCapabilities.serializer(), answer)
        assertTrue(caps.isUsable(CapabilityGroup.CHAT))
        assertTrue(caps.isUsable(CapabilityGroup.CHAT, "history"))
        assertFalse(caps.isUsable(CapabilityGroup.CHAT, "attachments"))
        assertFalse(caps.isUsable(CapabilityGroup.CHAT, "not_mentioned"))
        assertFalse(caps.isUsable(CapabilityGroup.WORK))
        assertFalse("a child is not usable without its group", caps.isUsable(CapabilityGroup.WORK, "tasks"))
        assertFalse(caps.isUsable(CapabilityGroup.USAGE))
        assertFalse(caps.computerUse.isUsable)
        assertFalse("a missing group is not usable", caps.featureFlags.isUsable)
    }

    private companion object {
        const val DEFS = "\$defs"
    }
}

@Serializable
private data class SentAgent(
    val name: String,
    val emoji: String? = null,
    @SerialName("agent_description") val description: String? = null,
    @SerialName("budget_monthly_cents") val budget: Long? = null,
    @SerialName("approval_id") val approvalId: String? = null,
)

@Serializable
private data class SentTools(
    val profile: String? = null,
    @SerialName("deny_add") val denyAdd: List<String>? = null,
    @SerialName("deny_remove") val denyRemove: List<String>? = null,
    @SerialName("expected_version") val expectedVersion: String? = null,
    @SerialName("validate_only") val validateOnly: Boolean? = null,
    @SerialName("approval_id") val approvalId: String? = null,
)

@Serializable
private data class SentOversight(
    val action: String,
    val config: JsonObject? = null,
    @SerialName("expected_hash") val expectedHash: String? = null,
    @SerialName("approval_id") val approvalId: String? = null,
)
