package com.nextlevelbuilder.dewee.work

import com.nextlevelbuilder.dewee.core.Approval
import com.nextlevelbuilder.dewee.core.ApprovalDecisionBody
import com.nextlevelbuilder.dewee.core.ApprovalList
import com.nextlevelbuilder.dewee.core.ApprovalScope
import com.nextlevelbuilder.dewee.core.IdempotencyKey
import com.nextlevelbuilder.dewee.core.InteractionCase
import com.nextlevelbuilder.dewee.core.InteractionList
import com.nextlevelbuilder.dewee.core.InteractionResolveBody
import com.nextlevelbuilder.dewee.core.NativeTask
import com.nextlevelbuilder.dewee.core.NativeTaskList
import com.nextlevelbuilder.dewee.core.TeamTask
import com.nextlevelbuilder.dewee.core.TeamTaskList
import com.nextlevelbuilder.dewee.network.InboxRelay
import com.nextlevelbuilder.dewee.network.RelayError
import com.nextlevelbuilder.dewee.network.WorkRelay
import com.nextlevelbuilder.dewee.workspace.fixture
import com.nextlevelbuilder.dewee.workspace.unexpected
import java.io.IOException
import java.time.Instant
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope

/** One second after the fixtures' items were opened, and well before their deadlines. */
internal val FIXTURE_NOW: Instant = Instant.ofEpochSecond(1797638401)

/** The connection was lost after the request may have arrived. */
internal val lost = RelayError.Network("req-lost", IOException("synthetic"), mayHaveReachedServer = true)

internal fun conflict(code: String, reason: String) = RelayError.Server(409, code, "", null, "req-409", reason)

internal fun TestScope.workScope() = CoroutineScope(SupervisorJob() + StandardTestDispatcher(testScheduler))

internal fun approval(): Approval = fixture("approvals-ok.json", ApprovalList.serializer()).approvals.first()

/** The approval case of the fixtures with every fact readable. */
internal fun case(): InteractionCase = fixture("interactions-ok.json", InteractionList.serializer()).cases.first()
    .let { case -> case.copy(actionFacts = case.actionFacts.map { it.copy(withheld = false) }) }

internal fun runningTask(): NativeTask = fixture("tasks-ok.json", NativeTaskList.serializer()).tasks.first()

internal fun reviewTask(): TeamTask = fixture("team-tasks-ok.json", TeamTaskList.serializer()).tasks.first()

/** Serves [liveApproval] and [liveCase] and records every decision. Test-only. */
internal class FakeDecisionInbox : InboxRelay by unexpected() {
    var liveApproval: suspend (ApprovalScope) -> Approval = { approval() }
    var liveCase: suspend () -> InteractionCase = { case() }
    var decide: suspend (approved: Boolean) -> Approval = { error("no answer set") }
    var resolve: suspend (InteractionResolveBody) -> InteractionCase = { error("no answer set") }

    val approvals = mutableListOf<Triple<Boolean, ApprovalDecisionBody, IdempotencyKey>>()
    val resolutions = mutableListOf<Pair<InteractionResolveBody, IdempotencyKey>>()

    override suspend fun approval(workspaceId: String, approvalId: String, scope: ApprovalScope) = liveApproval(scope)

    override suspend fun approve(workspaceId: String, approvalId: String, decision: ApprovalDecisionBody, key: IdempotencyKey): Approval {
        approvals += Triple(true, decision, key)
        return decide(true)
    }

    override suspend fun deny(workspaceId: String, approvalId: String, decision: ApprovalDecisionBody, key: IdempotencyKey): Approval {
        approvals += Triple(false, decision, key)
        return decide(false)
    }

    override suspend fun interaction(workspaceId: String, caseId: String) = liveCase()

    override suspend fun resolveInteraction(
        workspaceId: String,
        caseId: String,
        resolution: InteractionResolveBody,
        key: IdempotencyKey,
    ): InteractionCase {
        resolutions += resolution to key
        return resolve(resolution)
    }
}

/** Serves [task] and [teamTask] as they stand and records every write. Test-only. */
internal class FakeWork : WorkRelay by unexpected() {
    var task: suspend () -> NativeTask = { runningTask() }
    var teamTask: suspend () -> TeamTask = { reviewTask() }
    var stop: suspend () -> NativeTask = { error("no answer set") }
    var review: suspend (approved: Boolean) -> TeamTask = { error("no answer set") }

    val stops = mutableListOf<IdempotencyKey>()
    val reviews = mutableListOf<Triple<Boolean, String?, IdempotencyKey>>()

    override suspend fun task(workspaceId: String, taskId: String) = task()

    override suspend fun teamTask(workspaceId: String, teamId: String, taskId: String) = teamTask()

    override suspend fun stopTask(workspaceId: String, taskId: String, key: IdempotencyKey): NativeTask {
        stops += key
        return stop()
    }

    override suspend fun approveTeamTask(workspaceId: String, teamId: String, taskId: String, key: IdempotencyKey): TeamTask {
        reviews += Triple(true, null, key)
        return review(true)
    }

    override suspend fun rejectTeamTask(workspaceId: String, teamId: String, taskId: String, reason: String?, key: IdempotencyKey): TeamTask {
        reviews += Triple(false, reason, key)
        return review(false)
    }
}
