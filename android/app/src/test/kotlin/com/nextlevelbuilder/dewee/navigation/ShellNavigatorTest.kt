package com.nextlevelbuilder.dewee.navigation

import com.nextlevelbuilder.dewee.navigation.ShellNavigator.Place
import com.nextlevelbuilder.dewee.ui.ShellTab
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ShellNavigatorTest {
    private val navigator = ShellNavigator()
    private val chat = AppRoute.Chat("agent:super-agent:app:direct:usr_synthetic_0001-a1")
    private val agent = AppRoute.Agent("assistant")

    private val route get() = navigator.place.value.route
    private val tab get() = navigator.place.value.tab
    private val listed get() = navigator.place.value.listedRoute

    @Test
    fun eachTabKeepsItsOwnScreensAndReselectingReturnsToItsList() {
        navigator.open(chat)
        navigator.open(agent, ShellTab.TASKS)
        assertEquals(ShellTab.TASKS, tab)
        assertEquals(agent, route)
        navigator.select(ShellTab.CHATS)
        assertEquals(chat, route)
        navigator.select(ShellTab.CHATS)
        assertNull(route)
        navigator.select(ShellTab.TASKS)
        assertEquals(agent, route)
    }

    @Test
    fun theListKeepsNamingTheRowItOpenedWhileOtherScreensOpenFromIt() {
        val task = AppRoute.Task("00000000-0000-4000-8000-000000000021")
        navigator.select(ShellTab.TASKS)
        assertNull(listed)
        navigator.open(task)
        navigator.open(AppRoute.Run("run_synthetic_0001"))
        navigator.open(chat)
        assertEquals(task, listed)
        // A document is found inside Knowledge, and Knowledge is the row that leads there.
        navigator.open(MoreRoute.Knowledge, ShellTab.MORE)
        navigator.open(MoreRoute.Document("00000000-0000-4000-8000-000000000072"))
        assertEquals(MoreRoute.Knowledge, listed)
    }

    @Test
    fun backLeavesTheScreenThenTheTabThenTheApp() {
        navigator.open(agent, ShellTab.INBOX)
        assertTrue(navigator.back())
        assertNull(route)
        assertEquals(ShellTab.INBOX, tab)
        assertTrue(navigator.back())
        assertEquals(ShellTab.CHATS, tab)
        assertFalse(navigator.back())
    }

    @Test
    fun anInvalidIdentifierOpensNothingAndTheSameScreenOpensOnce() {
        assertFalse(navigator.open(AppRoute.Run("")))
        for (id in listOf("", "..", "a/b")) {
            assertFalse(navigator.open(AppRoute.Approval(id)))
            assertFalse(navigator.open(AppRoute.Case(id)))
            assertFalse(navigator.open(AppRoute.Task(id)))
            assertFalse(navigator.open(AppRoute.TeamTask("00000000-0000-4000-8000-000000000031", id)))
        }
        assertFalse(navigator.open(AppRoute.Agent("")))
        assertFalse(navigator.open(AppRoute.Chat("")))
        assertEquals(Place(), navigator.place.value)
        navigator.open(agent)
        navigator.open(agent)
        assertEquals(1, navigator.place.value.stack.size)
    }

    @Test
    fun aNewChatStartsWithAnAgentOnlyByARealKey() {
        assertTrue(navigator.open(AppRoute.NewChat(agentKey = "research")))
        assertFalse(navigator.open(AppRoute.NewChat(agentKey = "../research")))
    }

    @Test
    fun aNewChatIsRenamedWhereverItIsOpen() {
        navigator.open(AppRoute.NewChat("new-1"))
        navigator.select(ShellTab.INBOX)
        navigator.replace(AppRoute.NewChat("new-1"), chat)
        navigator.select(ShellTab.CHATS)
        assertEquals(chat, route)
    }

    @Test
    fun anotherWorkspaceDropsTheScreensAndSignOutTheWholePlace() {
        navigator.enterWorkspace("ws_a")
        navigator.open(agent, ShellTab.TASKS)
        navigator.enterWorkspace("ws_a")
        assertEquals("the same workspace keeps them", agent, route)
        navigator.enterWorkspace("ws_b")
        assertNull(route)
        assertEquals(ShellTab.TASKS, tab)
        navigator.reset()
        assertEquals(Place(), navigator.place.value)
    }

    @Test
    fun thePersonsOwnScreensStayWhenAWorkspaceOpens() {
        navigator.open(AccountRoute.AccountDeletion, ShellTab.MORE)
        navigator.enterWorkspace("ws_a")
        assertEquals(AccountRoute.AccountDeletion, route)
        navigator.open(chat, ShellTab.CHATS)
        navigator.select(ShellTab.MORE)
        navigator.enterWorkspace("ws_b")
        assertEquals(AccountRoute.AccountDeletion, route)
        navigator.select(ShellTab.CHATS)
        assertNull(route)
    }

    @Test
    fun aSavedPlaceComesBackOnlyInItsOwnWorkspace() {
        navigator.enterWorkspace("ws_a")
        navigator.open(chat)
        navigator.open(AppRoute.NewChat("new-1"))
        navigator.open(AppRoute.Run("00000000-0000-4000-8000-000000000001"), ShellTab.TASKS)
        val saved = navigator.save()

        val relaunched = ShellNavigator()
        relaunched.restore(saved)
        assertEquals(navigator.place.value, relaunched.place.value)
        relaunched.enterWorkspace("ws_b")
        assertNull(relaunched.place.value.route)
    }

    @Test
    fun aPlaceThisBuildCannotReadIsIgnored() {
        for (saved in listOf("", "{", """{"tab":"GONE"}""", """{"stacks":{"CHATS":[{"type":"unknown"}]}}""")) {
            navigator.restore(saved)
            assertEquals(Place(), navigator.place.value)
        }
        navigator.restore("""{"stacks":{"CHATS":[{"type":"agent","key":"../x"}]}}""")
        assertNull("identifiers are checked again", route)
    }
}
