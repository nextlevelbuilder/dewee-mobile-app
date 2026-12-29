package com.nextlevelbuilder.dewee.navigation

import com.nextlevelbuilder.dewee.core.WorkIds
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

/** What the open workspace holds beside chats and work. Reached from More, and from a search result. */
@Serializable
sealed interface MoreRoute : AppRoute {
    @Serializable
    @SerialName("search")
    data object Search : MoreRoute

    @Serializable
    @SerialName("usage")
    data object Usage : MoreRoute

    /** Every agent the member may chat with. */
    @Serializable
    @SerialName("agents")
    data object Agents : MoreRoute

    @Serializable
    @SerialName("knowledge")
    data object Knowledge : MoreRoute

    @Serializable
    @SerialName("document")
    data class Document(val id: String) : MoreRoute {
        override val isValid: Boolean get() = WorkIds.isUuid(id)
    }

    @Serializable
    @SerialName("connectors")
    data object Connectors : MoreRoute

    @Serializable
    @SerialName("devices")
    data object Devices : MoreRoute

    /** The DevBoxes the person may read. */
    @Serializable
    @SerialName("devboxes")
    data object DevBoxes : MoreRoute

    @Serializable
    @SerialName("devbox")
    data class DevBox(val id: String) : MoreRoute {
        override val isValid: Boolean get() = WorkIds.isUuid(id)
    }

    /** The workspace's own feature switches. */
    @Serializable
    @SerialName("features")
    data object Features : MoreRoute
}

/**
 * A screen about the person or the app, not about a workspace. It opens whatever state the
 * workspace is in, because deleting the account or withdrawing a consent must always be possible.
 */
@Serializable
sealed interface AccountRoute : AppRoute {
    @Serializable
    @SerialName("privacy")
    data object Privacy : AccountRoute

    @Serializable
    @SerialName("account_deletion")
    data object AccountDeletion : AccountRoute

    @Serializable
    @SerialName("support")
    data object Support : AccountRoute

    @Serializable
    @SerialName("about")
    data object About : AccountRoute

    @Serializable
    @SerialName("licences")
    data object Licences : AccountRoute
}
