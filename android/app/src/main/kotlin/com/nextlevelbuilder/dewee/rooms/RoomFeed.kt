package com.nextlevelbuilder.dewee.rooms

import com.nextlevelbuilder.dewee.core.Room
import com.nextlevelbuilder.dewee.core.RoomAgent
import com.nextlevelbuilder.dewee.core.RoomIdRequest
import com.nextlevelbuilder.dewee.core.RoomMember
import com.nextlevelbuilder.dewee.core.RoomMessage
import com.nextlevelbuilder.dewee.core.RoomMessagePage
import com.nextlevelbuilder.dewee.core.RoomPageRequest
import com.nextlevelbuilder.dewee.network.RoomRelay
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope

/** One room as it was last read. It is held in memory only. */
data class RoomFeed(
    val room: Room,
    val members: List<RoomMember>,
    val agents: List<RoomAgent>,
    /** Oldest first. */
    val messages: List<RoomMessage>,
    /** Where the next sync starts. Reading older pages never moves it. */
    val cursor: String,
    val older: String?,
    /** The newest public message seen, which is as far as reading can be marked. */
    val latest: Long,
)

/** The room's access rules changed between two reads; pages from both are never put together. */
internal class PolicyChanged : Exception()

/** An answer that does not fit what was asked, so nothing of it is shown. */
internal class BrokenFeed : Exception()

/** A removed or edited message takes the place of the earlier one; a new one goes to the end. */
internal fun mergeMessages(earlier: List<RoomMessage>, later: List<RoomMessage>): List<RoomMessage> {
    if (later.isEmpty()) return earlier
    val merged = LinkedHashMap<String, RoomMessage>()
    earlier.forEach { merged[it.id] = it }
    later.forEach { merged[it.id] = it }
    return merged.values.toList()
}

internal class SyncStep(val feed: RoomFeed, val hasMore: Boolean)

/** The reads of one room, after the web client's rules. */
internal class RoomReader(
    private val relay: RoomRelay,
    private val workspaceId: String,
    private val roomId: String,
) {
    suspend fun open(): RoomFeed = coroutineScope {
        val details = async { details() }
        val page = async { page(null) }
        val metadata = details.await()
        val read = page.await()
        if (read.policyEpoch != metadata.room.policyEpoch) throw PolicyChanged()
        RoomFeed(
            room = metadata.room,
            members = metadata.members,
            agents = metadata.agents,
            messages = own(read.messages.asReversed()),
            cursor = read.snapshotCursor,
            older = read.nextCursor,
            latest = read.lastPublicSeq,
        )
    }

    suspend fun older(prior: RoomFeed): RoomFeed {
        val cursor = prior.older ?: return prior
        val page = page(cursor)
        if (page.policyEpoch != prior.room.policyEpoch) throw PolicyChanged()
        if (page.nextCursor == cursor) throw BrokenFeed()
        return prior.copy(messages = mergeMessages(own(page.messages.asReversed()), prior.messages), older = page.nextCursor)
    }

    suspend fun sync(prior: RoomFeed): SyncStep {
        val page = relay.syncRoom(workspaceId, RoomPageRequest(roomId, prior.cursor))
        if (page.policyEpoch != prior.room.policyEpoch) throw PolicyChanged()
        if (page.hasMore && page.nextCursor == prior.cursor) throw BrokenFeed()
        val messages = own(page.events.mapNotNull { event ->
            if (event.type == MESSAGE_CREATED && event.message == null) throw BrokenFeed()
            event.message
        })
        // Something else than a message happened: who is in the room, or what it is called.
        val metadata = if (messages.size != page.events.size) details() else null
        if (metadata != null && metadata.room.policyEpoch != prior.room.policyEpoch) throw PolicyChanged()
        return SyncStep(
            prior.copy(
                room = metadata?.room ?: prior.room,
                members = metadata?.members ?: prior.members,
                agents = metadata?.agents ?: prior.agents,
                messages = mergeMessages(prior.messages, messages),
                cursor = page.nextCursor,
                latest = messages.fold(prior.latest) { latest, message -> maxOf(latest, message.publicSeq ?: 0) },
            ),
            page.hasMore,
        )
    }

    private suspend fun details() = relay.room(workspaceId, RoomIdRequest(roomId))
        .also { if (it.room.id != roomId) throw BrokenFeed() }

    private suspend fun page(cursor: String?): RoomMessagePage = relay.roomMessages(workspaceId, RoomPageRequest(roomId, cursor))

    private fun own(messages: List<RoomMessage>): List<RoomMessage> {
        if (messages.any { it.roomId != roomId }) throw BrokenFeed()
        return messages.map(RoomMessage::withoutFileTokens)
    }

    private companion object {
        const val MESSAGE_CREATED = "collab.message.created"
    }
}
