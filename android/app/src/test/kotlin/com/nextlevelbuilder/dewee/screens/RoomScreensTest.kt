package com.nextlevelbuilder.dewee.screens

import androidx.compose.ui.test.assertIsNotEnabled
import com.nextlevelbuilder.dewee.R
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Test

class RoomScreensTest : ScreenTest() {
    @Test
    fun roomsAreOfferedOnlyWhenTheWorkspaceHasThem() = with {
        launch()
        sees(sample.titles.last())
        doesNotSee(R.string.rooms_title)
    }

    @Test
    fun withChatOffTheRoomsAreStillTheChatsTab() = with {
        sample.features += "chat" to sample.state("off")
        sample.features += "collab" to sample.on("agent_adapter")
        sample.rooms.serve(server)
        launch()
        sees(sample.rooms.group)
        doesNotSee(R.string.chat_new)
    }

    @Test
    fun aSignInMadeBeforeRoomsSaysToSignInAgain() = with {
        sample.collabMobile = true
        sample.features += "collab" to sample.state("scope_required")
        launch()
        sees(R.string.rooms_needs_sign_in)
        sees(sample.titles.last())
        tap(R.string.signin_button)
        sees(R.string.more_sign_in_again_title)
    }

    @Test
    fun nothingGoesToAnAgentBeforeThePersonAgrees() {
        show(Scene.ROOM_CONSENT)
        with {
            assertEquals(0, server.sent("POST rooms/send").size)
            tap(R.string.chat_consent_not_now)
            assertEquals(0, server.sent("POST rooms/send").size)
        }
    }

    @Test
    fun aRetryReadsFirstAndSendsTheSameMessage() {
        show(Scene.ROOM_SEND_UNCONFIRMED)
        with {
            val read = server.sent("POST rooms/messages").size
            tap(R.string.rooms_retry_send)
            waitFor("the second send") { server.sent("POST rooms/send").size == 2 }
            val (first, second) = server.sent("POST rooms/send")
            assertEquals(first.body, second.body)
            assertEquals(read + 1, server.sent("POST rooms/messages").size)
        }
    }

    @Test
    fun onlyTheRequesterSeesAcceptAndItNamesTheTask() {
        show(Scene.ROOM)
        with {
            tap(R.string.rooms_accept)
            waitFor("the accept") { server.sent("POST rooms/accept").isNotEmpty() }
            assertNotNull(server.sent("POST rooms/accept").single().text("task_id"))
        }
    }

    @Test
    fun agentsAreNotOfferedWhileTheAdapterIsOff() = with {
        sample.features += "collab" to sample.on()
        sample.rooms.serve(server)
        launch()
        tap(R.string.rooms_title)
        tap(R.string.rooms_new_group)
        sees(R.string.rooms_agents_unavailable)
    }

    @Test
    fun onlyTheChangedDetailsOfAGroupAreSentWithItsVersion() {
        show(Scene.ROOM_DETAILS)
        with {
            button(R.string.rooms_details_save).assertIsNotEnabled()
            server.on("POST rooms/update") { Answer.error(409, "version_conflict") }
            type(R.string.rooms_topic, "Weekly review")
            tap(R.string.rooms_details_save)
            sees(R.string.rooms_change_stale)
            val sent = server.sent("POST rooms/update").single().json()
            assertEquals("Weekly review", sent.getValue("topic").jsonPrimitive.content)
            assertEquals(setOf("room_id", "expected_version", "topic"), sent.keys)
            // What was typed is still there to send again.
            sees("Weekly review")
        }
    }

    @Test
    fun removingSomeoneAsksByNameThenSends() {
        show(Scene.ROOM_LEAVE_CONFIRM)
        with {
            server.on("POST rooms/remove_member") { Answer.ok(obj("ok" to true)) }
            assertEquals(0, server.sent("POST rooms/remove_member").size)
            tap(R.string.rooms_remove_confirm)
            waitFor("the removal") { server.sent("POST rooms/remove_member").size == 1 }
        }
    }
}
