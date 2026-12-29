package com.nextlevelbuilder.dewee.screens

import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import com.nextlevelbuilder.dewee.R
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test

class MoreScreensTest : ScreenTest() {
    @Test
    fun moreLeadsToEverySettingAPersonNeeds() {
        show(Scene.MORE)
        with {
            listOf(R.string.more_search, R.string.more_usage, R.string.more_devices, R.string.more_privacy, R.string.more_delete_account, R.string.more_sign_out)
                .forEach { sees(it) }
        }
    }

    @Test
    fun usageShowsSpendCapsAndLimits() {
        show(Scene.USAGE)
        with {
            sees("18.42")
            sees(sample.bookkeeper)
            sees(R.string.more_quota_limits)
        }
    }

    @Test
    fun accessIsRevokedOnceAndOnlyAfterConfirming() {
        val revoke = "POST devices/grants/${SampleWorkspace.GRANT}/revoke"
        show(Scene.REVOKE_CONFIRM)
        with {
            assertTrue(server.sent(revoke).isEmpty())
            tap(R.string.more_revoke_confirm)
            sees(R.string.more_revoked_title)
            assertNotNull(server.sent(revoke).single().idempotencyKey)
        }
    }

    @Test
    fun keepingAccessRevokesNothing() {
        show(Scene.REVOKE_CONFIRM)
        with {
            tap(R.string.more_revoke_keep)
            sees(sample.browser)
            assertTrue(server.sent.none { it.path.endsWith("/revoke") })
        }
    }

    @Test
    fun accountIsDeletedOnlyWithProofAndAgreementAndThenSignedOut() {
        show(Scene.ACCOUNT_DELETION)
        with {
            button(R.string.more_deletion_send_code).assertIsEnabled()
            tap(R.string.more_deletion_send_code)
            waitFor("the code") { server.sent("POST account/deletion/code").size == 1 }
            type(R.string.more_deletion_code, "123456")
            button(R.string.more_delete_account).assertIsNotEnabled()
            tap(R.string.more_deletion_agree, sample.home)
            tap(R.string.more_delete_account)
            sees(R.string.more_deletion_confirm_title)
            assertTrue(server.sent("POST account/deletion").isEmpty())
            tap(R.string.more_delete_account)
            sees(R.string.signin_deletion_scheduled)
            sees(R.string.signin_button)
            val sent = server.sent("POST account/deletion").single()
            assertEquals("123456", sent.text("code"))
            assertEquals(listOf(SampleWorkspace.HOME), sent.json().getValue("confirm_workspace_ids").jsonArray.map { it.jsonPrimitive.content })
        }
    }

    @Test
    fun blockedDeletionNamesTheReasonAndOffersNoSubmit() {
        show(Scene.ACCOUNT_DELETION_BLOCKED)
        with {
            sees(R.string.more_deletion_blocked_transfer)
            doesNotSee(R.string.more_deletion_proof_title)
            assertFalse(hasButton(R.string.more_deletion_send_code))
        }
    }

    @Test
    fun searchShowsHitsAndSaysWhatIsClosed() {
        show(Scene.SEARCH)
        with {
            assertEquals(sample.searchWord, server.sent("POST search").last().text("q"))
            tapRow(sample.runningTask)
            sees(R.string.task_stop)
        }
    }

    @Test
    fun runningWorkIsInterruptedOnlyAfterConfirming() {
        val stop = "POST devboxes/${SampleWorkspace.uuid(93)}/stop"
        show(Scene.DEVBOX_INTERRUPT_CONFIRM)
        with {
            assertEquals(null, server.sent(stop).single().json()["interrupt_tasks"])
            tap(R.string.devbox_keep_running)
            sees(R.string.devbox_note_kept)
            assertEquals(1, server.sent(stop).size)
        }
    }

    @Test
    fun aSleepingDevBoxIsWokenWithTheRevisionThatWasRead() {
        show(Scene.DEVBOX_ASLEEP)
        with {
            tap(R.string.devbox_wake)
            sees(R.string.devbox_note_on)
            val sent = server.sent("POST devboxes/${SampleWorkspace.uuid(94)}/wake").single()
            assertEquals("demo-revision", sent.text("revision"))
        }
    }
}
