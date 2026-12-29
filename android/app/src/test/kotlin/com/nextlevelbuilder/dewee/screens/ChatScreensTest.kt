package com.nextlevelbuilder.dewee.screens

import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import com.nextlevelbuilder.dewee.R
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ChatScreensTest : ScreenTest() {
    @Test
    fun nothingTypedIsSentBeforeThePersonAgrees() {
        show(Scene.AI_CONSENT)
        with {
            sees(R.string.chat_consent_workspace, sample.home)
            assertTrue(server.sent("POST chat/stream").isEmpty())
        }
    }

    @Test
    fun decliningSendsNothingAndKeepsTheText() {
        show(Scene.AI_CONSENT)
        with {
            tap(R.string.chat_consent_not_now)
            sees(question)
            assertTrue(server.sent("POST chat/stream").isEmpty())
            assertFalse(graph.aiConsent.isAllowed(SampleWorkspace.HOME))
        }
    }

    @Test
    fun agreeingSendsTheMessageOnceAndIsNotAskedAgain() {
        robot.sample.answerWith(robot.server, "Both can deliver in week 2.")
        show(Scene.AI_CONSENT)
        with {
            tap(R.string.chat_consent_allow_send)
            sees("Both can deliver in week 2.")
            assertEquals(question, server.sent("POST chat/stream").single().text("message"))
            send("Thanks")
            waitFor("the second message") { server.sent("POST chat/stream").size == 2 }
            doesNotSee(R.string.chat_consent_title)
        }
    }

    @Test
    fun chatListNamesEveryChatAndOpensTheChosenOne() {
        show(Scene.CHATS)
        with {
            sample.titles.filter { it.isNotEmpty() }.forEach { sees(it) }
            tapRow(sample.titles.first())
            sees(sample.lastWordsOfAnswer)
            assertEquals(sample.chat, server.sent("POST chat/history").first().text("session_key"))
        }
    }

    @Test
    fun answerIsShownFormattedAndNotAsSource() {
        show(Scene.CONVERSATION)
        with {
            sees("Week 51 in short")
            sees("Oak shelf")
            sees("Friday's figures are not final yet.")
            sees(sample.reportFile)
            listOf("## ", "**12%**", "| ---", "[!WARNING]", "](https").forEach { doesNotSee(it) }
        }
    }

    @Test
    fun replyInProgressCanBeStopped() {
        show(Scene.REPLYING)
        with {
            tap(R.string.chat_stop)
            waitFor("the stop") { server.sent("POST chat/abort").size == 1 }
        }
    }

    @Test
    fun newWordsDoNotPullBackAPersonWhoSwipesToOlderMessages() {
        with {
            val reply = sample.reply((1..60).joinToString("\n\n") { "Line $it of the answer." }, Answer.Events.End.OPEN)
            server.on("POST chat/stream") { reply }
            openConversation()
            send(question)
            waitUntilThere("Line 60 of the answer.")
            assertFalse("the end is followed", hasButton(R.string.chat_jump_to_latest))
            flingToOlderMessages { frame -> if (frame % 5 == 0) reply.later += event("message.delta", "delta" to "\n\nMore $frame.") }
            assertTrue("the person stays where they swiped to", hasButton(R.string.chat_jump_to_latest))
            tap(R.string.chat_jump_to_latest)
            reply.later += event("message.delta", "delta" to "\n\nThe very last words.")
            waitUntilThere("The very last words.")
            assertFalse("the end is followed again", hasButton(R.string.chat_jump_to_latest))
        }
    }

    @Test
    fun draggingPastTheOldestMessageStaysThere() = dragStaysAwayFromTheEnd(20_000f)

    @Test
    fun aFingerThatRollsBackBeforeLiftingDoesNotReturnToTheEnd() = dragStaysAwayFromTheEnd(900f, -60f)

    private fun dragStaysAwayFromTheEnd(vararg steps: Float) = with {
        sample.answerWith(server, (1..60).joinToString("\n\n") { "Line $it of the answer." })
        openConversation()
        send(question)
        waitFor("the answer") { server.sent("POST chat/history").size > 2 }
        if (hasButton(R.string.chat_jump_to_latest)) tap(R.string.chat_jump_to_latest)
        waitUntilThere("Line 60 of the answer.")
        assertFalse("the chat is at its end", hasButton(R.string.chat_jump_to_latest))
        dragMessages(*steps)
        assertTrue("the person stays where they dragged to", hasButton(R.string.chat_jump_to_latest))
    }

    @Test
    fun refusedFileKeepsTheMessageBackUntilItIsRemoved() {
        show(Scene.ATTACHMENTS)
        with {
            sees(R.string.chat_files_blocked)
            button(R.string.chat_send).assertIsNotEnabled()
            assertEquals(2, server.sent("POST chat/media").size)
            assertTrue(server.sent("POST chat/stream").isEmpty())
        }
    }

    @Test
    fun messageThatNeverLeftSaysNotSentAndGoesOutOnRequest() {
        show(Scene.SEND_FAILED)
        with {
            sees(R.string.chat_not_sent)
            doesNotSee(R.string.chat_not_confirmed)
            assertEquals(1, server.sent("POST chat/stream").size)
            sample.answerWith(server, "Both can deliver in week 2.")
            tap(R.string.chat_retry_send)
            sees("Both can deliver in week 2.")
            doesNotSee(R.string.chat_not_sent)
            assertEquals(listOf(question, question), server.sent("POST chat/stream").map { it.text("message") })
        }
    }

    @Test
    fun messagesThatDidNotArriveWaitAboveTheComposerUntilThePersonDecides() {
        show(Scene.MESSAGES_RETURNED)
        with {
            sees(question)
            sees(secondQuestion)
            assertEquals(2, server.sent("POST chat/stream").size)
            tap(R.string.chat_file_remove)
            doesNotSee(question)
            tap(R.string.chat_returned_use)
            doesNotSee(R.string.chat_returned)
            sees(secondQuestion)
            assertEquals("nothing goes out by itself", 2, server.sent("POST chat/stream").size)
        }
    }

    @Test
    fun messageWithUnknownOutcomeIsCheckedAndNeverSentAgainByItself() {
        show(Scene.SEND_UNCONFIRMED)
        with {
            sees(R.string.chat_not_confirmed)
            assertFalse(hasButton(R.string.chat_retry_send))
            val readsBefore = server.sent("POST chat/history").size
            tap(R.string.chat_retry_check)
            waitFor("a read of the chat") { server.sent("POST chat/history").size > readsBefore }
            assertEquals(1, server.sent("POST chat/stream").size)
        }
    }

    @Test
    fun switchingTheWorkspaceShowsNothingOfTheOneBefore() {
        show(Scene.WORKSPACE_MENU)
        with {
            tapRow(sample.other)
            sees(R.string.workspace_switch, sample.other)
            waitFor("the chats of the other workspace") { server.sent("GET sessions").any { it.workspaceId == SampleWorkspace.OTHER } }
            sample.titles.filter { it.isNotEmpty() }.forEach { doesNotSee(it) }
        }
    }

    @Test
    fun withoutAConnectionTheAppSaysSoAndTriesAgainOnRequest() {
        show(Scene.OFFLINE)
        with {
            sees(R.string.state_offline_body)
            server.isOffline = false
            tap(R.string.action_retry)
            sees(sample.titles.first())
        }
    }

    @Test
    fun emptyMessageCannotBeSent() {
        show(Scene.CONVERSATION)
        with {
            button(R.string.chat_send).assertIsNotEnabled()
            type(R.string.chat_message_label, question)
            button(R.string.chat_send).assertIsEnabled()
        }
    }

    @Test
    fun aSetupAnswerIsSentOnceAndHandedToTheAgentWithoutAMessage() {
        val respond = "POST actions/${SampleWorkspace.ACTION}/respond"
        robot.server.on(respond) {
            robot.sample.actions = listOf(robot.sample.choiceCard(status = "resolved"))
            Answer.ok(
                obj(
                    "action" to robot.sample.actions.single(),
                    "replayed" to false,
                    "continuation" to obj("session_key" to robot.sample.chat, "agent_key" to "super-agent", "setup_action_id" to SampleWorkspace.ACTION),
                ),
            )
        }
        robot.sample.answerWith(robot.server, "Noted.")
        show(Scene.SETUP_CHOICE)
        with {
            tap(t("Friendly", "Thân thiện"))
            tap(R.string.setup_send_answer)
            waitFor("the hand-over") { server.sent("POST chat/stream").size == 1 }
            sees(R.string.setup_answered)
            assertEquals(1, server.sent(respond).size)
            val turn = server.sent("POST chat/stream").single()
            assertEquals(SampleWorkspace.ACTION, turn.text("setup_action_id"))
            assertEquals(null, turn.text("message"))
        }
    }

    @Test
    fun aCommandRunsOnlyAfterItIsConfirmedAgain() {
        show(Scene.SETUP_COMMAND)
        with {
            val respond = "POST actions/${SampleWorkspace.ACTION}/respond"
            tap(R.string.setup_run_command)
            sees(R.string.setup_run_title)
            assertTrue(server.sent(respond).isEmpty())
            tap(R.string.setup_not_now)
            assertTrue(server.sent(respond).isEmpty())
        }
    }

    @Test
    fun aSecretIsNeverTypedInTheApp() {
        show(Scene.SETUP_SECRET)
        with {
            sees(R.string.setup_secret)
            doesNotSee(R.string.setup_send_answer)
        }
    }

    @Test
    fun aRunLostFromSightSaysHowItEndedAndSendsNothingAgain() {
        show(Scene.RUN_ENDED)
        with {
            assertEquals(1, server.sent("POST chat/stream").size)
        }
    }
}
