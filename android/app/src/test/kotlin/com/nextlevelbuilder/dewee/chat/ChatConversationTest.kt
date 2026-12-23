package com.nextlevelbuilder.dewee.chat

import com.nextlevelbuilder.dewee.chat.ChatConversation.Activity
import com.nextlevelbuilder.dewee.chat.ChatConversation.ConsentRequest
import com.nextlevelbuilder.dewee.chat.ChatConversation.Phase
import com.nextlevelbuilder.dewee.chat.ChatFailure.Kind
import com.nextlevelbuilder.dewee.chat.ChatFailure.Recovery
import com.nextlevelbuilder.dewee.chat.FakeChatRelay.Companion.ABORT
import com.nextlevelbuilder.dewee.chat.FakeChatRelay.Companion.HISTORY
import com.nextlevelbuilder.dewee.core.ChatAbortResult
import com.nextlevelbuilder.dewee.core.ChatDraftStore
import com.nextlevelbuilder.dewee.core.ChatMessage
import com.nextlevelbuilder.dewee.core.ChatSessionStatus
import com.nextlevelbuilder.dewee.core.ChatStreamEvent
import com.nextlevelbuilder.dewee.core.RelaySupports
import com.nextlevelbuilder.dewee.network.ChatAbortRequest
import com.nextlevelbuilder.dewee.network.RelayError
import java.io.IOException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class ChatConversationTest {
    private val relay = FakeChatRelay()
    private val files = FakeChatFiles()
    private val drafts = ChatDraftStore(null)
    private lateinit var tools: ChatTools

    private val ChatConversation.now: ChatConversation.State get() = state.value

    private fun TestScope.chat(
        key: String? = KEY,
        agreed: Boolean = true,
        supports: RelaySupports = EVERYTHING,
        workspace: String = WS,
    ): ChatConversation {
        tools = chatTools(WS, files, agreed, supports)
        val scope = CoroutineScope(SupervisorJob() + StandardTestDispatcher(testScheduler))
        return ChatConversation(workspace, key, "", relay, drafts, scope, tools)
    }

    private suspend fun TestScope.loadedChat(vararg messages: Pair<String, String>, supports: RelaySupports = EVERYTHING): ChatConversation {
        val chat = chat(supports = supports)
        relay.history(page("0", END, *messages))
        relay.history(page(END, END))
        assertTrue(chat.loadHistory())
        return chat
    }

    private fun page(cursor: String, next: String, vararg messages: Pair<String, String>, reset: Boolean = false): String {
        val items = messages.mapIndexed { i, (role, content) ->
            """{"id":"$cursor-$i","role":"$role","content":"$content","created_at":""}"""
        }
        return """{"session_key":"s","cursor":"$cursor","next_cursor":"$next","reset":$reset,"messages":[${items.joinToString(",")}]}"""
    }

    /** The whole chat as one page, and the empty page that ends it. */
    private fun wholeHistory(vararg messages: Pair<String, String>) {
        relay.history(page("0", END, *messages))
        relay.history(page(END, END))
    }

    private fun running(id: String? = "run_x") = Result.success(ChatSessionStatus(true, id))

    private fun idle() = Result.success(ChatSessionStatus(false, null))

    private fun TestScope.sendAndDrop(chat: ChatConversation, text: String) {
        chat.updateDraft(text)
        chat.send()
        advanceUntilIdle()
        relay.finish(relay.openedStreams - 1)
        advanceUntilIdle()
        assertEquals(Kind.UNKNOWN_OUTCOME, chat.now.failure?.kind)
    }

    // History paging

    @Test
    fun cursorsAreOpaqueAndOnlySentBack() = runTest {
        val chat = chat()
        relay.history(page("start", "bmV4dA==", "user" to "One"))
        // A page of tool output shows nothing and is still not the last.
        relay.history(page("bmV4dA==", "zz/end", "tool" to "internal"))
        relay.history(page("zz/end", "zz/end", "assistant" to "Two"))
        assertTrue(chat.loadHistory())
        assertEquals(listOf(null, "bmV4dA==", "zz/end"), relay.historyRequests.map { it.cursor })
        assertEquals(listOf("One", "Two"), chat.now.messages.map { it.content })
        assertNull(chat.now.failure)
    }

    @Test
    fun cursorsThatGoRoundInACircleEnd() = runTest {
        val chat = chat()
        relay.history(page("a", "b", "user" to "One"))
        relay.history(page("b", "a", "assistant" to "Two"))
        relay.history(page("a", "b", "user" to "One"))
        assertTrue(chat.loadHistory())
        assertEquals(3, relay.historyRequests.size)
    }

    @Test
    fun chatLongerThanOneLoadSaysSoAndReadsOnWhenAsked() = runTest {
        val chat = chat()
        repeat(ChatConversation.MAXIMUM_HISTORY_PAGES) { relay.history(page("c$it", "c${it + 1}", "user" to "Message $it")) }
        assertFalse(chat.loadHistory())
        assertEquals(ChatFailure(Kind.HISTORY_INCOMPLETE, Recovery.ContinueHistory, null), chat.now.failure)
        chat.updateDraft("Hello")
        assertFalse("nothing is sent into a chat whose end was not read", chat.now.canSend)

        val last = ChatConversation.MAXIMUM_HISTORY_PAGES
        relay.history(page("c$last", "c$last", "assistant" to "Newest"))
        chat.retry()
        advanceUntilIdle()
        assertEquals("c$last", relay.historyRequests.last().cursor)
        assertNull(chat.now.failure)
        assertTrue(chat.now.canSend)
        assertEquals(last + 1, chat.now.messages.size)
    }

    @Test
    fun comingBackReadsOnlyWhatIsNew() = runTest {
        val chat = loadedChat("user" to "One")
        relay.history(page(END, "e2", "assistant" to "Meanwhile"))
        relay.history(page("e2", "e2"))
        chat.onShown()
        advanceUntilIdle()
        assertEquals(listOf(null, END, END, "e2"), relay.historyRequests.map { it.cursor })
        assertEquals(listOf("One", "Meanwhile"), chat.now.messages.map { it.content })
        assertEquals(0, relay.openedStreams)
        chat.shutdown()
    }

    // Consent

    @Test
    fun nothingIsSentBeforeTheAnswerAndTheAnswerIsAskedOnce() = runTest {
        val chat = chat(key = null, agreed = false)
        chat.updateDraft("Customer list")
        chat.send()
        advanceUntilIdle()
        assertEquals(ConsentRequest.MESSAGE, chat.now.consentRequest)
        assertEquals(0, relay.streamTurns.size)

        chat.declineConsent()
        assertNull(chat.now.consentRequest)
        assertEquals("the text stays", "Customer list", chat.now.draft)

        chat.send()
        chat.allowConsent()
        advanceUntilIdle()
        assertEquals(listOf("Customer list"), relay.streamTurns.map { it.message })
        assertTrue(tools.consent.isAllowed(WS))
        assertFalse("another workspace is asked for itself", tools.consent.isAllowed("ws_other"))
        chat.shutdown()
    }

    @Test
    fun pickedFilesWaitForTheAnswerUnread() = runTest {
        val chat = chat(key = null, agreed = false)
        val photo = FakePickedFile()
        chat.attach(listOf(photo))
        advanceUntilIdle()
        assertEquals(ConsentRequest.FILES, chat.now.consentRequest)
        assertEquals(0, photo.reads)

        chat.declineConsent()
        assertTrue("files that never left are let go", chat.now.files.isEmpty())

        chat.attach(listOf(photo))
        chat.allowConsent()
        advanceUntilIdle()
        assertEquals(1, files.uploads.size)
        assertEquals("agreeing to files sends no message", 0, relay.streamTurns.size)
    }

    @Test
    fun withdrawnAnswerStopsAResendToo() = runTest {
        val chat = loadedChat()
        relay.failNextStream(RelayError.Server(429, "rate_limited", "", 30, "req"))
        chat.updateDraft("Again")
        chat.send()
        advanceUntilIdle()
        assertTrue(chat.now.canRetry)

        tools.consent.setAllowed(WS, false)
        chat.retry()
        advanceUntilIdle()
        assertEquals(1, relay.streamTurns.size)
        assertEquals("Again", chat.now.draft)
        assertTrue(chat.now.messages.isEmpty())
    }

    // Agent choice

    @Test
    fun chosenAgentGoesWithTheFirstMessageOnly() = runTest {
        val chat = chat(key = null)
        chat.chooseAgent("writer")
        chat.chooseAgent("not a key!")
        assertEquals("writer", chat.now.agentKey)
        chat.updateDraft("Hi")
        chat.send()
        advanceUntilIdle()
        assertFalse(chat.now.canChooseAgent)
        chat.chooseAgent(null)
        assertEquals("writer", chat.now.agentKey)
        relay.feed(0, ChatStreamEvent.Started("run", KEY, "writer"))
        wholeHistory("user" to "Hi", "assistant" to "Hello")
        relay.feed(0, ChatStreamEvent.Completed("Hello"))
        advanceUntilIdle()

        chat.updateDraft("More")
        chat.send()
        advanceUntilIdle()
        assertEquals(listOf("writer", null), relay.streamTurns.map { it.agentKey })
        assertEquals(listOf(null, KEY), relay.streamTurns.map { it.sessionKey })
        chat.shutdown()
    }

    @Test
    fun agentThatCannotBeReachedGivesTheMessageBack() = runTest {
        for (error in listOf(RelayError.Server(404, "not_found", "", null, "r"), RelayError.Server(403, "forbidden", "", null, "r"))) {
            val chat = chat(key = null)
            chat.chooseAgent("writer")
            relay.failNextStream(error)
            chat.updateDraft("Hi")
            chat.send()
            advanceUntilIdle()
            assertEquals(ChatFailure(Kind.AGENT_UNAVAILABLE, Recovery.None, "r"), chat.now.failure)
            assertEquals("Hi", chat.now.draft)
            assertTrue("another one can be chosen", chat.now.canChooseAgent)
            chat.chooseAgent(null)
            assertNull(chat.now.failure)
        }
    }

    // Files with a message

    @Test
    fun messageNamesItsFilesAndWaitsForThem() = runTest {
        val chat = loadedChat()
        files.uploadGate = CompletableDeferred()
        chat.updateDraft("Look")
        chat.attach(listOf(FakePickedFile()))
        advanceUntilIdle()
        assertFalse("an upload is still going", chat.now.canSend)
        files.uploadGate!!.complete(Unit)
        advanceUntilIdle()
        assertTrue(chat.now.canSend)
        chat.send()
        advanceUntilIdle()
        assertEquals(listOf("uploads/1"), relay.streamTurns.single().media?.map { it.path })
        assertTrue(chat.now.files.isEmpty())
        assertEquals(listOf("photo.png"), chat.now.messages.first().attachments.map { it.safeFileName })
        chat.shutdown()
    }

    @Test
    fun usedFileReferenceGivesOnlyTheTextBack() = runTest {
        val chat = loadedChat()
        chat.updateDraft("Look")
        chat.attach(listOf(FakePickedFile()))
        advanceUntilIdle()
        relay.failNextStream(RelayError.Server(400, "invalid_request", "", null, "r", "media_ref_invalid"))
        chat.send()
        advanceUntilIdle()
        assertEquals(ChatFailure(Kind.FILES_USED, Recovery.None, "r"), chat.now.failure)
        assertEquals("Look", chat.now.draft)
        assertTrue(chat.now.files.isEmpty())
        assertTrue(chat.now.messages.isEmpty())
    }

    @Test
    fun filesAreNotTakenWhereTheServerDoesNotAcceptThem() = runTest {
        val chat = chat(key = null, supports = RelaySupports())
        chat.attach(listOf(FakePickedFile()))
        advanceUntilIdle()
        assertTrue(chat.now.files.isEmpty())
        assertEquals(0, files.uploads.size)
    }

    @Test
    fun filesOfATurnThatNeverLandedComeBackMarked() = runTest {
        val chat = loadedChat()
        chat.attach(listOf(FakePickedFile()))
        advanceUntilIdle()
        sendAndDrop(chat, "Look")
        wholeHistory()
        chat.retry()
        advanceUntilIdle()
        assertEquals("Look", chat.now.draft)
        assertTrue((chat.now.files.single().status as StagedFile.Status.Ready).mayBeUsed)

        // A plain refusal of a reference that may be used up asks for the file again.
        relay.failNextStream(RelayError.Server(400, "invalid_request", "", null, "r"))
        chat.send()
        advanceUntilIdle()
        assertEquals(Kind.FILES_USED, chat.now.failure?.kind)
    }

    // Runs this device does not follow

    @Test
    fun runGoingOnElsewhereIsShownFollowedAndThenRead() = runTest {
        val chat = loadedChat("user" to "One")
        files.statuses = mutableListOf(running(), running(), idle())
        relay.history(page(END, END))
        chat.onShown()
        runCurrent()
        assertTrue(chat.now.runsElsewhere)
        chat.updateDraft("Next")
        assertFalse(chat.now.canSend)
        chat.send()
        assertEquals(0, relay.streamTurns.size)

        advanceTimeBy(5_001)
        assertEquals(2, files.statusReads)
        relay.history(page(END, "e2", "assistant" to "Done"))
        relay.history(page("e2", "e2"))
        advanceTimeBy(9_000)
        assertEquals("the wait doubles", 2, files.statusReads)
        advanceTimeBy(1_001)
        assertEquals(3, files.statusReads)
        assertFalse(chat.now.runsElsewhere)
        assertEquals("Done", chat.now.messages.last().content)
        assertTrue(chat.now.canSend)
    }

    @Test
    fun hiddenChatStopsAsking() = runTest {
        val chat = loadedChat()
        files.statuses = mutableListOf(running())
        relay.history(page(END, END))
        chat.onShown()
        runCurrent()
        chat.onHidden()
        advanceUntilIdle()
        assertEquals(2, files.statusReads)
    }

    @Test
    fun unknownStatusIsNeverTakenForNoRun() = runTest {
        val chat = loadedChat()
        files.statuses = mutableListOf(running(), Result.failure(RelayError.Network("r", IOException("synthetic"))), idle())
        relay.history(page(END, END))
        chat.onShown()
        runCurrent()
        advanceTimeBy(5_001)
        assertTrue("one failed read does not end the run", chat.now.runsElsewhere)
        relay.history(page(END, END))
        advanceUntilIdle()
        assertFalse(chat.now.runsElsewhere)
    }

    @Test
    fun serverWithoutRunStatusIsNotAsked() = runTest {
        val chat = loadedChat(supports = RelaySupports())
        relay.history(page(END, END))
        chat.onShown()
        advanceUntilIdle()
        assertEquals(0, files.statusReads)
        assertTrue(chat.now.historyLoaded)
    }

    @Test
    fun refusedStatusIsAskedOnce() = runTest {
        val chat = loadedChat()
        files.statuses = mutableListOf(Result.failure(RelayError.Server(404, "not_found", "", null, "r")))
        repeat(2) {
            relay.history(page(END, END))
            chat.onShown()
            advanceUntilIdle()
        }
        assertEquals(1, files.statusReads)
        assertNull(chat.now.failure)
    }

    @Test
    fun runElsewhereCanBeStopped() = runTest {
        val chat = loadedChat()
        files.statuses = mutableListOf(running("run_other"))
        relay.history(page(END, END))
        chat.onShown()
        runCurrent()
        relay.reply(ABORT, FakeChatRelay.fixture("fixtures/http/chat-abort-ok.json", ChatAbortResult.serializer()))
        relay.history(page(END, END))
        chat.stop()
        runCurrent()
        assertEquals(listOf(ChatAbortRequest(KEY, "run_other")), relay.abortRequests)
        assertFalse(chat.now.runsElsewhere)
        assertEquals(Phase.IDLE, chat.now.phase)
        chat.shutdown()
    }

    @Test
    fun chatThatIsAlreadyReplyingRefusesAndTheMessageComesBack() = runTest {
        val chat = loadedChat()
        chat.attach(listOf(FakePickedFile()))
        advanceUntilIdle()
        files.statuses = mutableListOf(running())
        relay.failNextStream(RelayError.Server(409, "run_in_progress", "", null, "r"))
        chat.updateDraft("Second")
        chat.send()
        advanceUntilIdle()
        assertEquals(ChatFailure(Kind.RUN_IN_PROGRESS, Recovery.None, "r"), chat.now.failure)
        assertEquals("Second", chat.now.draft)
        assertEquals("a refused turn used no reference", false, (chat.now.files.single().status as StagedFile.Status.Ready).mayBeUsed)
        assertTrue(chat.now.runsElsewhere)
        assertTrue(chat.now.messages.isEmpty())
    }

    @Test
    fun anyOtherConflictIsReadBackNotResent() = runTest {
        val chat = loadedChat()
        relay.failNextStream(RelayError.Server(409, "conflict", "", null, "r"))
        chat.updateDraft("Hi")
        chat.send()
        advanceUntilIdle()
        assertEquals(ChatFailure(Kind.UNKNOWN_OUTCOME, Recovery.Reconcile("Hi"), "r"), chat.now.failure)
    }

    // Outcome of a dropped turn

    @Test
    fun outcomeIsNotDecidedWhileTheRunIsStillGoing() = runTest {
        val chat = loadedChat()
        sendAndDrop(chat, "Long task")
        files.statuses = mutableListOf(running(), running(), idle())
        chat.onShown()
        runCurrent()
        assertTrue(chat.now.runsElsewhere)
        assertEquals("not given back while it may be running", "", chat.now.draft)
        assertEquals(2, relay.historyRequests.size)

        wholeHistory("user" to "Long task", "assistant" to "Finished")
        advanceUntilIdle()
        assertFalse(chat.now.runsElsewhere)
        assertEquals(listOf("Long task", "Finished"), chat.now.messages.map { it.content })
        assertEquals("", chat.now.draft)
        assertNull(chat.now.failure)
        assertEquals("nothing was sent again", 1, relay.streamTurns.size)
    }

    @Test
    fun comingBackDecidesADroppedTurnWithoutSendingIt() = runTest {
        val chat = loadedChat("user" to "Before")
        sendAndDrop(chat, "Lost")
        wholeHistory("user" to "Before")
        chat.onShown()
        advanceUntilIdle()
        assertEquals("Lost", chat.now.draft)
        assertNull(chat.now.failure)
        assertEquals(1, relay.streamTurns.size)
    }

    @Test
    fun unreadableRunStatusKeepsTheOutcomeOpen() = runTest {
        val chat = loadedChat()
        sendAndDrop(chat, "Maybe")
        files.statuses = mutableListOf(Result.failure(RelayError.Network("r", IOException("synthetic"))))
        chat.retry()
        advanceUntilIdle()
        assertEquals(Recovery.Reconcile("Maybe"), chat.now.failure?.recovery)
        assertEquals("", chat.now.draft)
        assertEquals("history alone does not decide", 2, relay.historyRequests.size)
    }

    @Test
    fun messageStoredWithOtherSpacingHasLanded() = runTest {
        val chat = loadedChat()
        sendAndDrop(chat, "Hello   there")
        wholeHistory("user" to "[today] Hello there")
        chat.retry()
        advanceUntilIdle()
        assertEquals("", chat.now.draft)
    }

    @Test
    fun shortenedHistoryIsJudgedByItsNewestMessage() = runTest {
        val chat = loadedChat("user" to "ok", "user" to "ok", "user" to "other")
        sendAndDrop(chat, "ok")
        // The Gateway dropped older messages; an older "ok" that stayed is not this turn's.
        wholeHistory("user" to "ok", "user" to "other")
        chat.retry()
        advanceUntilIdle()
        assertEquals("ok", chat.now.draft)
    }

    @Test
    fun textTypedMeanwhileIsKeptBesideTheReturnedMessage() = runTest {
        val chat = loadedChat()
        sendAndDrop(chat, "Lost")
        chat.updateDraft("New words")
        wholeHistory()
        chat.retry()
        advanceUntilIdle()
        assertEquals("Lost\n\nNew words", chat.now.draft)
    }

    @Test
    fun signOutDuringTheDecisionWritesNothing() = runTest {
        val chat = loadedChat()
        sendAndDrop(chat, "Private")
        relay.historyGate = CompletableDeferred()
        wholeHistory()
        chat.retry()
        advanceUntilIdle()
        assertEquals(1, relay.heldHistoryReads)
        chat.shutdown()
        drafts.removeAll { true }
        relay.releaseHistory()
        advanceUntilIdle()
        assertEquals("", chat.now.draft)
        assertEquals("", drafts.draft(ChatDraftStore.key(WS, KEY)))
    }

    @Test
    fun shutdownEndsTheWatchAndTheUploads() = runTest {
        val chat = loadedChat()
        files.statuses = mutableListOf(running())
        relay.history(page(END, END))
        chat.onShown()
        runCurrent()
        files.uploadGate = CompletableDeferred()
        chat.attach(listOf(FakePickedFile()))
        runCurrent()
        val reads = files.statusReads
        chat.shutdown()
        files.uploadGate!!.complete(Unit)
        advanceUntilIdle()
        assertEquals(reads, files.statusReads)
        assertTrue(chat.now.files.isEmpty())
        assertFalse(chat.now.isRunning)
        chat.attach(listOf(FakePickedFile()))
        assertTrue(chat.now.files.isEmpty())
    }

    // Relaunch and workspace switch

    @Test
    fun messageThatNeverLeftIsBackInTheComposerAfterARelaunch() = runTest {
        val chat = loadedChat()
        relay.failNextStream(RelayError.Network("r", IOException("synthetic"), mayHaveReachedServer = false))
        chat.updateDraft("Unsent")
        chat.send()
        advanceUntilIdle()
        assertEquals(Kind.OFFLINE, chat.now.failure?.kind)
        chat.updateDraft("Next")
        chat.shutdown()

        assertEquals("Unsent\n\nNext", chat().now.draft)
        assertEquals("the message is given back once", "Unsent\n\nNext", chat().now.draft)
        assertEquals(1, relay.streamTurns.size)
    }

    @Test
    fun messageOfUnknownOutcomeIsDecidedByHistoryAfterARelaunch() = runTest {
        val before = loadedChat("user" to "Same", "assistant" to "Answer")
        before.updateDraft("Same")
        before.send()
        advanceUntilIdle()
        before.shutdown()

        val lost = chat()
        lost.updateDraft("Next")
        assertFalse("the earlier message is not decided yet", lost.now.canSend)
        repeat(2) { wholeHistory("user" to "Same", "assistant" to "Answer") }
        lost.onShown()
        advanceUntilIdle()
        assertEquals("Same\n\nNext", lost.now.draft)
        assertTrue(lost.now.canSend)
        assertNull(lost.now.failure)
        assertEquals("nothing is sent again by itself", 1, relay.streamTurns.size)
    }

    @Test
    fun messageThatLandedIsNotOfferedAgainAfterARelaunch() = runTest {
        val before = loadedChat("user" to "Before")
        sendAndDrop(before, "Landed")
        before.shutdown()
        val chat = chat()
        wholeHistory("user" to "Before", "user" to "Landed", "assistant" to "Reply")
        chat.onShown()
        advanceUntilIdle()
        assertEquals("", chat.now.draft)
        assertNull(chat.now.failure)
        assertEquals(listOf("Before", "Landed", "Reply"), chat.now.messages.map { it.content })
        chat.shutdown()
        assertNull(drafts.sentTurn(ChatDraftStore.key(WS, KEY)))
    }

    @Test
    fun undecidedMessageStaysVisibleWhileTheServerCannotSay() = runTest {
        val before = loadedChat()
        sendAndDrop(before, "Maybe")
        before.shutdown()
        val chat = chat()
        wholeHistory("user" to "Older")
        files.statuses = mutableListOf(Result.failure(RelayError.Network("r", IOException("synthetic"))))
        chat.onShown()
        advanceUntilIdle()
        assertEquals(Recovery.Reconcile("Maybe"), chat.now.failure?.recovery)
        assertEquals(ChatMessage.Delivery.NOT_CONFIRMED, chat.now.messages.last().delivery)
        assertEquals("Maybe", chat.now.messages.last().content)
        chat.dismissFailure()
        chat.updateDraft("Next")
        assertTrue("the person let it go", chat.now.canSend)
    }

    @Test
    fun newChatThatWasNeverNamedSendsThePersonToTheListAfterARelaunch() = runTest {
        val before = chat(key = null)
        before.updateDraft("First words")
        before.send()
        advanceUntilIdle()
        before.shutdown()
        val chat = chat(key = null)
        assertEquals(Kind.CHECK_CHATS, chat.now.failure?.kind)
        assertEquals("", chat.now.draft)
        assertEquals(listOf("First words"), chat.now.messages.map { it.content })
        assertTrue("it is told once", chat(key = null).isUnstartedNewChat)
    }

    @Test
    fun answeredStoppedOrSignedOutTurnsLeaveNothingBehind() = runTest {
        val key = ChatDraftStore.key(WS, KEY)
        val chat = loadedChat()
        chat.updateDraft("Answered")
        chat.send()
        advanceUntilIdle()
        assertEquals("Answered", drafts.sentTurn(key)?.text)
        relay.feed(0, ChatStreamEvent.Started("run_1", KEY, "super-agent"))
        relay.feed(0, ChatStreamEvent.Completed("Reply"))
        advanceUntilIdle()
        assertNull(drafts.sentTurn(key))

        chat.updateDraft("Stopped")
        chat.send()
        advanceUntilIdle()
        relay.reply(ABORT, ChatAbortResult(true))
        chat.stop()
        assertNull(drafts.sentTurn(key))
        advanceUntilIdle()

        chat.updateDraft("Private")
        chat.send()
        advanceUntilIdle()
        chat.shutdown()
        ChatStore.removeAllDrafts(drafts)
        advanceUntilIdle()
        assertNull(drafts.sentTurn(key))
        assertEquals("", chat().now.draft)
    }

    @Test
    fun stoppingAgainNamesTheSameRun() = runTest {
        val chat = loadedChat()
        chat.updateDraft("Long")
        chat.send()
        advanceUntilIdle()
        relay.feed(0, ChatStreamEvent.Started("run_1", KEY, "super-agent"))
        advanceUntilIdle()
        relay.fail(ABORT, RelayError.Network("r", IOException("synthetic")))
        chat.stop()
        advanceUntilIdle()
        assertEquals(Kind.STOP_UNCONFIRMED, chat.now.failure?.kind)
        relay.reply(ABORT, ChatAbortResult(true))
        chat.retry()
        advanceUntilIdle()
        assertEquals(List(2) { ChatAbortRequest(KEY, "run_1") }, relay.abortRequests)
    }

    // Composer help

    @Test
    fun progressIsNamed() = runTest {
        val chat = loadedChat()
        chat.updateDraft("Hi")
        chat.send()
        advanceUntilIdle()
        assertEquals(Activity.STARTING, chat.now.activity)
        relay.feedSse(0, "event: chat.thinking\ndata: {\"content\":\"\"}\n\n")
        relay.feed(0, ChatStreamEvent.Delta("Words"))
        advanceUntilIdle()
        assertEquals(Activity.WRITING, chat.now.activity)
        chat.shutdown()
    }

    @Test
    fun quoteKeepsTheDraftAndASuggestionNeverReplacesIt() = runTest {
        val chat = loadedChat("assistant" to "Answer")
        chat.useSuggestion("Suggested")
        assertEquals("Suggested", chat.now.draft)
        chat.useSuggestion("Other")
        assertEquals("Suggested", chat.now.draft)
        chat.quote(chat.now.messages.single())
        assertEquals("> Answer\n\nSuggested", chat.now.draft)
        assertEquals("neither sends", 0, relay.streamTurns.size)
        assertEquals(ChatMessage.Delivery.STORED, chat.now.messages.single().delivery)
    }

    @Test
    fun failedReadOnReturnKeepsTheChatAndCanBeTriedAgain() = runTest {
        val chat = loadedChat("user" to "One")
        relay.fail(HISTORY, RelayError.Network("r", IOException("synthetic")))
        chat.onShown()
        advanceUntilIdle()
        assertEquals(ChatFailure(Kind.HISTORY_UNAVAILABLE, Recovery.ContinueHistory, "r"), chat.now.failure)
        assertEquals(1, chat.now.messages.size)
        relay.history(page(END, END))
        chat.retry()
        advanceUntilIdle()
        assertNull(chat.now.failure)
    }

    private companion object {
        const val WS = "ws_synthetic_0001"
        const val KEY = "agent:writer:app:direct:usr_synthetic_0001-k1"
        const val END = "end-1"
        val EVERYTHING = RelaySupports(
            sessionRunStatus = true,
            runsContinueAfterDisconnect = true,
            chatAttachments = true,
            chatFiles = true,
        )
    }
}
