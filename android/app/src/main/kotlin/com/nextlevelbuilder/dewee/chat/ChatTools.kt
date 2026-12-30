package com.nextlevelbuilder.dewee.chat

import com.nextlevelbuilder.dewee.core.AgentList
import com.nextlevelbuilder.dewee.core.AiProcessor
import com.nextlevelbuilder.dewee.core.RelaySupports
import com.nextlevelbuilder.dewee.network.ChatFilesRelay

/** What the chats of one open workspace use beside the chat routes themselves. */
class ChatTools(
    val files: ChatFilesRelay,
    val consent: AiConsentStore,
    val fileCache: ChatFileCache,
    /** Read each time, because a refresh may turn an optional route on or off. */
    val supports: () -> RelaySupports,
    val readAgents: suspend () -> AgentList,
    val setup: SetupTools? = null,
    /** Who chat messages go to, when the server names them; the consent question says so. */
    val aiProcessor: () -> AiProcessor? = { null },
)
