package com.nextlevelbuilder.dewee.screens

import com.nextlevelbuilder.dewee.R
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test

class AutomationScreensTest : ScreenTest() {
    @Test
    fun everythingIsPausedOnlyAfterConfirmingAndCanBeResumed() {
        show(Scene.AUTOMATION_PAUSE_CONFIRM)
        with {
            assertTrue(server.sent("POST automation/pause-all").isEmpty())
            tap(R.string.automation_pause)
            sees(R.string.automation_paused)
            assertNotNull(server.sent("POST automation/pause-all").single().idempotencyKey)
            tap(R.string.automation_resume)
            tap(R.string.automation_resume)
            sees(R.string.automation_running)
            assertEquals(1, server.sent("POST automation/resume").size)
        }
    }

    @Test
    fun aServerWithoutTheControlShowsNoWayToIt() {
        with {
            server.on("GET meta") { Answer.ok(obj("contract_version" to "2026-12-03", "sign_in" to obj("authorize_path" to "/a"), "console_origin" to null)) }
        }
        show(Scene.CHATS)
        with {
            doesNotSee(R.string.automation_entry)
            assertTrue(server.sent("GET automation/status").isEmpty())
        }
    }

    @Test
    fun theConsentQuestionNamesTheProcessorAndItsFallback() {
        show(Scene.AI_CONSENT)
        with {
            sees(R.string.chat_consent_processor, "Anthropic")
            sees(R.string.chat_consent_processor_fallback, "OpenAI")
        }
    }
}
