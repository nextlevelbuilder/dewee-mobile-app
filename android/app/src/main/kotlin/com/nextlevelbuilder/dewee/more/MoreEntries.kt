package com.nextlevelbuilder.dewee.more

import com.nextlevelbuilder.dewee.core.CapabilityGroup
import com.nextlevelbuilder.dewee.core.FeatureState
import com.nextlevelbuilder.dewee.core.WorkspaceCapabilities
import com.nextlevelbuilder.dewee.navigation.MoreRoute

/** An entry of More about the open workspace. */
data class MoreEntry(
    val route: MoreRoute,
    /** The sign-in on this device was made without it; signing in again adds it. */
    val needsSignIn: Boolean,
)

private val ENTRIES = listOf(
    MoreRoute.Search,
    MoreRoute.Agents,
    MoreRoute.Knowledge,
    MoreRoute.Usage,
    MoreRoute.Connectors,
    MoreRoute.DevBoxes,
    MoreRoute.Sources,
    MoreRoute.Activity,
    MoreRoute.Devices,
    MoreRoute.Features,
)

/** The capability group a screen of More needs, or null when it has a state of its own. */
val MoreRoute.capabilityGroup: String?
    get() = when (this) {
        MoreRoute.Search -> CapabilityGroup.SEARCH
        MoreRoute.Usage -> CapabilityGroup.USAGE
        // Listing the agents one may chat with comes with chat; the agents group is about creating them.
        MoreRoute.Agents -> CapabilityGroup.CHAT
        MoreRoute.Knowledge, is MoreRoute.Document, MoreRoute.Entities -> CapabilityGroup.KNOWLEDGE
        MoreRoute.Connectors, is MoreRoute.Connector, MoreRoute.Skills -> CapabilityGroup.CONNECTORS
        MoreRoute.Sources, is MoreRoute.Source -> CapabilityGroup.SOURCES
        MoreRoute.Activity, is MoreRoute.Trace -> CapabilityGroup.ACTIVITY
        MoreRoute.Devices -> CapabilityGroup.DEVICES
        MoreRoute.DevBoxes, is MoreRoute.DevBox -> CapabilityGroup.DEVBOX
        MoreRoute.Features -> null
    }

/** What the Gateway says about a screen of More in this workspace; anything but `on` keeps it closed. */
fun MoreRoute.state(capabilities: WorkspaceCapabilities): FeatureState =
    capabilityGroup?.let { capabilities.feature(it).state } ?: capabilities.featureFlags.state

/**
 * The entries worth showing. A feature the workspace or the server does not offer is left out; one
 * that only this sign-in lacks stays, because the person can do something about it.
 */
fun moreEntries(capabilities: WorkspaceCapabilities): List<MoreEntry> = ENTRIES.mapNotNull { route ->
    when (route.state(capabilities)) {
        FeatureState.ON -> MoreEntry(route, needsSignIn = false)
        FeatureState.SCOPE_REQUIRED -> MoreEntry(route, needsSignIn = true)
        FeatureState.OFF, FeatureState.FORBIDDEN, FeatureState.UNSUPPORTED -> null
    }
}
