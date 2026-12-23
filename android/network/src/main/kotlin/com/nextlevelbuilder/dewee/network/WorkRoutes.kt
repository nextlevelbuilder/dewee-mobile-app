package com.nextlevelbuilder.dewee.network

import com.nextlevelbuilder.dewee.core.ErrorEnvelope
import com.nextlevelbuilder.dewee.core.IdempotencyKey
import com.nextlevelbuilder.dewee.core.NativeTask
import com.nextlevelbuilder.dewee.core.NativeTaskEnvelope
import com.nextlevelbuilder.dewee.core.NativeTaskFilter
import com.nextlevelbuilder.dewee.core.NativeTaskList
import com.nextlevelbuilder.dewee.core.RelayJson
import com.nextlevelbuilder.dewee.core.RunTimeline
import com.nextlevelbuilder.dewee.core.TeamList
import com.nextlevelbuilder.dewee.core.TeamReviews
import com.nextlevelbuilder.dewee.core.TeamTask
import com.nextlevelbuilder.dewee.core.TeamTaskEnvelope
import com.nextlevelbuilder.dewee.core.TeamTaskFilter
import com.nextlevelbuilder.dewee.core.TeamTaskList
import com.nextlevelbuilder.dewee.core.WorkIds
import kotlinx.serialization.Serializable
import okhttp3.HttpUrl
import okhttp3.RequestBody

/**
 * Background tasks, run timelines and team work. A stop or a review takes the key of the person's
 * one confirmation; a retry passes the same key.
 */
interface WorkRelay {
    /** The member's own background tasks; the relay serves nobody else's. */
    suspend fun tasks(workspaceId: String, status: NativeTaskFilter? = null, limit: Int = 50, offset: Int = 0): NativeTaskList

    suspend fun task(workspaceId: String, taskId: String): NativeTask

    /**
     * Asks the server to stop a task. `runtime_unavailable` means it has not stopped yet, or that
     * nobody knows: send it again with the same key, or read the task.
     */
    suspend fun stopTask(workspaceId: String, taskId: String, key: IdempotencyKey): NativeTask

    suspend fun runTimeline(workspaceId: String, runId: String, limit: Int = 200, offset: Int = 0): RunTimeline

    suspend fun teams(workspaceId: String, limit: Int = 100, offset: Int = 0): TeamList

    suspend fun teamTasks(
        workspaceId: String,
        teamId: String,
        filter: TeamTaskFilter = TeamTaskFilter.ACTIVE,
        limit: Int = 50,
        offset: Int = 0,
    ): TeamTaskList

    suspend fun teamTask(workspaceId: String, teamId: String, taskId: String): TeamTask

    /** Throws [RelayError.ReviewConflict] with the live task when it no longer waits for a review. */
    suspend fun approveTeamTask(workspaceId: String, teamId: String, taskId: String, key: IdempotencyKey): TeamTask

    suspend fun rejectTeamTask(
        workspaceId: String,
        teamId: String,
        taskId: String,
        reason: String?,
        key: IdempotencyKey,
    ): TeamTask
}

@Serializable
private data class TeamRejectBody(val reason: String? = null)

internal class WorkRoutes(private val calls: MemberCalls) : WorkRelay {
    override suspend fun tasks(workspaceId: String, status: NativeTaskFilter?, limit: Int, offset: Int): NativeTaskList {
        requirePage(limit, offset)
        val url = calls.workspaceUrl(workspaceId, "tasks")
            .with("mine" to true, "status" to status?.wire, "limit" to limit, "offset" to offset)
        return calls.get(url, NativeTaskList.serializer())
    }

    override suspend fun task(workspaceId: String, taskId: String): NativeTask =
        calls.get(calls.workspaceUrl(workspaceId, "tasks", uuid(taskId)), NativeTaskEnvelope.serializer()).task

    override suspend fun stopTask(workspaceId: String, taskId: String, key: IdempotencyKey): NativeTask = calls.post(
        calls.workspaceUrl(workspaceId, "tasks", uuid(taskId), "stop"),
        emptyJsonBody(),
        NativeTaskEnvelope.serializer(),
        key,
    ).task

    override suspend fun runTimeline(workspaceId: String, runId: String, limit: Int, offset: Int): RunTimeline {
        require(WorkIds.isRunId(runId) && runId != "." && runId != "..") { "run id is malformed" }
        require(limit in 1..499 && offset in 0..100_000) { "page is out of range" }
        val url = calls.workspaceUrl(workspaceId, "runs", runId, "timeline").with("limit" to limit, "offset" to offset)
        return calls.get(url, RunTimeline.serializer())
    }

    override suspend fun teams(workspaceId: String, limit: Int, offset: Int): TeamList {
        requirePage(limit, offset)
        return calls.get(calls.workspaceUrl(workspaceId, "teams").with("limit" to limit, "offset" to offset), TeamList.serializer())
    }

    override suspend fun teamTasks(
        workspaceId: String,
        teamId: String,
        filter: TeamTaskFilter,
        limit: Int,
        offset: Int,
    ): TeamTaskList {
        requirePage(limit, offset)
        val url = calls.workspaceUrl(workspaceId, "teams", uuid(teamId), "tasks")
            .with("filter" to filter.wire, "limit" to limit, "offset" to offset)
        return calls.get(url, TeamTaskList.serializer())
    }

    override suspend fun teamTask(workspaceId: String, teamId: String, taskId: String): TeamTask =
        calls.get(teamTaskUrl(workspaceId, teamId, taskId), TeamTaskEnvelope.serializer()).task

    override suspend fun approveTeamTask(workspaceId: String, teamId: String, taskId: String, key: IdempotencyKey): TeamTask =
        review(teamTaskUrl(workspaceId, teamId, taskId, "approve"), emptyJsonBody(), key)

    override suspend fun rejectTeamTask(
        workspaceId: String,
        teamId: String,
        taskId: String,
        reason: String?,
        key: IdempotencyKey,
    ): TeamTask {
        val text = reason?.trim()?.ifEmpty { null }
        require(text == null || TeamReviews.isReason(text)) { "reason is malformed" }
        val body = jsonBody(TeamRejectBody.serializer(), TeamRejectBody(text))
        return review(teamTaskUrl(workspaceId, teamId, taskId, "reject"), body, key)
    }

    private suspend fun review(url: HttpUrl, body: RequestBody, key: IdempotencyKey): TeamTask = calls.post(
        url,
        body,
        TeamTaskEnvelope.serializer(),
        key,
        conflict = { text, requestId ->
            val error = RelayJson.json.decodeFromString(ErrorEnvelope.serializer(), text).error
            TeamReviews.closedTask(error)?.let { RelayError.ReviewConflict(error, requestId, it) }
        },
    ).task

    private fun teamTaskUrl(workspaceId: String, teamId: String, taskId: String, vararg action: String): HttpUrl =
        calls.workspaceUrl(workspaceId, "teams", uuid(teamId), "tasks", uuid(taskId), *action)

    private fun requirePage(limit: Int, offset: Int) =
        require(limit in 1..100 && offset in 0..10_000) { "page is out of range" }
}

internal fun uuid(id: String): String {
    require(WorkIds.isUuid(id)) { "id is malformed" }
    return id
}
