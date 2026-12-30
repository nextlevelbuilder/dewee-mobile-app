package com.nextlevelbuilder.dewee.network

import com.nextlevelbuilder.dewee.core.RoomAcceptRequest
import com.nextlevelbuilder.dewee.core.RoomAccepted
import com.nextlevelbuilder.dewee.core.RoomAddMemberRequest
import com.nextlevelbuilder.dewee.core.RoomAgentRequest
import com.nextlevelbuilder.dewee.core.RoomCreateRequest
import com.nextlevelbuilder.dewee.core.RoomDefaultsRequest
import com.nextlevelbuilder.dewee.core.RoomDetails
import com.nextlevelbuilder.dewee.core.RoomDirectory
import com.nextlevelbuilder.dewee.core.RoomDmRequest
import com.nextlevelbuilder.dewee.core.RoomEnvelope
import com.nextlevelbuilder.dewee.core.RoomIdRequest
import com.nextlevelbuilder.dewee.core.RoomList
import com.nextlevelbuilder.dewee.core.RoomListRequest
import com.nextlevelbuilder.dewee.core.RoomMemberHistoryRequest
import com.nextlevelbuilder.dewee.core.RoomMemberRequest
import com.nextlevelbuilder.dewee.core.RoomMessagePage
import com.nextlevelbuilder.dewee.core.RoomPageRequest
import com.nextlevelbuilder.dewee.core.RoomReadRequest
import com.nextlevelbuilder.dewee.core.RoomSendRequest
import com.nextlevelbuilder.dewee.core.RoomSendResult
import com.nextlevelbuilder.dewee.core.RoomSyncPage
import com.nextlevelbuilder.dewee.core.RoomUpdateRequest
import kotlinx.serialization.KSerializer

/** Rooms and direct messages. Every operation is a POST with a closed body and no query. */
interface RoomRelay {
    suspend fun roomDirectory(workspaceId: String): RoomDirectory

    suspend fun rooms(workspaceId: String, request: RoomListRequest): RoomList

    suspend fun createRoom(workspaceId: String, request: RoomCreateRequest): RoomEnvelope

    suspend fun directMessage(workspaceId: String, request: RoomDmRequest): RoomEnvelope

    suspend fun room(workspaceId: String, request: RoomIdRequest): RoomDetails

    suspend fun addRoomMember(workspaceId: String, request: RoomAddMemberRequest): RoomAccepted

    suspend fun removeRoomMember(workspaceId: String, request: RoomMemberRequest): RoomAccepted

    suspend fun roomMemberHistory(workspaceId: String, request: RoomMemberHistoryRequest): RoomAccepted

    suspend fun roomDefaults(workspaceId: String, request: RoomDefaultsRequest): RoomEnvelope

    suspend fun updateRoom(workspaceId: String, request: RoomUpdateRequest): RoomEnvelope

    suspend fun addRoomAgent(workspaceId: String, request: RoomAgentRequest): RoomAccepted

    suspend fun removeRoomAgent(workspaceId: String, request: RoomAgentRequest): RoomAccepted

    suspend fun roomMessages(workspaceId: String, request: RoomPageRequest): RoomMessagePage

    suspend fun sendRoomMessage(workspaceId: String, request: RoomSendRequest): RoomSendResult

    suspend fun syncRoom(workspaceId: String, request: RoomPageRequest): RoomSyncPage

    suspend fun markRoomRead(workspaceId: String, request: RoomReadRequest): RoomAccepted

    suspend fun acceptRoomResult(workspaceId: String, request: RoomAcceptRequest): RoomAccepted
}

internal class RoomRoutes(private val calls: MemberCalls) : RoomRelay {
    private suspend fun <B, T> call(workspaceId: String, op: String, body: KSerializer<B>, value: B, answer: KSerializer<T>): T =
        calls.post(calls.workspaceUrl(workspaceId, "rooms", op), jsonBody(body, value), answer)

    override suspend fun roomDirectory(workspaceId: String): RoomDirectory =
        calls.post(calls.workspaceUrl(workspaceId, "rooms", "directory"), emptyJsonBody(), RoomDirectory.serializer())

    override suspend fun rooms(workspaceId: String, request: RoomListRequest) =
        call(workspaceId, "list", RoomListRequest.serializer(), request, RoomList.serializer())

    override suspend fun createRoom(workspaceId: String, request: RoomCreateRequest) =
        call(workspaceId, "create", RoomCreateRequest.serializer(), request, RoomEnvelope.serializer())

    override suspend fun directMessage(workspaceId: String, request: RoomDmRequest) =
        call(workspaceId, "dm", RoomDmRequest.serializer(), request, RoomEnvelope.serializer())

    override suspend fun room(workspaceId: String, request: RoomIdRequest) =
        call(workspaceId, "get", RoomIdRequest.serializer(), request, RoomDetails.serializer())

    override suspend fun addRoomMember(workspaceId: String, request: RoomAddMemberRequest) =
        call(workspaceId, "add_member", RoomAddMemberRequest.serializer(), request, RoomAccepted.serializer())

    override suspend fun removeRoomMember(workspaceId: String, request: RoomMemberRequest) =
        call(workspaceId, "remove_member", RoomMemberRequest.serializer(), request, RoomAccepted.serializer())

    override suspend fun roomMemberHistory(workspaceId: String, request: RoomMemberHistoryRequest) =
        call(workspaceId, "history", RoomMemberHistoryRequest.serializer(), request, RoomAccepted.serializer())

    override suspend fun roomDefaults(workspaceId: String, request: RoomDefaultsRequest) =
        call(workspaceId, "defaults", RoomDefaultsRequest.serializer(), request, RoomEnvelope.serializer())

    override suspend fun updateRoom(workspaceId: String, request: RoomUpdateRequest) =
        call(workspaceId, "update", RoomUpdateRequest.serializer(), request, RoomEnvelope.serializer())

    override suspend fun addRoomAgent(workspaceId: String, request: RoomAgentRequest) =
        call(workspaceId, "add_agent", RoomAgentRequest.serializer(), request, RoomAccepted.serializer())

    override suspend fun removeRoomAgent(workspaceId: String, request: RoomAgentRequest) =
        call(workspaceId, "remove_agent", RoomAgentRequest.serializer(), request, RoomAccepted.serializer())

    override suspend fun roomMessages(workspaceId: String, request: RoomPageRequest) =
        call(workspaceId, "messages", RoomPageRequest.serializer(), request, RoomMessagePage.serializer())

    override suspend fun sendRoomMessage(workspaceId: String, request: RoomSendRequest) =
        call(workspaceId, "send", RoomSendRequest.serializer(), request, RoomSendResult.serializer())

    override suspend fun syncRoom(workspaceId: String, request: RoomPageRequest): RoomSyncPage {
        require(request.cursor != null) { "sync needs a cursor" }
        return call(workspaceId, "sync", RoomPageRequest.serializer(), request, RoomSyncPage.serializer())
    }

    override suspend fun markRoomRead(workspaceId: String, request: RoomReadRequest) =
        call(workspaceId, "read", RoomReadRequest.serializer(), request, RoomAccepted.serializer())

    override suspend fun acceptRoomResult(workspaceId: String, request: RoomAcceptRequest) =
        call(workspaceId, "accept", RoomAcceptRequest.serializer(), request, RoomAccepted.serializer())
}
