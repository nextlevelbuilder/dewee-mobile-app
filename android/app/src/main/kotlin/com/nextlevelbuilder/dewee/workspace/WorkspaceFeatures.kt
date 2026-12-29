package com.nextlevelbuilder.dewee.workspace

import com.nextlevelbuilder.dewee.agents.AgentAdminStore
import com.nextlevelbuilder.dewee.chat.AiConsentStore
import com.nextlevelbuilder.dewee.chat.ChatFileCache
import com.nextlevelbuilder.dewee.chat.ChatStore
import com.nextlevelbuilder.dewee.chat.ChatTools
import com.nextlevelbuilder.dewee.core.ChatDraftStore
import com.nextlevelbuilder.dewee.integrations.ReconnectStore
import com.nextlevelbuilder.dewee.integrations.SourcesStore
import com.nextlevelbuilder.dewee.more.MoreStores
import com.nextlevelbuilder.dewee.network.RelayClient
import com.nextlevelbuilder.dewee.work.ApprovalDesk
import com.nextlevelbuilder.dewee.work.CaseDesk
import com.nextlevelbuilder.dewee.work.InboxStore
import com.nextlevelbuilder.dewee.work.TaskDesk
import com.nextlevelbuilder.dewee.work.TasksStore

/**
 * The feature stores of one open workspace. A new one is made for every workspace that opens and
 * dropped when it closes, so a store never has to clear itself for the next workspace.
 *
 * To add a store: give it [session] (its reads run in `session.scope`, its writes through
 * `session.confirmed`) and hold it here. A store that is not cancelled by its scope alone is
 * stopped in [close].
 */
class WorkspaceFeatures(
    val session: WorkspaceSession,
    val relay: RelayClient,
    drafts: ChatDraftStore,
    consent: AiConsentStore,
    chatFiles: ChatFileCache,
) : WorkspaceScoped {
    private val chatTools = ChatTools(
        files = relay,
        consent = consent,
        fileCache = chatFiles,
        supports = { session.access.value.supports },
        readAgents = { relay.agents(session.workspaceId) },
    )
    val chats = ChatStore(session.workspaceId, relay, drafts, session.scope, chatTools)
    val inbox = InboxStore(session, relay)
    val tasks = TasksStore(session, relay)
    val approvalDesk = ApprovalDesk(session, relay)
    val caseDesk = CaseDesk(session, relay)
    val taskDesk = TaskDesk(session, relay)
    val more = MoreStores(session, relay, relay)
    val agentAdmin = AgentAdminStore(session, relay)
    val reconnect = ReconnectStore(session, relay, consoleOrigin = { relay.meta().consoleOrigin })
    val sources = SourcesStore(session, relay)

    init {
        session.onRefresh { chats.onForeground() }
    }

    override fun close() {
        // Before the scope ends, so a conversation that is still open writes no late draft.
        chats.shutdown()
    }
}
