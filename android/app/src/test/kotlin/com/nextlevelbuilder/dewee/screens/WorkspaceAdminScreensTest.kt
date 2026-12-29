package com.nextlevelbuilder.dewee.screens

import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.ui.ShellTab
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class WorkspaceAdminScreensTest : ScreenTest() {
    @Test
    fun aMemberIsNotOfferedAgentChangesOrSkills() {
        with {
            sample.workspaces = listOf(sample.workspace(SampleWorkspace.HOME, sample.home, "member"))
            openMore(R.string.more_agents)
            sees(sample.bookkeeper)
            doesNotSee(R.string.agent_new_title)
            tapRow(sample.bookkeeper)
            sees(R.string.agent_start_chat)
            doesNotSee(R.string.agent_tools_title)
            doesNotSee(R.string.agent_oversight_title)
        }
    }

    @Test
    fun anAgentIsCreatedOnceAfterConfirming() {
        show(Scene.NEW_AGENT)
        with {
            type(R.string.agent_new_name, "Stock keeper")
            type(R.string.agent_new_budget, "12.50")
            tap(R.string.agent_new_create)
            assertTrue(server.sent("POST agents").isEmpty())
            sees(R.string.agent_new_confirm_body)
            tap(R.string.agent_new_create)
            sees(R.string.agent_new_done)
            val sent = server.sent("POST agents").single()
            assertNotNull(sent.idempotencyKey)
            assertEquals("Stock keeper", sent.text("name"))
            assertEquals("1250", sent.text("budget_monthly_cents"))
        }
    }

    @Test
    fun aLostAnswerIsRetriedUnderTheSameKey() {
        show(Scene.NEW_AGENT)
        with {
            server.on("POST agents") { Answer.Lost }
            type(R.string.agent_new_name, "Stock keeper")
            tap(R.string.agent_new_create)
            tap(R.string.agent_new_create)
            sees(R.string.write_unconfirmed)
            server.on("POST agents") { Answer.ok(obj("ok" to true, "agentId" to SampleWorkspace.uuid(4))) }
            tap(R.string.action_retry)
            sees(R.string.agent_new_done)
            assertEquals(1, server.sent("POST agents").map { it.idempotencyKey }.distinct().size)
        }
    }

    @Test
    fun aChangeThatWaitsForApprovalIsSentAgainWithItAndTheSameKey() {
        show(Scene.AGENT_CHANGE_WAITING)
        with {
            server.on("POST agents/bookkeeper/oversight") { Answer.ok(obj("set" to true)) }
            tap(R.string.agent_approval_finish)
            sees(R.string.agent_oversight_done)
            val sent = server.sent("POST agents/bookkeeper/oversight")
            assertEquals(2, sent.size)
            assertNull(sent[0].text("approval_id"))
            assertEquals(SampleWorkspace.uuid(11), sent[1].text("approval_id"))
            assertEquals(sent[0].idempotencyKey, sent[1].idempotencyKey)
            assertEquals("", sent[1].text("expected_hash"))
        }
    }

    @Test
    fun existingOversightRulesAreReplacedOnlyAfterSayingSo() {
        show(Scene.AGENT_OVERSIGHT)
        with {
            server.on("POST agents/bookkeeper/oversight") { Answer.error(409, "response_conflict") }
            tap(R.string.agent_oversight_ask)
            tap(R.string.agent_oversight_ask)
            sees(R.string.agent_oversight_has_rules)
            server.on("POST agents/bookkeeper/oversight") { Answer.ok(obj("set" to true)) }
            tap(R.string.agent_oversight_replace)
            sees(R.string.agent_oversight_replace_body)
            tap(R.string.agent_oversight_replace)
            sees(R.string.agent_oversight_done)
            val sent = server.sent("POST agents/bookkeeper/oversight")
            assertNull(sent.last().text("expected_hash"))
            assertEquals(2, sent.map { it.idempotencyKey }.distinct().size)
        }
    }

    @Test
    fun onlyTheChangedToolsAreSentWithTheVersionThatWasRead() {
        show(Scene.AGENT_TOOLS)
        with {
            tap(R.string.agent_tools_block_files)
            tap(R.string.agent_tools_save)
            sees(R.string.agent_tools_confirm_body)
            tap(R.string.agent_tools_save)
            sees(R.string.agent_tools_done)
            val change = server.sent("POST agents/bookkeeper/tools").single { it.json()["validate_only"] == null }.json()
            assertEquals(setOf("deny_add", "expected_version"), change.keys)
        }
    }

    @Test
    fun aConnectorSignInOpensTheConsoleInTheBrowser() {
        show(Scene.CONNECTOR)
        with {
            generateSequence { nextStartedIntent() }.forEach { _ -> }
            tap(R.string.connector_reconnect)
            sees(R.string.connector_finish)
            assertEquals("https://console.example.com/connectors/reconnect", nextStartedIntent()?.data.toString())
        }
    }

    @Test
    fun aSignInPageOnAnotherHostIsNotOpened() {
        show(Scene.CONNECTOR)
        with {
            val id = "mcp_${SampleWorkspace.uuid(77)}"
            server.on("POST connectors/$id/reconnect") {
                Answer.ok(obj("handoff_url" to "https://console.example.net/x", "expires_at" to sample.now.toString()))
            }
            generateSequence { nextStartedIntent() }.forEach { _ -> }
            tap(R.string.connector_reconnect)
            sees(R.string.write_unsafe_link)
            assertNull(nextStartedIntent())
        }
    }

    @Test
    fun googleIsConnectedThroughTheBrowserAndASheetIsPicked() {
        with {
            sample.googleStatus = null
            openMore(R.string.sources_title)
            generateSequence { nextStartedIntent() }.forEach { _ -> }
            tap(R.string.google_connect)
            sees(R.string.google_pending)
            assertEquals("accounts.google.com", nextStartedIntent()?.data?.host)
            sample.googleStatus = "connected"
            tap(R.string.google_check)
            type(R.string.sheet_name, "stock")
            tap(R.string.sheet_choose)
            sees(R.string.sheet_pending)
            assertEquals("/v1/integrations/google/picker", nextStartedIntent()?.data?.path)
            tap(R.string.google_disconnect)
            sees(R.string.google_disconnect_body)
        }
    }

    @Test
    fun theNewRowsOfMoreAreLeftOutWhereTheWorkspaceLacksThem() {
        with {
            sample.features -= listOf("sources", "activity")
            launch()
            tapTab(ShellTab.MORE)
            sees(R.string.more_connectors)
            doesNotSee(R.string.sources_title)
            doesNotSee(R.string.activity_title)
        }
    }
}
