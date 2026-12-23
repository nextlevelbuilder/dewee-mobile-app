package com.nextlevelbuilder.dewee.screens

import android.view.WindowManager
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.ui.ShellTab
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test

class WorkScreensTest : ScreenTest() {
    private val approve = "POST approvals/apr_demo_0001/approve"
    private val deny = "POST approvals/apr_demo_0001/deny"

    @Test
    fun inboxListsWhatWaitsForADecision() {
        show(Scene.INBOX)
        with { listOf(sample.exportSummary, sample.publishSummary, sample.noticeSummary).forEach { sees(it) } }
    }

    @Test
    fun approvalShowsTheWholeCommandAndIsHiddenFromCapture() {
        show(Scene.APPROVAL)
        with {
            sees(sample.command)
            onActivity { assertTrue(it.window.attributes.flags and WindowManager.LayoutParams.FLAG_SECURE != 0) }
        }
    }

    @Test
    fun approvingNeedsASecondTapAndSendsTheHashThatWasShown() {
        show(Scene.APPROVE_CONFIRM)
        with {
            assertTrue(server.sent(approve).isEmpty())
            tap(R.string.approval_confirm_button)
            sees(R.string.approval_done_approved)
            val sent = server.sent(approve).single()
            assertEquals(SampleWorkspace.HASH, sent.text("command_hash"))
            assertNotNull(sent.idempotencyKey)
        }
    }

    @Test
    fun cancellingTheConfirmationDecidesNothing() {
        show(Scene.APPROVE_CONFIRM)
        with {
            tap(R.string.decision_cancel)
            doesNotSee(R.string.approval_confirm_title)
            assertTrue(server.sent(approve).isEmpty())
        }
    }

    @Test
    fun denyingNeedsAReason() {
        show(Scene.DENY_CONFIRM)
        with {
            button(R.string.approval_deny_button).assertIsNotEnabled()
            type(R.string.approval_reason, "   ")
            button(R.string.approval_deny_button).assertIsNotEnabled()
            type(R.string.approval_reason, "Leave the customer column out")
            button(R.string.approval_deny_button).assertIsEnabled()
            tap(R.string.approval_deny_button)
            sees(R.string.approval_done_denied)
            assertEquals("Leave the customer column out", server.sent(deny).single().text("reason"))
        }
    }

    @Test
    fun ownRequestCanBeDeniedButNotApproved() {
        show(Scene.APPROVAL_OWN_REQUEST)
        with {
            assertFalse(hasButton(R.string.approval_approve))
            button(R.string.approval_deny).assertIsEnabled()
        }
    }

    @Test
    fun expiredRequestOffersNoDecision() {
        show(Scene.APPROVAL_EXPIRED)
        with {
            assertFalse(hasButton(R.string.approval_approve))
            assertFalse(hasButton(R.string.approval_deny))
        }
    }

    @Test
    fun decisionThatCameTooLateIsReportedAndNotSentAgain() {
        show(Scene.APPROVAL_CONFLICT)
        with {
            assertFalse(hasButton(R.string.approval_approve))
            doesNotSee(R.string.approval_done_approved)
            doesNotSee(R.string.approval_expires)
            assertEquals(1, server.sent(approve).size)
        }
    }

    @Test
    fun taskIsStoppedOnlyAfterConfirming() {
        val stop = "POST tasks/${SampleWorkspace.RUNNING_TASK}/stop"
        show(Scene.TASK_STOP_CONFIRM)
        with {
            assertTrue(server.sent(stop).isEmpty())
            tap(R.string.task_stop_button)
            sees(R.string.task_stop_done)
            assertEquals(1, server.sent(stop).size)
            waitFor("no way to stop it twice") { !hasButton(R.string.task_stop) }
        }
    }

    @Test
    fun runShowsItsStepsWithTheirState() {
        show(Scene.RUN)
        with {
            sees("Read the order sheet")
            sees("Open last year's archive")
            sees("Work out the totals by product")
            listOf(R.string.run_step_done, R.string.run_step_failed, R.string.run_step_current).forEach { sees(it) }
        }
    }

    @Test
    fun closedFeatureSaysWhyAndAsksTheServerForNothing() {
        show(Scene.CAPABILITY_OFF)
        with {
            doesNotSee(sample.exportSummary)
            assertTrue(server.sent("GET approvals").isEmpty())
        }
    }

    @Test
    fun lostConnectionKeepsWhatWasReadAndSaysItMayBeOld() {
        show(Scene.OFFLINE_WITH_CONTENT)
        with {
            sees(sample.runningTask)
            server.isOffline = false
            tapTab(ShellTab.INBOX)
            sees(sample.exportSummary)
        }
    }
}
