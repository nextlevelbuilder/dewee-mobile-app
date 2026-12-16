package com.nextlevelbuilder.dewee.chat

import com.nextlevelbuilder.dewee.chat.ChatConversation.Phase
import com.nextlevelbuilder.dewee.chat.ChatFailure.Kind
import com.nextlevelbuilder.dewee.chat.ChatFailure.Recovery
import com.nextlevelbuilder.dewee.chat.ChatStore.Access
import com.nextlevelbuilder.dewee.chat.FakeChatRelay.Companion.ABORT
import com.nextlevelbuilder.dewee.chat.FakeChatRelay.Companion.CAPABILITIES
import com.nextlevelbuilder.dewee.chat.FakeChatRelay.Companion.HISTORY
import com.nextlevelbuilder.dewee.chat.FakeChatRelay.Companion.SESSIONS
import com.nextlevelbuilder.dewee.chat.FakeChatRelay.Companion.WORKSPACES
import com.nextlevelbuilder.dewee.chat.FakeChatRelay.Companion.fixture
import com.nextlevelbuilder.dewee.core.ChatAbortResult
import com.nextlevelbuilder.dewee.core.ChatDraftStore
import com.nextlevelbuilder.dewee.core.ChatHistoryPage
import com.nextlevelbuilder.dewee.core.ChatMessage
import com.nextlevelbuilder.dewee.core.ChatSessionList
import com.nextlevelbuilder.dewee.core.ChatStreamEvent
import com.nextlevelbuilder.dewee.core.FeatureState
import com.nextlevelbuilder.dewee.core.FeatureStatus
import com.nextlevelbuilder.dewee.core.RecoveryAction
import com.nextlevelbuilder.dewee.core.WorkspaceCapabilities
import com.nextlevelbuilder.dewee.core.WorkspaceList
import com.nextlevelbuilder.dewee.network.ChatAbortRequest
import com.nextlevelbuilder.dewee.network.RelayError
import java.io.File
import java.io.IOException
import java.net.UnknownHostException
import java.nio.file.Files
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class ChatStoreTest {
    private class MemoryPreference : WorkspacePreference {
        override var selectedWorkspaceId: String? = null
    }

    private val relay = FakeChatRelay()
    private val preference = MemoryPreference()

    /**
     * The store's long-lived scope on the test scheduler. Not `backgroundScope`: `advanceUntilIdle`
     * does not wait for background work, and the store's streams and retries run there.
     */
    private fun TestScope.chatScope(): CoroutineScope = CoroutineScope(SupervisorJob() + StandardTestDispatcher(testScheduler))

    private val ChatConversation.now: ChatConversation.State get() = state.value

    private fun replySessions() = relay.reply(SESSIONS, fixture("fixtures/http/sessions-ok.json", ChatSessionList.serializer()))

    private suspend fun TestScope.readyStore(drafts: ChatDraftStore = ChatDraftStore(null)): ChatStore {
        relay.reply(WORKSPACES, fixture("fixtures/http/workspaces-ok.json", WorkspaceList.serializer()))
        relay.reply(CAPABILITIES, fixture("fixtures/http/capabilities-ok.json", WorkspaceCapabilities.serializer()))
        replySessions()
        val store = ChatStore(relay, drafts, preference, chatScope())
        store.load()
        assertEquals(Access.Ready, store.state.value.access)
        return store
    }

    /** An existing chat whose (empty) history is already read. */
    private suspend fun TestScope.openChat(store: ChatStore, index: Int = 0, history: String = EMPTY): ChatConversation {
        val chat = requireNotNull(store.conversation(store.state.value.sessions[index]))
        relay.history(history)
        chat.loadHistory()
        assertTrue(chat.now.historyLoaded)
        return chat
    }

    private fun page(next: String, vararg messages: Pair<String, String>): String {
        val items = messages.mapIndexed { i, (role, content) ->
            """{"id":"m$i","role":"$role","content":"$content","created_at":""}"""
        }
        return """{"session_key":"s","cursor":"0","next_cursor":"$next","reset":false,"messages":[${items.joinToString(",")}]}"""
    }

    // Access

    @Test
    fun loadsWorkspaceCapabilitiesAndOwnChats() = runTest {
        val store = readyStore()
        assertEquals(WS, store.state.value.workspace?.id)
        assertEquals(2, store.state.value.sessions.size)
        assertEquals(WS, preference.selectedWorkspaceId)
    }

    @Test
    fun chatClosedUnlessCapabilityIsExactlyOn() = runTest {
        for (state in listOf("off", "scope_required", "forbidden", "unsupported")) {
            relay.reply(WORKSPACES, fixture("fixtures/http/workspaces-ok.json", WorkspaceList.serializer()))
            relay.reply(CAPABILITIES, WorkspaceCapabilities("2026-12-03", mapOf("chat" to FeatureStatus(wireState = state))))
            val store = ChatStore(relay, ChatDraftStore(null), preference, chatScope())
            store.load()
            assertEquals(Access.Unavailable(FeatureState.fromWire(state)!!), store.state.value.access)
            assertNull(store.newConversation())
        }
        relay.reply(WORKSPACES, fixture("fixtures/http/workspaces-ok.json", WorkspaceList.serializer()))
        relay.reply(CAPABILITIES, WorkspaceCapabilities("2026-12-03", emptyMap()))
        val store = ChatStore(relay, ChatDraftStore(null), preference, chatScope())
        store.load()
        assertEquals(Access.Unavailable(FeatureState.UNSUPPORTED), store.state.value.access)
    }

    @Test
    fun emptyWorkspacesOfflineAndRevokedAreDistinct() = runTest {
        val store = ChatStore(relay, ChatDraftStore(null), preference, chatScope())
        relay.reply(WORKSPACES, WorkspaceList(emptyList()))
        store.load()
        assertEquals(Access.NoWorkspace, store.state.value.access)

        relay.fail(WORKSPACES, RelayError.Network("req-offline", IOException("synthetic"), mayHaveReachedServer = false))
        store.load()
        assertEquals(Access.Offline("req-offline"), store.state.value.access)

        relay.fail(WORKSPACES, RelayError.Server(403, "forbidden", "", null, "req-403"))
        store.load()
        assertEquals(Access.Revoked("req-403"), store.state.value.access)

        relay.fail(WORKSPACES, RelayError.SignedOut())
        store.load()
        assertEquals(Access.Revoked(null), store.state.value.access)

        relay.fail(WORKSPACES, RelayError.Server(503, "runtime_unavailable", "", null, "req-503"))
        store.load()
        assertEquals(Access.Failed("runtime_unavailable", "req-503"), store.state.value.access)
    }

    @Test
    fun lastChosenWorkspaceIsReopened() = runTest {
        preference.selectedWorkspaceId = "ws_synthetic_0002"
        relay.reply(WORKSPACES, fixture("fixtures/http/workspaces-ok.json", WorkspaceList.serializer()))
        relay.reply(CAPABILITIES, fixture("fixtures/http/capabilities-ok.json", WorkspaceCapabilities.serializer()))
        replySessions()
        val store = ChatStore(relay, ChatDraftStore(null), preference, chatScope())
        store.load()
        assertEquals("ws_synthetic_0002", store.state.value.workspace?.id)
    }

    // Independent conversations

    @Test
    fun openingBWhileARunsKeepsDraftsProgressAndStopSeparate() = runTest {
        val drafts = ChatDraftStore(null)
        val store = readyStore(drafts)
        val a = openChat(store, 0)
        val b = openChat(store, 1)
        assertNotSame(a, b)

        a.updateDraft("Question for A")
        b.updateDraft("Câu hỏi cho B")
        assertEquals("Question for A", drafts.draft(ChatDraftStore.key(WS, a.sessionKey!!)))
        assertEquals("Câu hỏi cho B", drafts.draft(ChatDraftStore.key(WS, b.sessionKey!!)))

        a.send()
        advanceUntilIdle()
        assertEquals(1, relay.openedStreams)
        relay.feed(0, ChatStreamEvent.Started("run_a", a.sessionKey!!, "super-agent"))
        relay.feed(0, ChatStreamEvent.Delta("Working on A"))
        advanceUntilIdle()
        assertEquals("Working on A", a.now.messages.last().content)

        b.send()
        advanceUntilIdle()
        assertEquals(2, relay.openedStreams)
        relay.feed(1, ChatStreamEvent.Started("run_b", b.sessionKey!!, "super-agent"))
        relay.feed(1, ChatStreamEvent.Delta("B partial"))
        advanceUntilIdle()
        assertEquals("B partial", b.now.messages.last().content)
        assertEquals(Phase.STREAMING, a.now.phase)
        assertEquals(Phase.STREAMING, b.now.phase)
        assertEquals(setOf(a.sessionKey, b.sessionKey), store.state.value.running)

        relay.reply(ABORT, fixture("fixtures/http/chat-abort-ok.json", ChatAbortResult.serializer()))
        relay.history(EMPTY)
        b.stop()
        advanceUntilIdle()
        assertEquals(Phase.IDLE, b.now.phase)
        assertTrue("B's stream closed", 1 in relay.cancelled)
        assertFalse("A's stream is untouched", 0 in relay.cancelled)
        assertEquals(listOf(ChatAbortRequest(b.sessionKey!!, "run_b")), relay.abortRequests)
        assertEquals(ChatMessage.Delivery.STOPPED, b.now.messages.last().delivery)
        assertEquals("stopping B does not affect A", Phase.STREAMING, a.now.phase)
        assertEquals(setOf(a.sessionKey), store.state.value.running)

        relay.history(page("2", "user" to "Question for A", "assistant" to "Done with A."))
        relay.feed(0, ChatStreamEvent.Completed("Done with A."))
        advanceUntilIdle()
        assertEquals(Phase.IDLE, a.now.phase)
        assertEquals("m1", a.now.messages.last().id)
        assertEquals(listOf("Question for A", "Done with A."), a.now.messages.map { it.content })
        assertNull(a.now.failure)
        assertEquals("", a.now.draft)
        assertEquals("B's sent draft is cleared; A's completion never touched it", "", b.now.draft)
        assertTrue(store.state.value.running.isEmpty())
    }

    @Test
    fun newChatAdoptsSessionKeyAndMovesItsDraft() = runTest {
        val drafts = ChatDraftStore(null)
        val store = readyStore(drafts)
        val chat = requireNotNull(store.newConversation())
        assertSame("the one unsent new chat is reused", chat, store.newConversation())
        chat.updateDraft("Lập kế hoạch tuần")
        assertEquals("Lập kế hoạch tuần", drafts.draft(ChatDraftStore.key(WS, ChatDraftStore.NEW_CHAT)))

        replySessions()
        chat.send()
        advanceUntilIdle()
        assertEquals(1, relay.openedStreams)
        assertNull("a new chat sends no session_key", relay.streamTurns.single().sessionKey)
        relay.feed(0, ChatStreamEvent.Started("run_n", NEW_KEY, "super-agent"))
        advanceUntilIdle()
        assertEquals(NEW_KEY, chat.sessionKey)
        assertNotSame("a started chat is no longer the unsent new chat", chat, store.newConversation())

        chat.updateDraft("follow-up")
        assertEquals("follow-up", drafts.draft(ChatDraftStore.key(WS, NEW_KEY)))
        chat.shutdown()
    }

    // Retry

    @Test
    fun acceptedTurnErrorReconcilesThroughHistoryWithCopyableRequestId() = runTest {
        val store = readyStore()
        val chat = openChat(store)
        chat.updateDraft("Tóm tắt doanh thu tuần này")
        chat.send()
        advanceUntilIdle()
        relay.feedSse(0, FakeChatRelay.read("fixtures/sse/stream-error-ok.sse"))
        advanceUntilIdle()

        val failure = requireNotNull(chat.now.failure)
        assertEquals(Kind.UNKNOWN_OUTCOME, failure.kind)
        assertEquals("an accepted turn is never resent blindly", Recovery.Reconcile("Tóm tắt doanh thu tuần này"), failure.recovery)
        assertEquals(relay.streamRequestIds.single(), failure.requestId)

        relay.reply(HISTORY, fixture("fixtures/http/chat-history-ok.json", ChatHistoryPage.serializer()))
        chat.retry()
        advanceUntilIdle()
        assertEquals(Phase.IDLE, chat.now.phase)
        assertEquals("m0", chat.now.messages.first().id)
        assertNull(chat.now.failure)
        assertEquals("nothing was resent", 1, relay.openedStreams)
        assertEquals("the turn landed, so the text is not handed back", "", chat.now.draft)
    }

    @Test
    fun turnThatNeverLandedGoesBackToTheComposer() = runTest {
        val store = readyStore()
        val chat = openChat(store)
        chat.updateDraft("Lost question")
        chat.send()
        advanceUntilIdle()
        relay.finish(0) // closes without a terminal frame
        advanceUntilIdle()
        assertEquals(Kind.UNKNOWN_OUTCOME, chat.now.failure?.kind)

        relay.history(EMPTY)
        chat.retry()
        advanceUntilIdle()
        assertEquals(Phase.IDLE, chat.now.phase)
        assertNull(chat.now.failure)
        assertEquals("Lost question", chat.now.draft)
        assertTrue(chat.now.messages.isEmpty())
    }

    @Test
    fun rejectedTurnIsResentOnRetry() = runTest {
        val store = readyStore()
        val chat = openChat(store)
        relay.failNextStream(RelayError.Server(429, "rate_limited", "", 30, "req-429"))
        chat.updateDraft("Again")
        chat.send()
        advanceUntilIdle()
        assertEquals(ChatFailure(Kind.RATE_LIMITED, Recovery.Resend("Again"), "req-429"), chat.now.failure)

        chat.retry()
        advanceUntilIdle()
        assertEquals(1, relay.openedStreams)
        assertNull(chat.now.failure)
        assertEquals(
            "the failed copy is replaced, not duplicated",
            listOf("Again"),
            chat.now.messages.filter { it.role == ChatMessage.Role.USER }.map { it.content },
        )
        chat.shutdown()
    }

    @Test
    fun turnThatNeverLeftTheDeviceIsOfflineAndResent() = runTest {
        val store = readyStore()
        val chat = openChat(store)
        relay.failNextStream(RelayError.Network("req-dns", UnknownHostException("synthetic"), mayHaveReachedServer = false))
        chat.updateDraft("Hello")
        chat.send()
        advanceUntilIdle()
        assertEquals(ChatFailure(Kind.OFFLINE, Recovery.Resend("Hello"), "req-dns"), chat.now.failure)

        relay.failNextStream(RelayError.Network("req-timeout", IOException("synthetic")))
        chat.retry()
        advanceUntilIdle()
        assertEquals(
            "a request that may have reached the server is reconciled, not resent",
            ChatFailure(Kind.UNKNOWN_OUTCOME, Recovery.Reconcile("Hello"), "req-timeout"),
            chat.now.failure,
        )
    }

    @Test
    fun proxyFailureWhenTheStreamOpensIsReconciledNotResent() = runTest {
        val store = readyStore()
        val chat = openChat(store)
        val sent = mutableListOf<Pair<String, String>>()
        for (status in listOf(502, 503, 504)) {
            relay.failNextStream(RelayError.Server(status, "upstream_unavailable", "", null, "req-$status"))
            chat.updateDraft("Maybe landed $status")
            chat.send()
            advanceUntilIdle()
            assertEquals(
                "a proxy can answer $status after the Gateway accepted the turn",
                ChatFailure(Kind.UNKNOWN_OUTCOME, Recovery.Reconcile("Maybe landed $status"), "req-$status"),
                chat.now.failure,
            )

            sent += "user" to "Maybe landed $status"
            relay.history(page("${sent.size}", *sent.toTypedArray()))
            chat.retry()
            advanceUntilIdle()
            assertNull(chat.now.failure)
            assertEquals("the landed turn is not handed back", "", chat.now.draft)
            assertEquals("nothing was resent", sent.size, relay.streamTurns.size)
        }
    }

    @Test
    fun otherServerErrorsKeepTheirRecovery() = runTest {
        val store = readyStore()
        val chat = openChat(store)
        relay.failNextStream(RelayError.Server(400, "invalid_request", "", null, "req-400"))
        chat.updateDraft("Bad")
        chat.send()
        advanceUntilIdle()
        assertEquals(ChatFailure(Kind.REPLY_FAILED, Recovery.Resend("Bad"), "req-400"), chat.now.failure)

        relay.failNextStream(RelayError.Server(500, "internal", "", null, "req-500"))
        chat.retry()
        advanceUntilIdle()
        assertEquals(ChatFailure(Kind.REPLY_FAILED, Recovery.Resend("Bad"), "req-500"), chat.now.failure)
        assertEquals(
            "a list refresh has no turn to read back",
            ChatFailure(Kind.REPLY_FAILED, Recovery.None, "req-502"),
            ChatFailure.from(RelayError.Server(502, "bad_gateway", "", null, "req-502"), turnText = null, mayHaveLanded = false),
        )
    }

    @Test
    fun stoppedFrameMeansAccessChanged() = runTest {
        val store = readyStore()
        val chat = openChat(store)
        chat.updateDraft("Hi")
        chat.send()
        advanceUntilIdle()
        relay.feedSse(0, FakeChatRelay.read("fixtures/sse/stream-stopped-ok.sse"))
        advanceUntilIdle()
        assertEquals(Kind.ACCESS_ENDED, chat.now.failure?.kind)
        assertFalse(chat.now.failure!!.canRetry)
    }

    @Test
    fun frameRecoveryActionsMapToOneNextStep() {
        fun failed(action: RecoveryAction, accepted: Boolean) =
            ChatFailure.from(ChatStreamEvent.Failed("runtime_unavailable", action, accepted, null), "t", "req")
        assertEquals(Recovery.Resend("t"), failed(RecoveryAction.RETRY, accepted = false).recovery)
        assertEquals(Recovery.Reconcile("t"), failed(RecoveryAction.WAIT_AND_RETRY, accepted = true).recovery)
        assertEquals(ChatFailure(Kind.START_NEW_CHAT, Recovery.None, "req"), failed(RecoveryAction.START_NEW_CHAT, accepted = true))
        assertEquals(Kind.PROVIDER_SETTINGS, failed(RecoveryAction.REVIEW_PROVIDER_SETTINGS, accepted = false).kind)
        assertEquals(Kind.PROVIDER_SETTINGS, failed(RecoveryAction.CONTACT_WORKSPACE_ADMIN, accepted = false).kind)
        assertEquals(Recovery.None, failed(RecoveryAction.CONTINUE_IN_CHAT, accepted = false).recovery)
        assertEquals(Recovery.Reconcile("t"), failed(RecoveryAction.CONTINUE_IN_CHAT, accepted = true).recovery)
    }

    // History

    @Test
    fun openingAChatReadsItsHistory() = runTest {
        val store = readyStore()
        val chat = requireNotNull(store.conversation(store.state.value.sessions[0]))
        relay.history("""{"session_key":"s","cursor":"0","next_cursor":"200","reset":false,"messages":[{"id":"m0","role":"user","content":"First page","created_at":""}]}""")
        relay.history("""{"session_key":"s","cursor":"200","next_cursor":"202","reset":false,"messages":[{"id":"m201","role":"assistant","content":"Last reply","created_at":""}]}""")
        chat.loadHistory()
        assertTrue(chat.now.historyLoaded)
        assertEquals(listOf("m0", "m201"), chat.now.messages.map { it.id })
        assertEquals("a full page is followed; a short page is the end", 2, relay.historyRequests.size)
        assertNull(relay.historyRequests[0].cursor)
        assertEquals("200", relay.historyRequests[1].cursor)
        assertEquals(200, relay.historyRequests[0].limit)
    }

    @Test
    fun historyFailureOffersReload() = runTest {
        val store = readyStore()
        val chat = requireNotNull(store.conversation(store.state.value.sessions[0]))
        relay.fail(HISTORY, RelayError.Server(503, "runtime_unavailable", "", null, "req-503"))
        chat.loadHistory()
        assertEquals(ChatFailure(Kind.HISTORY_UNAVAILABLE, Recovery.ReloadHistory, "req-503"), chat.now.failure)

        relay.history(page("1", "user" to "Back"))
        chat.retry()
        advanceUntilIdle()
        assertNull(chat.now.failure)
        assertEquals(listOf("Back"), chat.now.messages.map { it.content })
    }

    // Turn ownership

    @Test
    fun finishedTurnNeverEndsOrTrimsTheNextTurn() = runTest {
        val store = readyStore()
        val chat = openChat(store)

        chat.updateDraft("First")
        chat.send()
        advanceUntilIdle()
        assertEquals(1, relay.openedStreams)
        // The read-back after the first reply is held until the second turn has started.
        relay.historyGate = CompletableDeferred()
        relay.history(page("2", "user" to "First", "assistant" to "One."))
        relay.feed(0, ChatStreamEvent.Completed("One."))
        advanceUntilIdle()
        assertEquals(Phase.IDLE, chat.now.phase)
        assertEquals(1, relay.heldHistoryReads)

        chat.updateDraft("Second")
        chat.send()
        advanceUntilIdle()
        assertEquals(2, relay.openedStreams)
        // The first stream now ends and its late read-back arrives: neither may touch turn two.
        relay.finish(0)
        relay.releaseHistory()
        advanceUntilIdle()

        assertEquals("the second turn is still running", Phase.STREAMING, chat.now.phase)
        assertNull("the first turn's end is not reported against the second", chat.now.failure)
        assertFalse(1 in relay.cancelled)
        val second = chat.now.messages.last { it.role == ChatMessage.Role.USER }
        assertEquals("Second", second.content)
        assertEquals("the new message stays on screen", ChatMessage.Delivery.SENT, second.delivery)
        assertEquals(ChatMessage.Delivery.STREAMING, chat.now.messages.last().delivery)

        // Turn two drops without a terminal frame. History holds only turn one, which must not be
        // read as turn two landing: the text comes back to the composer.
        relay.finish(1)
        advanceUntilIdle()
        assertEquals(Kind.UNKNOWN_OUTCOME, chat.now.failure?.kind)
        relay.history(page("2", "user" to "First", "assistant" to "One."))
        chat.retry()
        advanceUntilIdle()
        assertEquals(Phase.IDLE, chat.now.phase)
        assertEquals("Second", chat.now.draft)
        assertNull(chat.now.failure)
        assertEquals(listOf("First", "One."), chat.now.messages.map { it.content })
    }

    @Test
    fun sendingWaitsForHistory() = runTest {
        val store = readyStore()
        val chat = requireNotNull(store.conversation(store.state.value.sessions[0]))
        relay.fail(HISTORY, RelayError.Server(503, "runtime_unavailable", "", null, "req-503"))
        chat.loadHistory()
        chat.updateDraft("Not yet")
        assertFalse("without history a dropped turn could not be decided", chat.now.canSend)
        chat.send()
        advanceUntilIdle()
        assertEquals(0, relay.openedStreams)
        assertEquals("Not yet", chat.now.draft)
    }

    @Test
    fun identicalEarlierMessageIsNotTakenForTheDroppedTurn() = runTest {
        val store = readyStore()
        val chat = openChat(store, history = page("1", "user" to "ok"))
        chat.updateDraft("ok")
        chat.send()
        advanceUntilIdle()
        relay.finish(0)
        advanceUntilIdle()
        assertEquals(Kind.UNKNOWN_OUTCOME, chat.now.failure?.kind)

        // History still holds only the earlier "ok": this turn did not land.
        relay.history(page("1", "user" to "ok"))
        chat.retry()
        advanceUntilIdle()
        assertEquals("ok", chat.now.draft)
        assertNull(chat.now.failure)
        assertEquals(listOf("ok"), chat.now.messages.map { it.content })
    }

    @Test
    fun landedTurnStaysOutOfTheComposer() = runTest {
        val store = readyStore()
        val chat = openChat(store, history = page("1", "user" to "ok"))
        chat.updateDraft("ok")
        chat.send()
        advanceUntilIdle()
        relay.finish(0)
        advanceUntilIdle()

        relay.history(page("3", "user" to "ok", "user" to "ok", "assistant" to "Noted."))
        chat.retry()
        advanceUntilIdle()
        assertEquals(3, chat.now.messages.size)
        assertNull(chat.now.failure)
        assertEquals("one tap must not send the landed turn again", "", chat.now.draft)
    }

    @Test
    fun failedReloadKeepsTheDecisionPendingUntilAReadSucceeds() = runTest {
        val store = readyStore()
        val chat = openChat(store)
        chat.updateDraft("Lost unless kept")
        chat.send()
        advanceUntilIdle()
        relay.finish(0)
        advanceUntilIdle()

        relay.fail(HISTORY, RelayError.Server(503, "runtime_unavailable", "", null, "req-503"))
        chat.retry()
        advanceUntilIdle()
        assertEquals(Phase.IDLE, chat.now.phase)
        assertEquals(ChatFailure(Kind.UNKNOWN_OUTCOME, Recovery.Reconcile("Lost unless kept"), "req-503"), chat.now.failure)
        assertEquals("", chat.now.draft)

        relay.history(EMPTY)
        chat.retry()
        advanceUntilIdle()
        assertEquals("Lost unless kept", chat.now.draft)
        assertNull(chat.now.failure)
        assertTrue(chat.now.messages.isEmpty())
        assertEquals("nothing was resent", 1, relay.openedStreams)
    }

    @Test
    fun sendBeforeTheCheckRunsDropsTheStaleCheck() = runTest {
        val store = readyStore()
        val chat = openChat(store)
        chat.updateDraft("Dropped")
        chat.send()
        advanceUntilIdle()
        relay.finish(0)
        advanceUntilIdle()
        assertEquals(Kind.UNKNOWN_OUTCOME, chat.now.failure?.kind)

        // The check is queued, and a new turn is sent before it runs.
        chat.retry()
        chat.updateDraft("Next question")
        chat.send()
        advanceUntilIdle()

        assertEquals("the stale check read nothing; only the chat's opening read happened", 1, relay.historyRequests.size)
        assertEquals("the new turn is still running", Phase.STREAMING, chat.now.phase)
        assertEquals("the dropped text is not put back over the new turn", "", chat.now.draft)
        assertNull(chat.now.failure)
        assertEquals("Next question", chat.now.messages.last { it.role == ChatMessage.Role.USER }.content)
        chat.shutdown()
    }

    @Test
    fun newChatWithoutSessionKeyIsNeverResentBlindly() = runTest {
        val store = readyStore()
        val chat = requireNotNull(store.newConversation())
        chat.updateDraft("Start the weekly report")
        chat.send()
        advanceUntilIdle()
        relay.finish(0) // accepted, but closed before `chat.started`
        advanceUntilIdle()
        assertEquals(Kind.UNKNOWN_OUTCOME, chat.now.failure?.kind)

        replySessions()
        chat.retry()
        advanceUntilIdle()
        val failure = requireNotNull(chat.now.failure)
        assertEquals(Kind.CHECK_CHATS, failure.kind)
        assertFalse(failure.canRetry)
        assertEquals("the request id stays copyable", relay.streamRequestIds.single(), failure.requestId)
        assertNotNull(failure.requestId)
        assertEquals("the text is not offered for a second send", "", chat.now.draft)
        assertEquals(ChatMessage.Delivery.NOT_CONFIRMED, chat.now.messages.first().delivery)
        assertEquals(1, relay.openedStreams)
    }

    @Test
    fun newChatSendBeforeTheCheckRunsDropsTheStaleCheckChats() = runTest {
        val store = readyStore()
        val chat = requireNotNull(store.newConversation())
        chat.updateDraft("Dropped")
        chat.send()
        advanceUntilIdle()
        relay.finish(0) // accepted, but closed before `chat.started`: no session key
        advanceUntilIdle()
        assertEquals(Kind.UNKNOWN_OUTCOME, chat.now.failure?.kind)

        // The check is queued, and a new turn is sent before it runs.
        chat.retry()
        chat.updateDraft("Next question")
        chat.send()
        advanceUntilIdle()

        assertNull("the stale check does not send the person to the chat list", chat.now.failure)
        assertEquals("the new turn is still running", Phase.STREAMING, chat.now.phase)
        assertEquals("the dropped text is not put back over the new turn", "", chat.now.draft)
        assertEquals("Next question", chat.now.messages.last { it.role == ChatMessage.Role.USER }.content)
        assertEquals(2, relay.openedStreams)
        chat.shutdown()
    }

    @Test
    fun pendingNewChatDraftSurvivesRelaunchInTheNewChatSlot() = runTest {
        val file = File(Files.createTempDirectory("chat-store").toFile(), "chat-drafts.json")
        val store = readyStore(ChatDraftStore(file))
        val chat = requireNotNull(store.newConversation())
        val newSlot = ChatDraftStore.key(WS, ChatDraftStore.NEW_CHAT)
        chat.updateDraft("Hello")
        chat.send()
        advanceUntilIdle()
        chat.updateDraft("Typed before the chat was named")
        assertEquals("a relaunch finds it", "Typed before the chat was named", ChatDraftStore(file).draft(newSlot))

        replySessions()
        relay.feed(0, ChatStreamEvent.Started("run_n", NEW_KEY, "super-agent"))
        advanceUntilIdle()
        val relaunched = ChatDraftStore(file)
        assertEquals("Typed before the chat was named", relaunched.draft(ChatDraftStore.key(WS, NEW_KEY)))
        assertEquals("the next new chat starts empty", "", relaunched.draft(newSlot))
        chat.shutdown()
    }

    @Test
    fun listRefreshUpdatesTheTitleOfAChatStartedHere() = runTest {
        val store = readyStore()
        val chat = requireNotNull(store.newConversation())
        chat.updateDraft("Báo cáo")
        chat.send()
        advanceUntilIdle()
        replySessions()
        relay.feed(0, ChatStreamEvent.Started("run_n", "agent:super-agent:app:direct:usr_synthetic_0001-a1", "super-agent"))
        advanceUntilIdle()
        assertEquals("Báo cáo doanh thu tuần", chat.now.title)
        assertTrue("the chat keeps its local id", chat.id.startsWith("new-"))
        assertSame(chat, store.conversation(store.state.value.sessions[0]))
        chat.shutdown()
    }

    @Test
    fun failedListRefreshKeepsTheListAndEndedAccessRevokes() = runTest {
        val store = readyStore()
        relay.fail(SESSIONS, RelayError.Network("req-net", IOException("synthetic")))
        store.refreshSessions()
        assertEquals(2, store.state.value.sessions.size)
        assertEquals(Kind.OFFLINE, store.state.value.listFailure?.kind)
        assertEquals(Access.Ready, store.state.value.access)

        relay.fail(SESSIONS, RelayError.Server(401, "unauthorized", "", null, "req-401"))
        store.refreshSessions()
        assertEquals(Access.Revoked("req-401"), store.state.value.access)
    }

    @Test
    fun signOutRemovesEveryDraftAndStopsEveryChat() = runTest {
        val drafts = ChatDraftStore(null)
        val store = readyStore(drafts)
        val chat = openChat(store)
        chat.updateDraft("Running")
        chat.send()
        advanceUntilIdle()
        chat.updateDraft("named")
        drafts.setDraft("unsent", ChatDraftStore.key(WS, ChatDraftStore.NEW_CHAT))
        assertEquals("named", drafts.draft(ChatDraftStore.key(WS, chat.sessionKey!!)))

        store.shutdown()
        ChatStore.removeAllDrafts(drafts)
        advanceUntilIdle()
        assertTrue("the open stream is closed", 0 in relay.cancelled)
        assertEquals(Access.Loading, store.state.value.access)
        assertTrue(store.state.value.sessions.isEmpty())
        assertEquals("", drafts.draft(ChatDraftStore.key(WS, chat.sessionKey!!)))
        assertEquals("", drafts.draft(ChatDraftStore.key(WS, ChatDraftStore.NEW_CHAT)))
    }

    @Test
    fun shutDownConversationWritesNoDraft() = runTest {
        val drafts = ChatDraftStore(null)
        val store = readyStore(drafts)
        val chat = openChat(store)
        val fresh = requireNotNull(store.newConversation())

        store.shutdown()
        ChatStore.removeAllDrafts(drafts)
        chat.updateDraft("late keystroke")
        fresh.updateDraft("late new chat")
        advanceUntilIdle()

        assertEquals("", drafts.draft(ChatDraftStore.key(WS, chat.sessionKey!!)))
        assertEquals("", drafts.draft(ChatDraftStore.key(WS, ChatDraftStore.NEW_CHAT)))
        assertEquals("", chat.now.draft)
    }

    private companion object {
        const val WS = "ws_synthetic_0001"
        const val NEW_KEY = "agent:super-agent:app:direct:usr_synthetic_0001-n1"
        const val EMPTY = """{"session_key":"s","cursor":"0","next_cursor":"0","reset":false,"messages":[]}"""
    }
}
