package com.nextlevelbuilder.dewee.rooms

import com.nextlevelbuilder.dewee.core.RoomEnvelope
import com.nextlevelbuilder.dewee.network.WorkspaceDataRelay
import com.nextlevelbuilder.dewee.core.RoomCreateRequest
import com.nextlevelbuilder.dewee.core.ChatDraftStore
import com.nextlevelbuilder.dewee.chat.ConsentStorage
import com.nextlevelbuilder.dewee.chat.AiConsentStore
import com.nextlevelbuilder.dewee.core.Room
import com.nextlevelbuilder.dewee.core.RoomAccepted
import com.nextlevelbuilder.dewee.core.RoomDetails
import com.nextlevelbuilder.dewee.core.RoomEvent
import com.nextlevelbuilder.dewee.core.RoomHistory
import com.nextlevelbuilder.dewee.core.RoomIdRequest
import com.nextlevelbuilder.dewee.core.RoomKind
import com.nextlevelbuilder.dewee.core.RoomMember
import com.nextlevelbuilder.dewee.core.RoomMessage
import com.nextlevelbuilder.dewee.core.RoomMessagePage
import com.nextlevelbuilder.dewee.core.RoomPageRequest
import com.nextlevelbuilder.dewee.core.RoomReadRequest
import com.nextlevelbuilder.dewee.core.RoomRole
import com.nextlevelbuilder.dewee.core.RoomSendRequest
import com.nextlevelbuilder.dewee.core.RoomSendResult
import com.nextlevelbuilder.dewee.core.RoomSender
import com.nextlevelbuilder.dewee.core.RoomSyncPage
import com.nextlevelbuilder.dewee.core.RoomVisibility
import com.nextlevelbuilder.dewee.network.RelayError
import com.nextlevelbuilder.dewee.network.RoomRelay
import com.nextlevelbuilder.dewee.workspace.refused
import com.nextlevelbuilder.dewee.workspace.session
import com.nextlevelbuilder.dewee.workspace.unexpected
import java.io.File
import java.io.IOException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

private fun message(id: String, seq: Long, body: String = "Words of $id", client: String? = null) = RoomMessage(
    id = id,
    roomId = "room",
    sender = RoomSender.HUMAN,
    senderUserId = "me",
    clientMessageId = client,
    visibility = RoomVisibility.PUBLIC,
    body = body,
    publicSeq = seq,
    anchorPublicSeq = seq,
    createdAt = "2026-12-28T03:00:00Z",
)

private class FakeRooms : RoomRelay by unexpected<RoomRelay>() {
    var epoch = 1L
    var messages = listOf(message("m2", 2), message("m1", 1))
    var events = emptyList<RoomEvent>()
    var syncFailure: RelayError? = null
    var sendFailure: RelayError? = null
    val syncs = mutableListOf<String?>()
    val pages = mutableListOf<String?>()
    val sends = mutableListOf<RoomSendRequest>()
    val reads = mutableListOf<Long>()
    var opened = 0
    var creates = 0

    override suspend fun createRoom(workspaceId: String, request: RoomCreateRequest): RoomEnvelope {
        creates++
        return RoomEnvelope(room(workspaceId, RoomIdRequest("room")).room)
    }

    override suspend fun room(workspaceId: String, request: RoomIdRequest): RoomDetails {
        val room = Room(
            "room", "Team", "", "private", RoomKind.ROOM, "active", RoomRole.OWNER, null, 2, 0, epoch, 1,
            RoomHistory.NONE, RoomHistory.NONE, "2026-12-28T03:00:00Z",
        )
        return RoomDetails(room, listOf(RoomMember("me", RoomRole.OWNER, ""), RoomMember("you", RoomRole.MEMBER, "")), emptyList())
    }

    override suspend fun roomMessages(workspaceId: String, request: RoomPageRequest): RoomMessagePage {
        pages += request.cursor
        if (request.cursor == null) {
            opened++
            return RoomMessagePage(messages, "older", "live-$opened", epoch, 2)
        }
        return RoomMessagePage(listOf(message("m0", 1)), null, "not-the-live-one", epoch, 2)
    }

    override suspend fun syncRoom(workspaceId: String, request: RoomPageRequest): RoomSyncPage {
        syncs += request.cursor
        syncFailure?.let { throw it }
        return RoomSyncPage(events, request.cursor!!, false, epoch).also { events = emptyList() }
    }

    override suspend fun sendRoomMessage(workspaceId: String, request: RoomSendRequest): RoomSendResult {
        sends += request
        sendFailure?.let { throw it }
        return RoomSendResult(message("sent", 3, request.body, request.clientMessageId), false)
    }

    override suspend fun markRoomRead(workspaceId: String, request: RoomReadRequest): RoomAccepted {
        reads += request.publicSeq
        return RoomAccepted(true)
    }
}

private val lost = RelayError.Network("req-lost", IOException("synthetic"))

@OptIn(ExperimentalCoroutinesApi::class)
class RoomConversationTest {
    private val relay = FakeRooms()
    private val drafts = MutableStateFlow<Map<String, RoomDraft>>(emptyMap())

    private fun TestScope.open(): RoomConversation {
        val account = CoroutineScope(SupervisorJob() + StandardTestDispatcher(testScheduler))
        var ids = 0
        return RoomConversation(session(account), relay, "room", drafts) { "client-${++ids}" }
    }

    private fun TestScope.following(): RoomConversation {
        val conversation = open()
        backgroundScope.launch { conversation.follow() }
        runCurrent()
        return conversation
    }

    private val RoomConversation.ids: List<String>
        get() = state.value.feed?.messages.orEmpty().map { it.id }

    @Test
    fun itSyncsFromTheSnapshotAndReadingOlderDoesNotMoveThatPlace() = runTest {
        val room = following()
        assertEquals(listOf("m1", "m2"), room.ids)
        room.loadOlder()
        runCurrent()
        assertEquals(listOf("m0", "m1", "m2"), room.ids)
        assertNull(room.state.value.feed?.older)
        relay.events = listOf(RoomEvent("collab.message.created", "e1", message("m3", 3)))
        advanceTimeBy(3_100)
        assertEquals(listOf("m0", "m1", "m2", "m3"), room.ids)
        assertEquals(listOf<String?>("live-1", "live-1"), relay.syncs.takeLast(2))
    }

    @Test
    fun aRemovedMessageTakesThePlaceOfTheEarlierOne() = runTest {
        val room = following()
        relay.events = listOf(RoomEvent("collab.message.removed", "e1", message("m1", 1, body = "")))
        advanceTimeBy(3_100)
        assertEquals(listOf("m1", "m2"), room.ids)
        assertTrue(room.state.value.feed!!.messages.first().isRemoved)
    }

    @Test
    fun aNewPolicyOrAnExpiredCursorDropsEverythingAndReadsAgain() = runTest {
        val room = following()
        relay.epoch = 2
        relay.messages = listOf(message("m9", 9))
        advanceTimeBy(3_100)
        assertEquals(listOf("m9"), room.ids)
        relay.messages = listOf(message("m10", 10))
        relay.syncFailure = refused(410, "cursor_expired")
        advanceTimeBy(3_100)
        assertEquals(listOf("m10"), room.ids)
        assertEquals(3, relay.opened)
    }

    @Test
    fun lostAccessDropsWhatWasReadAndStopsAsking() = runTest {
        val room = following()
        room.write("a draft")
        relay.syncFailure = refused(404, "not_found")
        advanceTimeBy(3_100)
        assertNull(room.state.value.feed)
        assertNotNull(room.state.value.problem)
        assertEquals("", room.draft.text)
        val asked = relay.syncs.size
        advanceTimeBy(120_000)
        assertEquals(asked, relay.syncs.size)
    }

    @Test
    fun failuresBackOffToHalfAMinuteAndKeepWhatIsShown() = runTest {
        val room = following()
        relay.syncFailure = lost
        advanceTimeBy(300_000)
        assertEquals(listOf("m1", "m2"), room.ids)
        assertNotNull(room.state.value.problem)
        val asked = relay.syncs.size
        advanceTimeBy(30_000)
        assertEquals(asked + 1, relay.syncs.size)
    }

    @Test
    fun readingOnlyAdvances() = runTest {
        val room = following()
        room.markSeen()
        runCurrent()
        room.markSeen()
        runCurrent()
        assertEquals(listOf(2L), relay.reads)
    }

    @Test
    fun aRetryOfAnUnknownSendIsTheSameMessage() = runTest {
        val room = following()
        relay.sendFailure = lost
        room.write("Hello")
        room.send("me")
        runCurrent()
        assertNotNull(room.draft.uncertain)
        room.write("Something else")
        room.setPrivate(true)
        relay.sendFailure = null
        room.send("me")
        runCurrent()
        assertEquals(listOf(relay.sends[0], relay.sends[0]), relay.sends)
        assertEquals("the messages were read before sending again", null, relay.pages.last())
        assertEquals(RoomDraft(), room.draft)
    }

    @Test
    fun aRetryThatFindsTheMessageSendsNothing() = runTest {
        val room = following()
        relay.sendFailure = lost
        room.write("Hello")
        room.send("me")
        runCurrent()
        relay.messages = listOf(message("m3", 3, "Hello", "client-1")) + relay.messages
        room.send("me")
        runCurrent()
        assertEquals(1, relay.sends.size)
        assertEquals(RoomDraft(), room.draft)
    }

    @Test
    fun aMessageThatShowsUpInTheRoomHasArrived() = runTest {
        val room = following()
        relay.sendFailure = lost
        room.write("Hello")
        room.send("me")
        runCurrent()
        relay.events = listOf(RoomEvent("collab.message.created", "e1", message("m3", 3, "Hello", "client-1")))
        advanceTimeBy(3_100)
        assertEquals(RoomDraft(), room.draft)
    }

    @Test
    fun otherWordsUnderTheSameIdAreNeverSentAgain() = runTest {
        val room = following()
        relay.sendFailure = refused(409, "idempotency_conflict")
        room.write("Hello")
        room.send("me")
        runCurrent()
        assertTrue(room.draft.isConflict)
        room.send("me")
        runCurrent()
        assertEquals(1, relay.sends.size)
    }

    @Test
    fun aPrivateMessageNeedsPeopleWhoAreInTheRoom() = runTest {
        val room = following()
        room.write("Secret")
        room.setPrivate(true)
        assertEquals(false, room.canSend(room.draft, "me"))
        room.toggleRecipient("gone")
        assertEquals(false, room.canSend(room.draft, "me"))
        room.toggleRecipient("gone")
        room.toggleRecipient("you")
        room.send("me")
        runCurrent()
        assertEquals(RoomVisibility.PRIVATE, relay.sends.single().visibility)
        assertEquals(listOf("you"), relay.sends.single().recipientUserIds)
    }

    private fun TestScope.rooms(saved: ChatDraftStore, account: CoroutineScope = CoroutineScope(SupervisorJob() + StandardTestDispatcher(testScheduler))): RoomsStore {
        val consent = AiConsentStore("host", object : ConsentStorage {
            override fun read() = emptySet<String>()

            override fun write(keys: Set<String>) = Unit
        })
        return RoomsStore(session(account), relay, unexpected<WorkspaceDataRelay>(), consent, saved)
    }

    @Test
    fun aGroupBeingCreatedIsNotCreatedASecondTime() = runTest {
        val store = rooms(ChatDraftStore(null))
        store.startCreate(false, "Team", emptyList(), emptyList())
        // What a recreated screen would do with its form still filled.
        store.enterCreate(false)
        store.startCreate(false, "Team", emptyList(), emptyList())
        assertTrue(store.creations.value.getValue(false).isSending)
        runCurrent()
        assertEquals(1, relay.creates)
        assertEquals("room", store.creations.value.getValue(false).made?.roomId)
    }

    @Test
    fun aDraftAndAnUndecidedSendSurviveTheProcessWithoutTheRoomsMessages() = runTest {
        val file = File.createTempFile("drafts", ".json").apply { delete() }
        relay.sendFailure = lost
        val first = rooms(ChatDraftStore(file)).conversation("room")
        backgroundScope.launch { first.follow() }
        runCurrent()
        first.write("Unsent words")
        first.send("me")
        runCurrent()
        val sent = relay.sends.single()
        val saved = file.readText()
        assertTrue("Unsent words" in saved)
        assertTrue("Words of m1" !in saved)

        val drafts = ChatDraftStore(file)
        val again = rooms(drafts).conversation("room")
        assertEquals("Unsent words", again.draft.text)
        assertEquals(sent, again.draft.uncertain)
        relay.sendFailure = null
        backgroundScope.launch { again.follow() }
        runCurrent()
        again.send("me")
        runCurrent()
        assertEquals(sent.clientMessageId, relay.sends.last().clientMessageId)
        assertTrue(!file.exists())
    }

    @Test
    fun aDraftGoesWithTheAccessToItsRoom() = runTest {
        val drafts = ChatDraftStore(null)
        val room = rooms(drafts).conversation("room")
        backgroundScope.launch { room.follow() }
        runCurrent()
        room.write("a draft")
        relay.syncFailure = refused(404, "not_found")
        advanceTimeBy(3_100)
        assertEquals("", ChatDraftStore.key("ws_a", "${ChatDraftStore.ROOM_DRAFT}\u001Froom").let(drafts::draft))
    }
}
