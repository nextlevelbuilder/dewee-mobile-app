package com.nextlevelbuilder.dewee.chat

import com.nextlevelbuilder.dewee.core.ChatDraftStore
import com.nextlevelbuilder.dewee.core.ChatFileKind
import com.nextlevelbuilder.dewee.core.ChatFileRef
import com.nextlevelbuilder.dewee.core.ChatMessage
import com.nextlevelbuilder.dewee.core.ChatSessionList
import com.nextlevelbuilder.dewee.network.RelayError
import com.nextlevelbuilder.dewee.ui.chat.isForeignContent
import java.io.IOException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class ChatRulesTest {
    private fun state(
        vararg messages: ChatMessage,
        draft: String = "",
        sessionKey: String? = "s1",
        agentKey: String? = null,
        failure: ChatFailure? = null,
        runsElsewhere: Boolean = false,
    ) = ChatConversation.State(
        sessionKey, "", messages.toList(), ChatConversation.Phase.IDLE, failure, historyLoaded = true, draft = draft,
        agentKey = agentKey, runsElsewhere = runsElsewhere,
    )

    private fun answer(text: String, files: List<ChatFileRef> = emptyList(), delivery: ChatMessage.Delivery = ChatMessage.Delivery.STORED) =
        ChatMessage("m", ChatMessage.Role.ASSISTANT, text, delivery, files)

    // Consent storage

    @Test
    fun consentIsPerServerAndWorkspaceAndEndsWithTheSignIn() {
        val storage = MemoryConsent()
        val store = AiConsentStore("https://a.example", storage)
        assertFalse(store.isAllowed("w1"))
        store.setAllowed("w1", true)
        assertTrue("it survives a relaunch", AiConsentStore("https://a.example", storage).isAllowed("w1"))
        assertFalse(store.isAllowed("w2"))
        assertFalse(AiConsentStore("https://b.example", storage).isAllowed("w1"))
        store.setAllowed("w1", false)
        assertFalse(store.isAllowed("w1"))
        store.setAllowed("w1", true)
        store.removeAll()
        assertTrue(storage.keys.isEmpty())
    }

    // Agents

    @Test
    fun agentIsNamedOnlyWhenItIsKnown() {
        val ready = ChatStore.Agents.Ready(SOME_AGENTS)
        val session = FakeChatRelay.fixture("fixtures/http/sessions-ok.json", ChatSessionList.serializer()).sessions.first()
        assertEquals(ChatAgent.Super, ChatAgent.of(state(sessionKey = null), null, ChatStore.Agents.Loading))
        assertEquals(ChatAgent.Named("Writer"), ChatAgent.of(state(agentKey = "writer"), null, ready))
        assertEquals("a blank name falls back to the key", ChatAgent.Named("quiet"), ChatAgent.of(state(agentKey = "quiet"), null, ready))
        assertEquals(ChatAgent.Super, ChatAgent.of(state(), session.copy(agentKey = "super-agent"), ready))
        assertEquals(ChatAgent.Unknown, ChatAgent.of(state(), session.copy(agentKey = "gone"), ready))
        assertEquals(ChatAgent.Unknown, ChatAgent.of(state(), null, ready))
        assertEquals(listOf("writer", "quiet"), ChatAgent.choices(ready).map { it.key })
    }

    @Test
    fun agentListFailureCanBeReadAgainAndIsForgottenOnShutdown() = runTest {
        var fails = true
        val tools = chatTools("ws", readAgents = {
            if (fails) throw RelayError.Network("req", IOException("synthetic"))
            SOME_AGENTS
        })
        val scope = CoroutineScope(SupervisorJob() + StandardTestDispatcher(testScheduler))
        val store = ChatStore("ws", FakeChatRelay(), ChatDraftStore(null), scope, tools)
        store.loadAgents()
        advanceUntilIdle()
        assertEquals(ChatStore.Agents.Failed("req"), store.agents.value)
        fails = false
        store.loadAgents()
        advanceUntilIdle()
        assertEquals(ChatStore.Agents.Ready(SOME_AGENTS), store.agents.value)
        store.shutdown()
        assertEquals(ChatStore.Agents.Loading, store.agents.value)
    }

    // Suggestions

    @Test
    fun emptyChatOffersStartersForItsAgent() {
        assertTrue(ChatSuggestion.PLAN_MY_DAY in ChatSuggestion.offers(state(), isSuperAgent = true))
        val other = ChatSuggestion.offers(state(), isSuperAgent = false)
        assertTrue(ChatSuggestion.WHAT_CAN_YOU_DO in other && ChatSuggestion.SET_UP_A_ROUTINE !in other)
    }

    @Test
    fun followUpsComeFromTheLastAnswer() {
        fun offers(message: ChatMessage) = ChatSuggestion.offers(state(message), isSuperAgent = true)
        assertEquals(listOf(ChatSuggestion.WHAT_NEXT), offers(answer("Short.")))
        assertEquals(listOf(ChatSuggestion.EXPLAIN_THE_CODE, ChatSuggestion.WHAT_NEXT), offers(answer("```\nx\n```")))
        val file = ChatFileRef("p", "a.pdf", "application/pdf", ChatFileKind.DOCUMENT)
        assertEquals(ChatSuggestion.SUMMARIZE_THE_FILE, offers(answer("Here", listOf(file))).first())
        val long = offers(answer("word ".repeat(200)))
        assertEquals(listOf(ChatSuggestion.MAKE_IT_SHORTER, ChatSuggestion.TURN_INTO_STEPS, ChatSuggestion.WHAT_NEXT), long)
        assertFalse(ChatSuggestion.TURN_INTO_STEPS in offers(answer("- item " + "word ".repeat(200))))
        assertTrue(offers(answer("Partial", delivery = ChatMessage.Delivery.STOPPED)).isEmpty())
    }

    @Test
    fun nothingIsSuggestedWhileThereIsSomethingToDealWith() {
        val failure = ChatFailure(ChatFailure.Kind.OFFLINE, ChatFailure.Recovery.None, null)
        assertTrue(ChatSuggestion.offers(state(draft = "x"), true).isEmpty())
        assertTrue(ChatSuggestion.offers(state(failure = failure), true).isEmpty())
        assertTrue(ChatSuggestion.offers(state(runsElsewhere = true), true).isEmpty())
    }

    // Quotes

    @Test
    fun quoteMarksEveryLineAndCutsLongOnes() {
        assertEquals("> a\n>\n> b\n\nmine", ChatQuote.into("mine", "a\n\nb\n"))
        assertEquals("mine", ChatQuote.into("mine", "  "))
        val cut = ChatQuote.into("", "word ".repeat(1_000)).trim()
        assertTrue(cut.length <= ChatQuote.MAXIMUM_LENGTH + 3)
        assertTrue(cut.endsWith("word…"))
        val emoji = ChatQuote.into("", "a" + "\uD83D\uDE00".repeat(1_000)).trim()
        assertFalse("no half character", emoji.dropLast(1).last().isHighSurrogate())
    }

    // Report

    private val labels = AnswerReport.Labels("Report", "Problem: harmful", "Details:", "The answer:", "App 1.0, Android 16")

    @Test
    fun reportHoldsOnlyWhatThePersonSwitchedOn() {
        val report = AnswerReport.about("Secret answer")
        assertFalse("a reason comes first", report.isReady)
        val plain = report.copy(reason = AnswerReport.Reason.HARMFUL)
        assertTrue(plain.isReady)
        assertEquals("Report\n\nProblem: harmful", plain.text(labels))
        assertEquals(
            "Report\n\nProblem: harmful\n\nDetails:\nBad advice\n\nThe answer:\nSecret answer\n\nApp 1.0, Android 16",
            plain.copy(note = " Bad advice ", includeAnswer = true, includeAppDetails = true).text(labels),
        )
    }

    @Test
    fun longAnswerIsCutAndTheAddressCarriesNothing() {
        assertEquals(AnswerReport.ANSWER_MAX + 1, AnswerReport.about("x".repeat(20_000)).answer.length)
        assertEquals("https://dewee.sh/contact", AnswerReport.SUPPORT_PAGE)
    }

    // Picked addresses

    @Test
    fun pickedAddressMustBeAnotherAppsContent() {
        val app = "com.example.app"
        assertTrue(isForeignContent("content", "media", app))
        assertTrue(isForeignContent("content", "com.example.application.files", app))
        assertFalse(isForeignContent("file", "media", app))
        assertFalse(isForeignContent("content", "$app.files", app))
        assertFalse(isForeignContent("content", "10@$app.files", app))
        assertFalse(isForeignContent("content", null, app))
    }
}
