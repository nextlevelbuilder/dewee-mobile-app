package com.nextlevelbuilder.dewee.network

import com.nextlevelbuilder.dewee.core.AccountDeletionSubmit
import com.nextlevelbuilder.dewee.core.ApprovalDecisionBody
import com.nextlevelbuilder.dewee.core.ApprovalScope
import com.nextlevelbuilder.dewee.core.ApprovalStatus
import com.nextlevelbuilder.dewee.core.DecisionOutcome
import com.nextlevelbuilder.dewee.core.DecisionOutcomes
import com.nextlevelbuilder.dewee.core.IdempotencyKey
import com.nextlevelbuilder.dewee.core.InteractionDecision
import com.nextlevelbuilder.dewee.core.InteractionResolveBody
import com.nextlevelbuilder.dewee.core.InteractionState
import com.nextlevelbuilder.dewee.core.KnowledgeQuery
import com.nextlevelbuilder.dewee.core.NativeTaskFilter
import com.nextlevelbuilder.dewee.core.RelayErrorKind
import com.nextlevelbuilder.dewee.core.RelayJson
import com.nextlevelbuilder.dewee.core.TeamTaskStatus
import com.nextlevelbuilder.dewee.core.UsageGroupBy
import com.nextlevelbuilder.dewee.core.WorkspaceSearchQuery
import java.net.SocketTimeoutException
import java.net.UnknownHostException
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonArray
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class WorkspaceRoutesTest {
    private val relay = FakeRelay()
    private val client = RelayClient(relay.transport(), StaticTokens("dfa_SYNTHETIC_a"))
    private val key = IdempotencyKey("synthetic-key-1")
    private val approve = ApprovalDecisionBody(commandHash = "sha256:1")

    private fun fixture(name: String) = FakeRelay.Answer.Body(200, FakeRelay.fixture("fixtures/http/$name.json"))

    private fun conflict(name: String) = FakeRelay.Answer.Body(409, FakeRelay.fixture("fixtures/http/$name.json"))

    private fun sentKeys() = relay.requests.map { it.request.header("Idempotency-Key") }

    private suspend fun errorOf(call: suspend () -> Unit): Throwable? = runCatching { call() }.exceptionOrNull()

    @Test
    fun automationWritesCarryTheirKeyAndOnlyPauseCarriesAReason() = runBlocking {
        val paused = FakeRelay.Answer.Body(200, AUTOMATION)
        relay.on("workspaces/ws_1/automation/status", paused)
        relay.on("workspaces/ws_1/automation/pause-all", paused, paused)
        relay.on("workspaces/ws_1/automation/resume", paused)
        client.automationStatus("ws_1")
        client.pauseAllAutomations("ws_1", key)
        client.pauseAllAutomations("ws_1", key, reason = " Weekend ")
        client.resumeAutomations("ws_1", key)
        assertEquals(listOf("GET", "POST", "POST", "POST"), relay.requests.map { it.request.method })
        assertEquals(listOf(null, "{}", """{"reason":"Weekend"}""", "{}"), relay.requests.map { it.body })
        assertEquals(listOf(null, "synthetic-key-1", "synthetic-key-1", "synthetic-key-1"), sentKeys())
    }

    @Test
    fun approvalReadsNameTheirScopeAndSendNoKey() = runBlocking {
        relay.on("workspaces/ws_1/approvals", fixture("approvals-ok"))
        relay.on("workspaces/ws_1/approvals/apr_1", fixture("approval-approve-ok"))
        client.approvals("ws_1", ApprovalScope.WORKSPACE, ApprovalStatus.PENDING, limit = 20, offset = 40)
        client.approval("ws_1", "apr_1", ApprovalScope.MINE)
        assertEquals("scope=workspace&status=pending&limit=20&offset=40", relay.requests[0].request.url.query)
        assertEquals("scope=mine", relay.requests[1].request.url.query)
        assertEquals(listOf(null, null), sentKeys())
    }

    @Test
    fun approveSendsTheHashAndKeyAndADenialNeedsAReason() = runBlocking {
        relay.on("workspaces/ws_1/approvals/apr_1/approve", fixture("approval-approve-ok"))
        val answer = client.approve("ws_1", "apr_1", approve, key)
        assertEquals(DecisionOutcome.Resolved, DecisionOutcomes.ofApproval(approved = true, answer = answer))
        assertEquals("""{"command_hash":"sha256:1"}""", relay.requests.single().body)
        assertEquals(listOf<String?>("synthetic-key-1"), sentKeys())
        assertTrue(errorOf { client.deny("ws_1", "apr_1", approve, key) } is IllegalArgumentException)
        assertEquals("nothing more was sent", 1, relay.requests.size)
    }

    @Test
    fun approvalConflictCarriesTheLiveApprovalAndTheRequestId() = runBlocking {
        relay.on("workspaces/ws_1/approvals/apr_1/approve", conflict("approval-conflict-already-decided"))
        val error = errorOf { client.approve("ws_1", "apr_1", approve, key) } as RelayError.ApprovalConflict
        assertEquals(ApprovalStatus.DENIED, error.approval.status)
        assertEquals("already_decided", error.reason)
        assertEquals(RelayErrorKind.CONFLICT, error.kind)
        assertEquals(DecisionOutcome.ResolvedElsewhere, error.toDecisionOutcome())
        assertEquals(relay.requests.single().request.header(RequestTracingInterceptor.REQUEST_ID), error.requestId)
    }

    @Test
    fun conflictWithoutALiveApprovalStaysAPlainError() = runBlocking {
        relay.on("workspaces/ws_1/approvals/apr_1/approve", conflict("approval-conflict-reject-missing-approval"))
        val error = errorOf { client.approve("ws_1", "apr_1", approve, key) }
        assertEquals(RelayError.Server::class, error!!::class)
        assertEquals(409, (error as RelayError.Server).status)
    }

    @Test
    fun interactionConflictCarriesTheLiveCase() = runBlocking {
        val id = "00000000-0000-4000-8000-000000000011"
        relay.on("workspaces/ws_1/interactions/$id/resolve", conflict("interaction-conflict-already-decided"))
        val body = InteractionResolveBody(InteractionDecision.DENY, "sha256:2")
        val error = errorOf { client.resolveInteraction("ws_1", id, body, key) } as RelayError.InteractionConflict
        assertEquals(InteractionState.DENIED, error.case.state)
        assertEquals("""{"decision":"deny","expected_action_hash":"sha256:2"}""", relay.requests.single().body)
        assertEquals(listOf<String?>("synthetic-key-1"), sentKeys())
    }

    @Test
    fun interactionCursorGoesBackUnchanged() = runBlocking {
        relay.on("workspaces/ws_1/interactions", fixture("interactions-ok"))
        client.interactions("ws_1", state = InteractionState.PENDING, cursor = "c1.a+b/=")
        val url = relay.requests.single().request.url
        assertEquals("c1.a+b/=", url.queryParameter("cursor"))
        assertEquals("pending", url.queryParameter("state"))
        assertTrue(errorOf { client.interactions("ws_1", cursor = "x".repeat(513)) } is IllegalArgumentException)
    }

    @Test
    fun refreshedDecisionKeepsItsKeyAndRequestId() = runBlocking {
        relay.on(
            "workspaces/ws_1/approvals/apr_1/approve",
            FakeRelay.Answer.Body(401, """{"error":{"code":"token_expired","message":"expired"}}"""),
            fixture("approval-approve-ok"),
        )
        val tokens = StaticTokens("dfa_SYNTHETIC_old", fresh = "dfa_SYNTHETIC_new")
        RelayClient(relay.transport(), tokens).approve("ws_1", "apr_1", approve, key)
        assertEquals(1, tokens.refreshes)
        assertEquals(listOf<String?>("synthetic-key-1", "synthetic-key-1"), sentKeys())
        assertEquals(1, relay.requests.map { it.request.header(RequestTracingInterceptor.REQUEST_ID) }.distinct().size)
        assertEquals(relay.requests[0].body, relay.requests[1].body)
    }

    @Test
    fun signOutDuringADecisionSendsNothingMore() = runBlocking {
        relay.on(
            "workspaces/ws_1/approvals/apr_1/approve",
            FakeRelay.Answer.Body(401, """{"error":{"code":"token_revoked","message":"revoked"}}"""),
        )
        val error = errorOf { client.approve("ws_1", "apr_1", approve, key) }
        assertTrue("got $error", error is RelayError.SignedOut)
        assertEquals(1, relay.requests.size)
        assertEquals(DecisionOutcome.SignedOut, (error as RelayError).toDecisionOutcome())
        val signedOut = RelayClient(relay.transport(), StaticTokens(null))
        assertTrue(errorOf { signedOut.approve("ws_1", "apr_1", approve, key) } is RelayError.SignedOut)
        assertEquals(1, relay.requests.size)
    }

    @Test
    fun lostAnswerToADecisionIsUnknownAndIsNotRepeated() = runBlocking {
        relay.on(
            "workspaces/ws_1/approvals/apr_1/approve",
            FakeRelay.Answer.Fail(SocketTimeoutException("read timed out")),
            FakeRelay.Answer.Fail(UnknownHostException("synthetic")),
            FakeRelay.Answer.Body(200, "<html>"),
        )
        suspend fun outcome() = (errorOf { client.approve("ws_1", "apr_1", approve, key) } as RelayError).toDecisionOutcome()
        assertEquals(DecisionOutcome.Unknown, outcome())
        assertEquals(1, relay.requests.size)
        assertEquals(DecisionOutcome.NotSent, outcome())
        assertEquals("an unreadable 200 confirms nothing", DecisionOutcome.Unknown, outcome())
    }

    @Test
    fun tasksAreReadAsTheMembersOwnAndStopSendsTheKey() = runBlocking {
        val id = "00000000-0000-4000-8000-000000000021"
        relay.on("workspaces/ws_1/tasks", fixture("tasks-ok"))
        relay.on("workspaces/ws_1/tasks/$id/stop", fixture("task-stop-ok"))
        client.tasks("ws_1", NativeTaskFilter.RUNNING)
        assertEquals("mine=true&status=running&limit=50&offset=0", relay.requests[0].request.url.query)
        assertEquals(DecisionOutcome.Resolved, DecisionOutcomes.ofStop(client.stopTask("ws_1", id, key)))
        assertEquals("{}", relay.requests[1].body)
        assertEquals(listOf(null, "synthetic-key-1"), sentKeys())
        assertTrue(errorOf { client.stopTask("ws_1", "../teams", key) } is IllegalArgumentException)
    }

    @Test
    fun reviewConflictCarriesTheLiveTaskWhenTheServerSentOne() = runBlocking {
        val team = "00000000-0000-4000-8000-000000000031"
        val task = "00000000-0000-4000-8000-000000000041"
        val base = "workspaces/ws_1/teams/$team/tasks/$task"
        relay.on("$base/approve", conflict("team-task-conflict-closed"), conflict("team-task-conflict-without-task"))
        relay.on("$base/reject", conflict("team-task-conflict-closed"))
        val error = errorOf { client.approveTeamTask("ws_1", team, task, key) } as RelayError.ReviewConflict
        assertEquals(TeamTaskStatus.COMPLETED, error.task.status)
        val plain = errorOf { client.approveTeamTask("ws_1", team, task, key) } as RelayError.Server
        assertFalse(plain is RelayError.ReviewConflict)
        assertEquals("retry_budget_exhausted", plain.reason)
        errorOf { client.rejectTeamTask("ws_1", team, task, " Thiếu số liệu ", key) }
        assertEquals("""{"reason":"Thiếu số liệu"}""", relay.requests[2].body)
    }

    @Test
    fun timelineAndTeamsAreRead() = runBlocking {
        relay.on("workspaces/ws_1/runs/run_1/timeline", fixture("run-timeline-ok"))
        relay.on("workspaces/ws_1/teams", fixture("teams-ok"))
        assertTrue(client.runTimeline("ws_1", "run_1").items.isNotEmpty())
        assertTrue(client.teams("ws_1").teams.isNotEmpty())
        assertTrue(errorOf { client.runTimeline("ws_1", "..") } is IllegalArgumentException)
    }

    @Test
    fun accountDeletionSendsOneProofAndNoKey() = runBlocking {
        relay.on("account/deletion", fixture("account-deletion-ok"), fixture("account-deletion-submitted"))
        relay.on("account/deletion/code", fixture("account-deletion-code-sent"))
        relay.on("account/deletion/cancel", fixture("account-deletion-cancelled"))
        client.accountDeletion()
        client.sendAccountDeletionCode()
        client.submitAccountDeletion(AccountDeletionSubmit(code = "123456", confirmWorkspaceIds = listOf("ws_1")))
        client.cancelAccountDeletion()
        assertEquals(listOf("GET", "POST", "POST", "POST"), relay.requests.map { it.request.method })
        assertEquals("""{"code":"123456","confirm_workspace_ids":["ws_1"]}""", relay.requests[2].body)
        assertEquals(listOf(null, null, null, null), sentKeys())
    }

    @Test
    fun clearingAFeatureSendsAnExplicitNull() = runBlocking {
        val flag = """{"id":"f_1","group":"g","scope":"workspace","description":"d","risk_note":"","effective":true,"override":null,
            "source":"system","killed":false,"system_effective":true,"capped_by_system":false,"parents":[],"blocked_by":[]}"""
        val answer = FakeRelay.Answer.Body(200, """{"flag":$flag,"ignore_overrides":false}""")
        relay.on("workspaces/ws_1/feature-flags/f_1", answer, answer)
        assertNull(client.setFeatureFlag("ws_1", "f_1", null).flag.override)
        client.setFeatureFlag("ws_1", "f_1", false)
        assertEquals(listOf<String?>("""{"enabled":null}""", """{"enabled":false}"""), relay.requests.map { it.body })
        assertEquals("PUT", relay.requests[0].request.method)
        assertTrue(errorOf { client.setFeatureFlag("ws_1", "../x", true) } is IllegalArgumentException)
    }

    @Test
    fun revokesSendTheKeyAndReadTheConfirmedState() = runBlocking {
        val id = "00000000-0000-4000-8000-000000000081"
        relay.on("workspaces/ws_1/devices/$id/revoke", fixture("device-revoke-ok"))
        relay.on("workspaces/ws_1/devices/grants/$id/revoke", fixture("device-grant-revoke-ok"))
        assertEquals(DecisionOutcome.Resolved, DecisionOutcomes.ofDeviceRevoke(client.revokeDevice("ws_1", id, key)))
        assertEquals(DecisionOutcome.Resolved, DecisionOutcomes.ofGrantRevoke(client.revokeDeviceGrant("ws_1", id, key)))
        assertEquals(listOf<String?>("synthetic-key-1", "synthetic-key-1"), sentKeys())
    }

    @Test
    fun workspaceReadsUseTheirOwnRoutes() = runBlocking {
        relay.on("workspaces/ws_1/agents", fixture("agents-ok"))
        relay.on("workspaces/ws_1/usage", fixture("usage-ok"))
        relay.on("workspaces/ws_1/usage/caps", fixture("usage-caps-ok"))
        relay.on("workspaces/ws_1/usage/quota", fixture("usage-quota-ok"))
        relay.on("workspaces/ws_1/search", fixture("search-ok"))
        relay.on("workspaces/ws_1/devices", fixture("devices-ok"))
        relay.on("workspaces/ws_1/devices/grants", fixture("device-grants-ok"))
        relay.on("workspaces/ws_1/feature-flags", fixture("feature-flags-ok"))
        relay.on("workspaces/ws_1/connectors", FakeRelay.Answer.Body(200, """{"connectors":[]}"""), FakeRelay.Answer.Body(200, "{}"))
        relay.on("workspaces/ws_1/activity", FakeRelay.Answer.Body(200, """{"rows":[],"next_cursor":"n"}"""))
        relay.on("workspaces/ws_1/knowledge/documents", FakeRelay.Answer.Body(200, """{"documents":[],"next_cursor":null}"""))

        client.agents("ws_1")
        client.usage("ws_1", groupBy = UsageGroupBy.AGENT)
        client.usageCaps("ws_1")
        client.usageQuota("ws_1")
        client.search("ws_1", requireNotNull(WorkspaceSearchQuery.of("tuần", limit = 5)))
        client.devices("ws_1")
        client.deviceGrants("ws_1")
        client.featureFlags("ws_1")
        client.connectors("ws_1")
        assertEquals("n", client.activity("ws_1").nextCursor)
        client.knowledgeDocuments("ws_1")

        assertEquals("group_by=agent", relay.requests[1].request.url.query)
        assertNull(relay.requests[2].request.url.query)
        assertEquals("""{"q":"tuần","scopes":["knowledge","tasks","team_tasks","agents"],"limit":5}""", relay.requests[4].body)
        assertTrue("a list without its rows is unreadable", errorOf { client.connectors("ws_1") } is RelayError.Malformed)
    }

    @Test
    fun singleItemsAreReadFromTheirOwnPaths() = runBlocking {
        val id = "00000000-0000-4000-8000-000000000031"
        val task = "00000000-0000-4000-8000-000000000041"
        fun first(name: String, list: String) = (RelayJson.json.parseToJsonElement(FakeRelay.fixture("fixtures/http/$name.json")) as JsonObject)
            .getValue(list).jsonArray.first()
        fun ok(text: String) = FakeRelay.Answer.Body(200, text)
        val document = """{"id":"$id","path":"notes/tuan-51.md","content":"Xin"}"""
        relay.on("workspaces/ws_1/interactions/$id", fixture("interaction-resolve-ok"))
        relay.on("workspaces/ws_1/tasks/$id", fixture("task-stop-ok"))
        relay.on("workspaces/ws_1/teams/$id/tasks", fixture("team-tasks-ok"))
        relay.on("workspaces/ws_1/teams/$id/tasks/$task", ok("""{"task":${first("team-tasks-ok", "tasks")}}"""))
        relay.on("workspaces/ws_1/knowledge/documents/$id", ok("""{"document":$document}"""))
        relay.on("workspaces/ws_1/knowledge/entities", ok("""{"entities":[{"id":"e_1","name":"Kho"}]}"""))
        relay.on("workspaces/ws_1/knowledge/search", ok("""{"results":[{"document":$document,"score":0.5}]}"""))
        relay.on(
            "workspaces/ws_1/traces/$id",
            ok(
                """{"trace":{"id":"$id","tokens":{"input":3},"spans":[{"id":"s_1"},
                {"id":"s_2","type":"tool","name":"search","status":"a_new_status","started_at":"2026-12-19T00:00:00Z","duration_ms":12}]}}""",
            ),
        )

        assertTrue(client.interaction("ws_1", id).id.isNotEmpty())
        assertTrue(client.task("ws_1", id).id.isNotEmpty())
        assertTrue(client.teamTasks("ws_1", id).tasks.isNotEmpty())
        assertTrue(client.teamTask("ws_1", id, task).id.isNotEmpty())
        assertEquals("tuan-51.md", client.knowledgeDocument("ws_1", id).displayTitle)
        assertEquals("Kho", client.knowledgeEntities("ws_1", "kho").entities.single().name)
        val query = requireNotNull(KnowledgeQuery.of(" tuần "))
        assertEquals(0.5, client.knowledgeSearch("ws_1", query).results.single().score, 0.0)
        assertEquals("""{"query":"tuần"}""", relay.requests.last().body)
        val trace = client.trace("ws_1", id)
        assertEquals("s_2", trace.spans.rows.single().id)
        assertEquals(1, trace.spans.unreadable)
        assertEquals(3L, trace.inputTokens)
        assertNull("a count the server left out is not zero", trace.outputTokens)
        assertTrue(sentKeys().all { it == null })
    }

    private companion object {
        const val AUTOMATION = """{"active":false,"paused_at":null,"partial_failure":false,"can_manage":true,"coverage":[],""" +
            """"totals":{"paused":0,"failed":0,"restored":0,"skipped_modified":0,"restore_failed":0},"categories":{}}"""
    }
}
