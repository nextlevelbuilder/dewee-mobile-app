package com.nextlevelbuilder.dewee.agents

import com.nextlevelbuilder.dewee.core.AgentApproval
import com.nextlevelbuilder.dewee.core.AgentChangeAnswer
import com.nextlevelbuilder.dewee.core.AgentChangeKind
import com.nextlevelbuilder.dewee.core.ChatDraftStore
import com.nextlevelbuilder.dewee.core.FeatureStatus
import com.nextlevelbuilder.dewee.core.IdempotencyKey
import com.nextlevelbuilder.dewee.core.RelaySupports
import com.nextlevelbuilder.dewee.core.WorkspaceCapabilities
import com.nextlevelbuilder.dewee.network.AgentAdminRelay
import com.nextlevelbuilder.dewee.network.RelayError
import com.nextlevelbuilder.dewee.ui.more.AgentManagement
import com.nextlevelbuilder.dewee.ui.more.agentManagement
import com.nextlevelbuilder.dewee.workspace.FakeWorkspaceRelay
import com.nextlevelbuilder.dewee.workspace.WorkspaceAccess
import com.nextlevelbuilder.dewee.workspace.WriteProblem
import com.nextlevelbuilder.dewee.workspace.session
import com.nextlevelbuilder.dewee.workspace.unexpected
import com.nextlevelbuilder.dewee.workspace.workspace
import com.nextlevelbuilder.dewee.workspace.writeProblemOf
import java.io.File
import java.io.IOException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class AgentAdminStoreTest {
    private val body = JsonObject(mapOf("name" to JsonPrimitive("Helper")))
    private val id = AgentAdminStore.id(AgentChangeKind.CREATE, null)
    private val keys = mutableListOf<IdempotencyKey>()
    private val bodies = mutableListOf<JsonObject>()
    private var answer: () -> AgentChangeAnswer = { throw RelayError.Network("req", IOException()) }

    private val relay = object : AgentAdminRelay by unexpected<AgentAdminRelay>() {
        override suspend fun changeAgent(
            workspaceId: String,
            kind: AgentChangeKind,
            agent: String?,
            body: JsonObject,
            key: IdempotencyKey,
        ): AgentChangeAnswer {
            keys += key
            bodies += body
            return answer()
        }
    }

    private fun TestScope.store(saved: ChatDraftStore) =
        AgentAdminStore(session(CoroutineScope(SupervisorJob() + StandardTestDispatcher(testScheduler))), relay, saved)

    @Test
    fun aChangeWaitingForApprovalSurvivesTheProcessUnderItsOwnKey() = runTest {
        val file = File.createTempFile("drafts", ".json").apply { delete() }
        answer = { AgentChangeAnswer.Waiting(AgentApproval("pending", "approval-1", "2999-01-01T00:00:00Z")) }
        store(ChatDraftStore(file)).submit(AgentChangeKind.CREATE, null, body)
        runCurrent()

        val drafts = ChatDraftStore(file)
        val again = store(drafts)
        assertTrue(again.changes.value.getValue(id).phase is ChangePhase.Waiting)
        again.finish(id)
        runCurrent()
        assertEquals(keys.first(), keys.last())
        assertEquals(JsonPrimitive("approval-1"), bodies.last()["approval_id"])

        // Signing out removes everything that was saved.
        drafts.removeAll { true }
        assertTrue(store(ChatDraftStore(file)).changes.value.isEmpty())
    }

    @Test
    fun dismissingAnUnconfirmedChangeKeepsItsKeyForTheSameWords() = runTest {
        val store = store(ChatDraftStore(null))
        store.submit(AgentChangeKind.CREATE, null, body)
        runCurrent()
        store.dismiss(id)
        assertTrue(store.changes.value.getValue(id).isHidden)
        store.submit(AgentChangeKind.CREATE, null, body)
        runCurrent()
        assertEquals(keys.first(), keys.last())
    }

    @Test
    fun onlyAChangeStillRunningIsOfferedAgainAfterAConflict() {
        fun problem(reason: String?) = writeProblemOf(RelayError.Server(409, "conflict", "", null, "req", reason))
        assertEquals(WriteProblem.IN_PROGRESS, problem("IDEMPOTENCY_IN_PROGRESS"))
        assertTrue(problem("IDEMPOTENCY_IN_PROGRESS").canRetry)
        assertEquals(WriteProblem.CONFLICT, problem("version_conflict"))
        assertTrue(!problem(null).canRetry)
    }

    @Test
    fun anOwnerWithAnOlderSignInIsStillOfferedAgentManagement() {
        fun access(role: String, search: Boolean) = WorkspaceAccess(
            workspace("ws_a", role),
            WorkspaceCapabilities(FakeWorkspaceRelay.CONTRACT, mapOf("agents" to FeatureStatus(wireState = "scope_required"))),
            RelaySupports(workspaceSearch = search),
        )
        assertEquals(AgentManagement.SIGN_IN, agentManagement(access("owner", true)))
        assertEquals(AgentManagement.OFF, agentManagement(access("member", true)))
        assertEquals(AgentManagement.OFF, agentManagement(access("owner", false)))
    }
}
