package com.nextlevelbuilder.dewee.more

import com.nextlevelbuilder.dewee.core.AgentList
import com.nextlevelbuilder.dewee.core.ChatDraftStore
import com.nextlevelbuilder.dewee.core.ConnectorList
import com.nextlevelbuilder.dewee.network.WorkspaceControlRelay
import com.nextlevelbuilder.dewee.network.WorkspaceDataRelay
import com.nextlevelbuilder.dewee.workspace.LiveRead
import com.nextlevelbuilder.dewee.workspace.WorkspaceSession

/** What More shows of the open workspace. Nothing is read until its screen is opened. */
class MoreStores(
    session: WorkspaceSession,
    data: WorkspaceDataRelay,
    control: WorkspaceControlRelay,
    drafts: ChatDraftStore? = null,
) {
    val search = SearchStore(session, data)
    val usage = UsageStore(session, data)
    val spendCaps = SpendCapStore(session, data)
    val newDocument = NewDocumentStore(session, data, drafts)
    val knowledge = KnowledgeStore(session, data)
    val devices = DevicesStore(session, control)
    val features = FeatureFlagsStore(session, control)
    val activity = ActivityStore(session, data)

    val agents = LiveRead<AgentList>(session, isEmpty = { it.agents.isEmpty() }) { data.agents(session.workspaceId) }

    /** Rows this build cannot read are not an empty list: the screen says that some are missing. */
    val connectors = LiveRead<ConnectorList>(session, isEmpty = { it.connectors.rows.isEmpty() && it.connectors.unreadable == 0 }) {
        data.connectors(session.workspaceId)
    }
}
