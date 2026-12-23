package com.nextlevelbuilder.dewee.core

import kotlinx.serialization.json.JsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

/** Rules on workspaces, files, keys, tasks, timelines, search and errors. */
class RelayRulesTest {
    private fun json(text: String): JsonObject = RelayJson.json.decodeFromString(JsonObject.serializer(), text)

    @Test
    fun unknownRoleManagesNothingAndUnknownStatusIsNotOpen() {
        val owner = Workspace("w", "n", role = "owner", status = "active")
        assertTrue(owner.memberRole.canManageWorkspace && owner.isOpen)
        assertTrue(owner.copy(role = "admin").memberRole.canManageWorkspace)
        assertFalse(owner.copy(role = "member").memberRole.canManageWorkspace)
        assertEquals(WorkspaceRole.UNKNOWN, owner.copy(role = "superuser").memberRole)
        assertFalse(owner.copy(role = "superuser").memberRole.canManageWorkspace)
        listOf("suspended", "not_ready", "archived", "unknown").forEach { assertFalse(it, owner.copy(status = it).isOpen) }
        assertEquals(WorkspaceStatus.UNKNOWN, owner.copy(status = "archived").lifecycle)
    }

    @Test
    fun errorCodeDecidesBeforeTheStatus() {
        assertEquals(RelayErrorKind.UNSUPPORTED, RelayErrorKind.of(404, "client_unavailable"))
        assertEquals(RelayErrorKind.NOT_FOUND, RelayErrorKind.of(404, "not_found"))
        assertEquals(RelayErrorKind.TOO_LARGE, RelayErrorKind.of(413, "invalid_request"))
        assertEquals(RelayErrorKind.MEDIA_REFUSED, RelayErrorKind.of(415, "invalid_request"))
        assertEquals(RelayErrorKind.OUTCOME_UNKNOWN, RelayErrorKind.of(503, "decision_outcome_unknown"))
        assertEquals(RelayErrorKind.RATE_LIMITED, RelayErrorKind.of(429, "a_new_code"))
        assertEquals(RelayErrorKind.UNKNOWN, RelayErrorKind.of(500, "a_new_code"))
    }

    @Test
    fun savedFileNameCannotLeaveItsFolderOrHideItsExtension() {
        assertEquals("passwd", ChatFiles.safeFileName("../../etc/passwd"))
        assertEquals("evil.exe", ChatFiles.safeFileName("C:\\temp\\evil.exe"))
        assertEquals("reportgpj.exe", ChatFiles.safeFileName("report\u202Egpj.exe"))
        assertEquals("file", ChatFiles.safeFileName(".."))
        assertEquals("file", ChatFiles.safeFileName("\u0000\u200B"))
        assertEquals("Báo cáo.pdf", ChatFiles.safeFileName("Báo cáo.pdf"))
        val long = ChatFiles.safeFileName("a".repeat(400) + ".pdf")
        assertTrue(long.length <= ChatFiles.FILE_NAME_MAX && long.endsWith(".pdf"))
        assertFalse(ChatFiles.isFileName("a/b.txt"))
        assertFalse(ChatFiles.isFileName(" a.txt"))
        assertFalse(ChatFiles.isFileName(""))
    }

    @Test
    fun dispositionNameIsDecodedAndMadeSafe() {
        assertEquals("Báo cáo.pdf", ChatFiles.nameFromDisposition("attachment; filename=\"x.pdf\"; filename*=UTF-8''B%C3%A1o%20c%C3%A1o.pdf", "f"))
        assertEquals("x.pdf", ChatFiles.nameFromDisposition("attachment; filename=\"../x.pdf\"", "f"))
        assertEquals("f.txt", ChatFiles.nameFromDisposition(null, "f.txt"))
        assertEquals("f.txt", ChatFiles.nameFromDisposition("attachment; filename*=UTF-8''%FF", "f.txt"))
    }

    @Test
    fun openedTypeStaysInert() {
        assertEquals("application/octet-stream", ChatFiles.safeContentType("text/html"))
        assertEquals("application/octet-stream", ChatFiles.safeContentType("image/svg+xml"))
        assertEquals("application/octet-stream", ChatFiles.safeContentType(null))
        assertEquals("application/pdf", ChatFiles.safeContentType("Application/PDF; x=1"))
        assertEquals("text/plain; charset=utf-8", ChatFiles.safeContentType("text/plain"))
    }

    @Test
    fun onlyAPlainDeliveredPathOpens() {
        assertTrue(ChatFiles.isFilePath("/v1/files/reports/week.pdf"))
        listOf(
            "/v1/files/", "/etc/passwd", "https://x.invalid/v1/files/a", "/v1/files/../a", "/v1/files/%2e%2e/a",
            "/v1/files/a%2Fb", "/v1/files/a?ft=x", "/v1/files/a#b", "/v1/files//a", "/v1/files/a%zz",
        ).forEach { assertFalse(it, ChatFiles.isFilePath(it)) }
        assertEquals("/v1/files/a%20b.pdf", ChatFiles.deliveredPath("/v1/files/a b.pdf?ft=secret.token"))
        assertEquals("see /v1/files/a.pdf now", ChatFiles.withoutFileTokens("see /v1/files/a.pdf?ft=secret.token now"))
    }

    @Test
    fun uploadBoundsIncludeTheLimitAndRefuseAnEmptyFile() {
        assertFalse(ChatFiles.isUploadSize(0))
        assertTrue(ChatFiles.isUploadSize(ChatFiles.MAX_UPLOAD_BYTES))
        assertFalse(ChatFiles.isUploadSize(ChatFiles.MAX_UPLOAD_BYTES + 1))
    }

    @Test
    fun sessionKeyBecomesOneEncodedSegment() {
        assertEquals("agent%3Aassistant%3Aapp%3Aa1", SessionKeys.pathSegment("agent:assistant:app:a1"))
        assertEquals("a%2520b", SessionKeys.pathSegment("a%20b"))
        listOf("", ".", "..", "a/b", "a\\b", "a\nb", "a%b", "\uD800").forEach { assertFalse(SessionKeys.isValid(it)) }
        assertThrows(IllegalArgumentException::class.java) { SessionKeys.pathSegment("../x") }
    }

    @Test
    fun displayStateWinsOverStatusAndUnknownIsNeverStoppable() {
        assertEquals(NativeTaskState.NEEDS_HUMAN, NativeTaskState.of("needs_human", "running"))
        assertEquals(NativeTaskState.STOPPED, NativeTaskState.of("a_new_state", "cancelled"))
        assertEquals(NativeTaskState.UNKNOWN, NativeTaskState.of("unknown", "running"))
        assertEquals(NativeTaskState.UNKNOWN, NativeTaskState.of(null, "paused"))
        assertFalse(NativeTaskState.UNKNOWN.canStop || NativeTaskState.UNKNOWN.isFinished)
        assertFalse(NativeTaskState.OUTCOME_UNKNOWN.canStop)
        assertTrue(NativeTaskState.RUNNING.canStop)
        assertFalse(TeamTaskStatus.UNKNOWN.canReview)
    }

    @Test
    fun rowIdNeverNamesAnotherRoute() {
        listOf("apr_1", "00000000-0000-4000-8000-000000000011", "a.b:c", "a".repeat(119)).forEach { assertTrue(it, WorkIds.isRowId(it)) }
        listOf("", ".", "..", "a/b", "a b", "a?b", "a%2Fb", "a\n", "é", "a".repeat(120)).forEach { assertFalse(it, WorkIds.isRowId(it)) }
    }

    @Test
    fun taskNamesItsChatAndRunOnlyWhenTheServerDoes() {
        fun task(more: String) = RelayJson.json.decodeFromString(
            NativeTask.serializer(),
            """{"id":"t","subject":"T","status":"running","progress_percent":0,"created_at":"","updated_at":""$more}""",
        )
        assertNull(task("").sessionKey)
        assertNull(task("").runId)
        assertEquals("s" to "r", task(""","session_key":"s","run_id":"r"""").let { it.sessionKey to it.runId })
    }

    @Test
    fun teamTaskPageSaysWhetherThereIsMoreOnlyWhenTheServerDid() {
        fun page(text: String) = RelayJson.json.decodeFromString(TeamTaskList.serializer(), text).hasMore
        assertEquals(true, page("""{"tasks":[],"has_more":true}"""))
        assertNull(page("""{"tasks":[]}"""))
    }

    private fun item(seq: Long, type: String, status: String? = null, tool: String? = null) =
        RunTimelineItem("i$seq", seq, type, "t$seq", status = status, toolName = tool)

    @Test
    fun timelineClosesTheEarliestOpenCallOfTheTool() {
        val view = RunView.of(
            listOf(
                item(4, "tool.result", "failed", "search"),
                item(1, "run.status", "started"),
                item(2, "tool.call", "started", "search"),
                item(3, "tool.call", "started", "search"),
            ),
            hasMore = false,
        )
        assertEquals(listOf(RunStepState.FAILED, RunStepState.CURRENT), view.steps.map { it.state })
        assertEquals(RunState.RUNNING, view.run)
    }

    @Test
    fun endOfTheRunClosesOpenStepsAndAnUnreadRestMakesThemUnknown() {
        val call = listOf(item(1, "run.status", "running"), item(2, "tool.call", "started", "search"))
        val ended = RunView.of(call + item(3, "run.status", "cancelled"), hasMore = true)
        assertEquals(RunState.CANCELLED, ended.run)
        assertEquals(RunStepState.STOPPED, ended.steps.single().state)
        assertTrue(ended.steps.single().closedByRun)
        val partial = RunView.of(call, hasMore = true)
        assertEquals(RunState.UNKNOWN, partial.run)
        assertEquals(RunStepState.UNKNOWN, partial.steps.single().state)
    }

    @Test
    fun searchQueryIsBoundedAndACursorBelongsToOneScope() {
        assertNull(WorkspaceSearchQuery.of(" a "))
        assertNull(WorkspaceSearchQuery.of("a".repeat(201)))
        assertEquals("tuần", WorkspaceSearchQuery.of(" tua\u0302\u0300n ")?.q)
        assertEquals(
            listOf(SearchScope.KNOWLEDGE, SearchScope.AGENTS),
            WorkspaceSearchQuery.of("tuan", setOf(SearchScope.AGENTS, SearchScope.KNOWLEDGE))?.scopes,
        )
        assertThrows(IllegalArgumentException::class.java) { WorkspaceSearchQuery("tuan", cursor = "c") }
    }

    @Test
    fun searchShowsNoHitsOfASectionThatDidNotAnswer() {
        val hit = SearchHit(TASK_ID, "task", listOf(SearchSegment("Bá\u202Eo", true)), "t")
        val sections = listOf(
            SearchSection(SearchScope.UNKNOWN, SearchSectionStatus.OK, 1, false, listOf(hit)),
            SearchSection(SearchScope.TASKS, SearchSectionStatus.FORBIDDEN, 7, false, listOf(hit)),
            SearchSection(SearchScope.AGENTS, SearchSectionStatus.OK, 1, false, listOf(hit)),
        )
        val shown = WorkspaceSearchResults(sections).shown()
        assertEquals(listOf(SearchScope.TASKS, SearchScope.AGENTS), shown.map { it.scope })
        assertEquals(0L, shown[0].total)
        assertTrue(shown[0].results.isEmpty())
        assertEquals("Báo", shown[1].results.single().title.single().text)
        assertEquals(SearchTarget.Task(TASK_ID), hit.target)
        listOf("task", "knowledge_document", "team_task").forEach { kind ->
            assertNull(kind, hit.copy(id = "h", kind = kind, open = mapOf("team_id" to TASK_ID)).target)
        }
        assertNull(hit.copy(kind = "invoice").target)
        assertNull(hit.copy(kind = "team_task", open = mapOf("team_id" to "../x")).target)
    }

    @Test
    fun accountDeletionWaitsForEveryKnownOutcome() {
        val overview = RelayJson.json.decodeFromString(
            AccountDeletionOverview.serializer(),
            ConformanceSuite.read("fixtures/http/account-deletion-ok.json"),
        )
        assertTrue(overview.canSubmit)
        val unknown = RelayJson.json.decodeFromString(
            AccountDeletionOverview.serializer(),
            ConformanceSuite.read("fixtures/http/account-deletion-unknown-outcome.json"),
        )
        assertFalse(unknown.canSubmit)
        assertFalse(overview.copy(blocked = true).canSubmit)
        val submit = AccountDeletionSubmit(code = "123456")
        assertFalse(submit.toString().contains("123456"))
        assertThrows(IllegalArgumentException::class.java) { AccountDeletionSubmit(code = "1", password = "p") }
    }

    @Test
    fun killedOrUnexplainedFeatureCannotBeChanged() {
        val flag = RelayJson.json.decodeFromString(
            WorkspaceFeatureFlags.serializer(),
            ConformanceSuite.read("fixtures/http/feature-flags-ok.json"),
        ).flags.first().copy(killed = false, source = FeatureFlagSource.SYSTEM)
        assertTrue(flag.canChange(ignoreOverrides = false))
        assertFalse(flag.canChange(ignoreOverrides = true))
        assertFalse(flag.copy(killed = true).canChange(ignoreOverrides = false))
        assertFalse(flag.copy(source = FeatureFlagSource.UNKNOWN).canChange(ignoreOverrides = false))
    }

    @Test
    fun untypedRowsAreReadOneByOneAndTheUnreadableOnesCounted() {
        val list = ConnectorList.parse(
            json(
                """{"connectors":[
                {"id":"mcp_00000000-0000-4000-8000-000000000001","kind":"mcp","name":"Lịch","transport":"http","enabled":true,"status":"ok"},
                {"id":"x"}],"truncated":true}""",
            ),
        )
        assertEquals("Lịch", list.connectors.rows.single().name)
        assertEquals(1, list.connectors.unreadable)
        assertTrue(list.truncated)
        assertThrows(IllegalArgumentException::class.java) { ConnectorList.parse(json("{}")) }

        val page = ActivityPage.parse(
            json(
                """{"rows":[{"at":"t","action":"a","outcome":"later","target":{"type":"agent"},"trace_ref":"../x"}],
                "next_cursor":null,"unavailable_sources":[{"source":"traces"},""]}""",
            ),
        )
        assertEquals(ActivityOutcome.UNKNOWN, page.rows.rows.single().outcome)
        assertNull(page.rows.rows.single().traceId)
        assertNull(page.nextCursor)
        assertEquals(listOf("traces"), page.unavailableSources)
    }

    @Test
    fun idempotencyKeyIsPrintableAndFresh() {
        assertThrows(IllegalArgumentException::class.java) { IdempotencyKey("a b") }
        assertThrows(IllegalArgumentException::class.java) { IdempotencyKey("") }
        assertTrue(IdempotencyKey.create() != IdempotencyKey.create())
    }

    private companion object {
        const val TASK_ID = "00000000-0000-4000-8000-000000000071"
    }
}
