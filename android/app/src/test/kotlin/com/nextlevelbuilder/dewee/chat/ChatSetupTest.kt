package com.nextlevelbuilder.dewee.chat

import com.nextlevelbuilder.dewee.ui.chat.setupCardActions
import com.nextlevelbuilder.dewee.chat.FakeChatRelay.Companion.HISTORY
import com.nextlevelbuilder.dewee.core.ChatDraftStore
import com.nextlevelbuilder.dewee.core.ChatMediaRef
import com.nextlevelbuilder.dewee.core.ChatMessage
import com.nextlevelbuilder.dewee.core.ChatSessionStatus
import com.nextlevelbuilder.dewee.core.ChatStreamEvent
import com.nextlevelbuilder.dewee.core.RecoveryAction
import com.nextlevelbuilder.dewee.core.RelayJson
import com.nextlevelbuilder.dewee.core.RelaySupports
import com.nextlevelbuilder.dewee.core.SessionLastRun
import com.nextlevelbuilder.dewee.core.SetupAction
import com.nextlevelbuilder.dewee.core.SetupActionList
import com.nextlevelbuilder.dewee.core.SetupContinuation
import com.nextlevelbuilder.dewee.core.SetupRespondResult
import com.nextlevelbuilder.dewee.core.SetupResponse
import com.nextlevelbuilder.dewee.network.RelayError
import com.nextlevelbuilder.dewee.network.SetupActionsRelay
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
import kotlinx.serialization.json.JsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Setup cards of a chat, their hand-over turn, and how a run that was not seen to its end ended. */
@OptIn(ExperimentalCoroutinesApi::class)
class ChatSetupTest {
    private val relay = FakeChatRelay()
    private val files = FakeChatFiles()
    private val cards = FakeCards()
    private val drafts = ChatDraftStore(null)

    private class FakeCards : SetupActionsRelay {
        var list: List<SetupAction> = emptyList()
        var listFailure: RelayError? = null
        val answers = mutableListOf<SetupResponse>()
        var onRespond: suspend (String) -> SetupRespondResult = { error("no answer set") }

        override suspend fun setupActions(workspaceId: String, sessionKey: String): SetupActionList {
            listFailure?.let { throw it }
            return SetupActionList(list)
        }

        override suspend fun respondSetupAction(workspaceId: String, actionId: String, response: SetupResponse): SetupRespondResult {
            answers += response
            return onRespond(actionId)
        }
    }

    private fun card(status: String = "pending", owed: Boolean = false, key: String = KEY) = SetupAction(
        schema = "dewee.ui-action.v1",
        id = ID,
        kind = "choice_request",
        status = status,
        title = "Which tone?",
        payload = RelayJson.json.decodeFromString(JsonObject.serializer(), """{"options":[{"id":"a","label":"A"}]}"""),
        createdAt = "2026-01-01T00:00:00Z",
        expiresAt = "2999-01-01T00:00:00Z",
        sessionKey = key,
        attemptCount = 0,
        continuationOwed = owed,
    )

    private fun taken() {
        cards.onRespond = {
            cards.list = listOf(card("resolved", owed = true))
            SetupRespondResult(card("resolved"), replayed = false, SetupContinuation(KEY, "helper", ID))
        }
    }

    private fun TestScope.chat(agreed: Boolean = true): ChatConversation {
        val base = chatTools(WS, files, agreed, RelaySupports(sessionRunStatus = true, sessionLastRun = true, setupActions = true))
        val setup = SetupTools(
            relay = cards,
            access = { SetupAccess.ON },
            isManager = { true },
            consoleOrigin = { "https://console.example.com" },
            upload = { ChatMediaRef("uploads/1", it.fileName) },
            canUpload = { true },
        )
        val tools = ChatTools(base.files, base.consent, base.fileCache, base.supports, base.readAgents, setup)
        val scope = CoroutineScope(SupervisorJob() + StandardTestDispatcher(testScheduler))
        val chat = ChatConversation(WS, KEY, "", relay, drafts, scope, tools)
        relay.reply(HISTORY, com.nextlevelbuilder.dewee.core.ChatHistoryPage("s", "0", "0", false, emptyList()))
        runTestLoad(chat)
        return chat
    }

    private fun TestScope.runTestLoad(chat: ChatConversation) {
        chat.onShown()
        runCurrent()
        chat.onHidden()
    }

    @Test
    fun anAnswerIsSentOnceAndHandedToTheAgentWithoutAMessage() = runTest {
        cards.list = listOf(card())
        val chat = chat()
        assertEquals(listOf(ID), chat.setup.state.value.cards.map { it.id })
        taken()
        chat.setup.respond(ID, SetupResponse(selected = listOf("a")))
        chat.setup.respond(ID, SetupResponse(selected = listOf("a")))
        runCurrent()
        assertEquals(1, cards.answers.size)
        val turn = relay.streamTurns.single()
        assertNull(turn.message)
        assertEquals(ID, turn.setupActionId)
        assertEquals("helper", turn.agentKey)
        assertEquals(ID, chat.setup.state.value.handingOver)
        assertEquals(listOf(ChatMessage.Role.ASSISTANT), chat.state.value.messages.map { it.role })

        cards.list = listOf(card("resolved"))
        relay.feed(0, ChatStreamEvent.Completed("Noted.", emptyList()))
        relay.finish(0)
        relay.reply(HISTORY, com.nextlevelbuilder.dewee.core.ChatHistoryPage("s", "0", "0", false, emptyList()))
        runCurrent()
        assertNull(chat.setup.state.value.handingOver)
        assertNull(chat.state.value.failure)
    }

    @Test
    fun aRefusedHandOverIsOfferedOnlyWhileTheListSaysItIsOwed() = runTest {
        cards.list = listOf(card())
        val chat = chat()
        taken()
        relay.failNextStream(RelayError.Server(409, "conflict", "", null, "req", "continuation_sent"))
        cards.onRespond = {
            cards.list = listOf(card("resolved"))
            SetupRespondResult(card("resolved"), replayed = true, SetupContinuation(KEY, "helper", ID))
        }
        chat.setup.respond(ID, SetupResponse(selected = listOf("a")))
        runCurrent()
        assertNull(chat.state.value.failure)
        assertEquals(ChatConversation.Phase.IDLE, chat.state.value.phase)
        assertEquals(false, chat.setup.state.value.cards.single().continuationOwed)
        chat.setup.handOverAgain(ID)
        runCurrent()
        assertEquals(1, relay.streamTurns.size)
    }

    @Test
    fun anAnswerOfUnknownOutcomeIsReadBackAndNeverSentAgainByItself() = runTest {
        cards.list = listOf(card())
        val chat = chat()
        cards.onRespond = { throw RelayError.Network("req", IOException()) }
        chat.setup.respond(ID, SetupResponse(selected = listOf("a")))
        runCurrent()
        assertEquals(ChatSetup.Answer.Failed(ChatSetup.Problem.UNKNOWN, "req"), chat.setup.state.value.answers[ID])
        assertEquals(1, cards.answers.size)
        assertTrue(relay.streamTurns.isEmpty())
    }

    @Test
    fun aConsoleLinkIsTakenOnlyFromTheServersConsole() {
        val origin = "https://console.example.com"
        assertEquals("$origin/secrets", ChatSetup.trustedConsoleUrl("$origin/secrets", origin))
        assertNull(ChatSetup.trustedConsoleUrl("https://console.example.com.evil.test/secrets", origin))
        assertNull(ChatSetup.trustedConsoleUrl("$origin\\@evil.test/", origin))
        assertNull(ChatSetup.trustedConsoleUrl("$origin/secrets", null))
    }

    @Test
    fun theListIsReadAgainOnlyWhileACardWaitsOnAShownChat() = runTest {
        cards.list = listOf(card())
        val chat = chat()
        chat.setup.onShown()
        runCurrent()
        cards.list = listOf(card("resolved"))
        advanceTimeBy(ChatSetup.OPEN_CARD_RECHECK)
        runCurrent()
        assertTrue(chat.setup.state.value.cards.isEmpty())
        cards.list = listOf(card())
        advanceUntilIdle()
        assertTrue("nothing waits, so nothing polls", chat.setup.state.value.cards.isEmpty())
    }

    @Test
    fun aCardOfAnotherChatIsNeverShown() = runTest {
        cards.list = listOf(card(key = "agent:helper:app:direct:other"))
        assertTrue(chat().setup.state.value.cards.isEmpty())
    }

    @Test
    fun nothingIsAnsweredBeforeThePersonAgreed() = runTest {
        cards.list = listOf(card())
        val chat = chat(agreed = false)
        taken()
        chat.whenAllowed { chat.setup.respond(ID, SetupResponse(selected = listOf("a"))) }
        runCurrent()
        assertTrue(cards.answers.isEmpty())
        assertEquals(ChatConversation.ConsentRequest.ANSWER, chat.state.value.consentRequest)
        chat.allowConsent()
        runCurrent()
        assertEquals(1, cards.answers.size)
    }

    @Test
    fun aRunLostFromSightIsSaidToHaveEndedOnlyByItsOwnId() = runTest {
        val chat = chat()
        files.statuses = mutableListOf(
            Result.success(ChatSessionStatus(false, null, SessionLastRun("other", SessionLastRun.Outcome.COMPLETED, null, RecoveryAction.UNKNOWN))),
        )
        chat.updateDraft("Hello")
        chat.send()
        runCurrent()
        relay.feed(0, ChatStreamEvent.Started("run_1", KEY, "helper"))
        relay.finish(0)
        relay.reply(HISTORY, com.nextlevelbuilder.dewee.core.ChatHistoryPage("s", "0", "0", false, emptyList()))
        runCurrent()
        chat.retry()
        runCurrent()
        assertNull(chat.state.value.runEnd)

        files.statuses = mutableListOf(
            Result.success(ChatSessionStatus(false, null, SessionLastRun("run_2", SessionLastRun.Outcome.FAILED, null, RecoveryAction.RETRY))),
        )
        relay.reply(HISTORY, com.nextlevelbuilder.dewee.core.ChatHistoryPage("s", "0", "0", false, emptyList()))
        chat.send()
        runCurrent()
        relay.feed(1, ChatStreamEvent.Started("run_2", KEY, "helper"))
        relay.finish(1)
        runCurrent()
        chat.retry()
        runCurrent()
        assertEquals(SessionLastRun.Outcome.FAILED, chat.state.value.runEnd?.outcome)
    }

    private companion object {
        const val WS = "ws_1"
        const val KEY = "agent:helper:app:direct:1"
        const val ID = "00000000-0000-4000-8000-0000000000a1"
    }

    @Test
    fun aRetriedCardFileWaitsForConsentAgain() = runTest {
        val chat = chat(agreed = false)
        setupCardActions(chat, { true }, {}).onRetryFile(ID, 1)
        assertEquals(ChatConversation.ConsentRequest.ANSWER, chat.state.value.consentRequest)
    }

    @Test
    fun anOlderSignInIsToldToSignInEvenWhenNoCardWasStreamed() = runTest {
        val tools = SetupTools(cards, { SetupAccess.SIGN_IN }, { true }, { null }, { ChatMediaRef("uploads/1", it.fileName) }, { true })
        val scope = CoroutineScope(SupervisorJob() + StandardTestDispatcher(testScheduler))
        val setup = ChatSetup(WS, tools, scope, { KEY }, { false })
        setup.onShown()
        runCurrent()
        assertTrue(setup.state.value.needsSignIn)
    }
}
