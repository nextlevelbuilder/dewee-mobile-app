package com.nextlevelbuilder.dewee.more

import com.nextlevelbuilder.dewee.core.AddedDocument
import com.nextlevelbuilder.dewee.core.ChatDraftStore
import com.nextlevelbuilder.dewee.core.IdempotencyKey
import com.nextlevelbuilder.dewee.core.NewKnowledgeDocument
import com.nextlevelbuilder.dewee.core.UsageCapPolicy
import com.nextlevelbuilder.dewee.core.UsageCaps
import com.nextlevelbuilder.dewee.network.RelayError
import com.nextlevelbuilder.dewee.network.WorkspaceDataRelay
import com.nextlevelbuilder.dewee.workspace.WriteProblem
import com.nextlevelbuilder.dewee.workspace.offline
import com.nextlevelbuilder.dewee.workspace.refused
import com.nextlevelbuilder.dewee.workspace.session
import com.nextlevelbuilder.dewee.workspace.unexpected
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class RelayWriteStoresTest {
    private val policy = UsageCapPolicy("00000000-0000-4000-8000-000000000001", null, null, null, null, null, "month", 1000, 50_000_000, "workspace", true, 0, "t0", "t0")

    private inner class FakeData : WorkspaceDataRelay by unexpected() {
        var live = listOf(policy)
        val changes = mutableListOf<JsonObject>()
        val keys = mutableListOf<IdempotencyKey>()
        var addFails: RelayError? = null

        override suspend fun usageCaps(workspaceId: String) = UsageCaps(live, emptyList())

        val creates = mutableListOf<JsonObject>()
        val createAnswer = CompletableDeferred<Unit>()

        override suspend fun createUsageCap(workspaceId: String, body: JsonObject): UsageCapPolicy {
            creates += body
            createAnswer.await()
            throw refused(503, "runtime_unavailable")
        }

        override suspend fun updateUsageCap(workspaceId: String, policyId: String, body: JsonObject): UsageCapPolicy {
            changes += body
            return policy
        }

        override suspend fun addKnowledgeDocument(workspaceId: String, document: NewKnowledgeDocument, key: IdempotencyKey): AddedDocument {
            keys += key
            addFails?.let { throw it }
            return AddedDocument("d", document.title, "p", "note", document.scope, "", "")
        }
    }

    private val relay = FakeData()

    private fun TestScope.scope() = CoroutineScope(SupervisorJob() + StandardTestDispatcher(testScheduler))

    @Test
    fun onlyWhatThePersonChangedIsSentAndAnEmptyLimitIsCleared() = runTest {
        val store = SpendCapStore(session(scope(), "owner"), relay)
        store.edit(policy)
        store.type(store.change.value!!.input.copy(tokens = ""))
        store.confirm()
        advanceUntilIdle()
        assertEquals(listOf(JsonObject(mapOf("max_tokens" to JsonNull))), relay.changes)
        assertNull(store.change.value)
    }

    @Test
    fun aCapOnItsWayCanNeitherBeDismissedNorStartedAgain() = runTest {
        val store = SpendCapStore(session(scope(), "owner"), relay)
        store.add()
        store.confirm()
        advanceUntilIdle()
        store.dismiss()
        store.add()
        store.confirm()
        advanceUntilIdle()
        assertEquals(1, relay.creates.size)
        assertTrue(store.change.value!!.isSending)

        // The outcome still reaches the person.
        relay.createAnswer.complete(Unit)
        advanceUntilIdle()
        assertEquals(WriteProblem.UNCONFIRMED, store.change.value?.problem)
    }

    @Test
    fun aCapThatChangedMeanwhileIsNotOverwritten() = runTest {
        val store = SpendCapStore(session(scope(), "owner"), relay)
        store.edit(policy)
        relay.live = listOf(policy.copy(updatedAt = "t1"))
        store.type(store.change.value!!.input.copy(cost = "10"))
        store.confirm()
        advanceUntilIdle()
        assertTrue(relay.changes.isEmpty())
        assertEquals(WriteProblem.CONFLICT, store.change.value?.problem)
    }

    @Test
    fun aDocumentIsRepeatedUnderItsKeyAlsoAfterTheProcessDied() = runTest {
        val drafts = ChatDraftStore(null)
        fun store() = NewDocumentStore(session(scope(), "member"), relay, drafts)
        val first = store()
        first.write(DocumentDraft(title = "Hours", content = "8 to 17", isShared = true))
        relay.addFails = refused(503, "runtime_unavailable")
        first.add("agent-id", mayShare = false)
        advanceUntilIdle()
        assertEquals(WriteProblem.UNCONFIRMED, first.state.value.problem)

        relay.addFails = null
        val second = store()
        assertEquals("Hours", second.state.value.draft.title)
        second.add("agent-id", mayShare = false)
        advanceUntilIdle()
        assertEquals(relay.keys[0], relay.keys[1])
        assertEquals("Hours", second.state.value.added)
        assertEquals("", store().state.value.draft.title)
    }

    @Test
    fun aDocumentThatNeverLeftKeepsItsWords() = runTest {
        val store = NewDocumentStore(session(scope()), relay)
        store.write(DocumentDraft(title = "Hours", content = "8 to 17"))
        relay.addFails = offline
        store.add("agent-id", mayShare = false)
        advanceUntilIdle()
        assertEquals(WriteProblem.NOT_SENT, store.state.value.problem)
        assertEquals("8 to 17", store.state.value.draft.content)
    }
}
