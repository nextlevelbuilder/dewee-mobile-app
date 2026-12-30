package com.nextlevelbuilder.dewee.screens

import androidx.compose.ui.test.assertIsNotEnabled
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.ui.ShellTab
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Spend cap edits, adding a document, private choices, run traces and reading one's own file back. */
class RelayWritesScreensTest : ScreenTest() {
    private fun ScreenRobot.allow(group: String, child: String, state: String = "on") {
        sample.features = sample.features + (group to obj("state" to "on", "children" to obj(child to obj("state" to state, "reason" to state.takeIf { it != "on" }))))
    }

    @Test
    fun aSpendCapIsRemovedOnlyAfterItIsNamed() = with {
        allow("usage", "caps_write")
        val cap = SampleWorkspace.uuid(61)
        server.on("DELETE usage/caps/$cap") { Answer.ok(obj("status" to "deleted")) }
        openMore(R.string.more_usage)
        tap("${string(R.string.cap_remove)}: ${string(R.string.more_cap_title, string(R.string.more_window_day), string(R.string.more_cap_workspace))} · ${string(R.string.more_tokens, "2,000,000")}")
        sees(R.string.cap_remove_title)
        assertTrue(server.sent("DELETE usage/caps/$cap").isEmpty())
        tap(R.string.cap_remove)
        waitFor("the removal") { server.sent("DELETE usage/caps/$cap").size == 1 }
    }

    @Test
    fun aNewSpendCapStartsFromAPresetAndIsSentOnce() = with {
        allow("usage", "caps_write")
        server.on("POST usage/caps") { Answer.Lost }
        openMore(R.string.more_usage)
        tap(R.string.cap_add)
        tap(R.string.cap_save)
        sees(R.string.cap_add_unconfirmed)
        // A new cap takes no key, so one that may exist is not offered again.
        assertTrue(!hasButton(R.string.action_retry))
        val sent = server.sent("POST usage/caps").single().json()
        assertEquals("month", sent.getValue("window").jsonPrimitive.content)
        assertEquals("50000000", sent.getValue("max_cost_micros").jsonPrimitive.content)
        assertNull(sent["max_tokens"])
    }

    @Test
    fun aMemberWhoMayNotBrowseCanStillAddADocument() = with {
        sample.features = sample.features + (
            "knowledge" to obj("state" to "forbidden", "reason" to "forbidden", "children" to obj("document_create" to obj("state" to "on")))
            )
        server.on("POST knowledge/documents") {
            Answer.ok(
                obj(
                    "document" to obj(
                        "id" to SampleWorkspace.uuid(71), "title" to "Opening hours", "path" to "notes/opening-hours.md",
                        "doc_type" to "note", "scope" to "personal", "created_at" to "", "updated_at" to "",
                    ),
                ),
            )
        }
        openMore(R.string.more_knowledge)
        sees(R.string.document_add_only)
        tap(R.string.document_add)
        button(R.string.document_save).assertIsNotEnabled()
        type(R.string.document_title_label, "Opening hours")
        type(R.string.document_text_label, "Monday to Saturday, 8 to 17.")
        tap(R.string.document_save)
        sees(R.string.document_added, "Opening hours")
        val sent = server.sent("POST knowledge/documents").single()
        assertNotNull(sent.idempotencyKey)
        assertEquals(SampleWorkspace.SUPER_AGENT_ID, sent.text("agent_id"))
        assertEquals("personal", sent.text("scope"))
        assertTrue(server.sent("GET knowledge/documents").isEmpty())
    }

    @Test
    fun aPrivateChoiceIsAnsweredByItsNamesAndSentByItsIds() = with {
        val id = SampleWorkspace.uuid(11)
        val choice = sample.cases.first().with(
            "action_kind" to "ui_action.choice",
            "choice" to obj(
                "title" to "Which tone?",
                "body" to "",
                "multi" to false,
                "options" to arr(
                    obj("id" to "opt_a", "label" to "Friendly", "description" to ""),
                    obj("id" to "opt_b", "label" to "Formal", "description" to "For business customers"),
                ),
            ),
        )
        server.on("GET interactions/$id") { Answer.ok(obj("case" to choice)) }
        server.on("POST interactions/$id/resolve") { Answer.ok(obj("case" to choice.with("state" to "responded", "response" to "opt_b"))) }
        launch()
        tapTab(ShellTab.INBOX)
        tapRow(sample.questionSummary)
        sees("For business customers")
        button(R.string.case_send).assertIsNotEnabled()
        tapRow("Formal")
        tap(R.string.case_send)
        tap(R.string.case_confirm_answer_button)
        sees(R.string.case_done_respond)
        assertEquals("opt_b", server.sent("POST interactions/$id/resolve").single().text("response"))
        doesNotSee("opt_b")
    }

    @Test
    fun aRunOpensItsTraceWhenTheServerNamesOne() = with {
        val trace = SampleWorkspace.uuid(31)
        sample.timeline = sample.timeline.with("trace_id" to trace)
        openTask()
        tap(R.string.task_open_run)
        tap(R.string.run_open_trace)
        waitFor("the trace") { server.sent("GET traces/$trace").isNotEmpty() }
    }

    @Test
    fun aPersonsOwnAttachmentOpensAgainWhileTheServerKeptIt() = with {
        val path = "/v1/files/~ref/synthetic-sealed/attachment"
        val first = sample.messages.first()
        val attached = first.getValue("attachments").jsonArray.first().jsonObject.with("path" to path)
        sample.messages = listOf(first.with("attachments" to arr(attached))) + sample.messages.drop(1)
        openConversation()
        val name = attached.getValue("filename").jsonPrimitive.content
        tap("${string(R.string.chat_file_open)}: $name")
        waitFor("the download") { server.sent("POST chat/files/open").isNotEmpty() }
        assertEquals(path, server.sent("POST chat/files/open").single().text("path"))
    }
}
