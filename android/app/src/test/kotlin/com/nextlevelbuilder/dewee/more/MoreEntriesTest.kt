package com.nextlevelbuilder.dewee.more

import com.nextlevelbuilder.dewee.core.CapabilityGroup
import com.nextlevelbuilder.dewee.core.FeatureState
import com.nextlevelbuilder.dewee.core.FeatureStatus
import com.nextlevelbuilder.dewee.core.RelayJson
import com.nextlevelbuilder.dewee.core.WorkspaceCapabilities
import com.nextlevelbuilder.dewee.navigation.AccountRoute
import com.nextlevelbuilder.dewee.navigation.AppRoute
import com.nextlevelbuilder.dewee.navigation.MoreRoute
import com.nextlevelbuilder.dewee.navigation.ShellNavigator
import com.nextlevelbuilder.dewee.ui.routeGate
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class MoreEntriesTest {
    private fun capabilities(vararg states: Pair<String, String>) =
        WorkspaceCapabilities("2026-12-16", states.associate { it.first to FeatureStatus(wireState = it.second) })

    @Test
    fun onlyWhatIsOnOpensAndWhatTheSignInLacksAsksToSignInAgain() {
        val entries = moreEntries(
            capabilities(
                CapabilityGroup.SEARCH to "on",
                CapabilityGroup.KNOWLEDGE to "scope_required",
                CapabilityGroup.USAGE to "off",
                CapabilityGroup.CONNECTORS to "forbidden",
                CapabilityGroup.DEVICES to "a_later_state",
            ),
        )
        assertEquals(listOf(MoreEntry(MoreRoute.Search, false), MoreEntry(MoreRoute.Knowledge, true)), entries)
    }

    @Test
    fun aServerThatSaysNothingOffersNothing() {
        assertEquals(emptyList<MoreEntry>(), moreEntries(capabilities()))
        assertEquals(FeatureState.UNSUPPORTED, routeGate(MoreRoute.Features, capabilities()))
    }

    @Test
    fun aDocumentNeedsKnowledgeAndAnAccountScreenNeedsNothing() {
        val document = MoreRoute.Document(DOCUMENT)
        assertEquals(FeatureState.OFF, routeGate(document, capabilities(CapabilityGroup.KNOWLEDGE to "off")))
        assertNull(routeGate(document, capabilities(CapabilityGroup.KNOWLEDGE to "on")))
        assertNull(routeGate(AccountRoute.AccountDeletion, capabilities()))
    }

    @Test
    fun aDocumentOpensOnlyByARealIdentifier() {
        val navigator = ShellNavigator()
        assertFalse(navigator.open(MoreRoute.Document("../me")))
        assertTrue(navigator.open(MoreRoute.Document(DOCUMENT)))
    }

    @Test
    fun everyScreenSurvivesBeingSavedWithTheWindow() {
        val routes: List<AppRoute> = listOf(
            MoreRoute.Search, MoreRoute.Usage, MoreRoute.Agents, MoreRoute.Knowledge, MoreRoute.Document(DOCUMENT),
            MoreRoute.Connectors, MoreRoute.Devices, MoreRoute.Features, MoreRoute.DevBoxes, MoreRoute.DevBox(DOCUMENT),
            AccountRoute.Privacy, AccountRoute.AccountDeletion, AccountRoute.Support, AccountRoute.About, AccountRoute.Licences,
        )
        val names = routes.map { route ->
            val saved = RelayJson.json.encodeToString(AppRoute.serializer(), route)
            assertEquals(route, RelayJson.json.decodeFromString(AppRoute.serializer(), saved))
            saved
        }
        assertEquals(routes.size, names.toSet().size)
    }

    private companion object {
        const val DOCUMENT = "00000000-0000-4000-8000-000000000071"
    }
}
