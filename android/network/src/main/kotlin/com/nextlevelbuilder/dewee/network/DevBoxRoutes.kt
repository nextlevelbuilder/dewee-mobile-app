package com.nextlevelbuilder.dewee.network

import com.nextlevelbuilder.dewee.core.DevBox
import com.nextlevelbuilder.dewee.core.DevBoxControlRequest
import com.nextlevelbuilder.dewee.core.DevBoxControlResult
import com.nextlevelbuilder.dewee.core.DevBoxEnvelope
import com.nextlevelbuilder.dewee.core.DevBoxList
import com.nextlevelbuilder.dewee.core.DevBoxTaskList

enum class DevBoxAction(val segment: String) {
    WAKE("wake"),
    SLEEP("sleep"),
    STOP("stop"),
}

/**
 * DevBoxes. Reading needs the `devbox` scope and never wakes a box; an action needs `devbox_control`
 * too. One call is one attempt: nothing here repeats an action.
 */
interface DevBoxRelay {
    suspend fun devBoxes(workspaceId: String): DevBoxList

    suspend fun devBox(workspaceId: String, devBoxId: String): DevBox

    suspend fun devBoxTasks(workspaceId: String, devBoxId: String): DevBoxTaskList

    suspend fun controlDevBox(
        workspaceId: String,
        devBoxId: String,
        action: DevBoxAction,
        request: DevBoxControlRequest,
    ): DevBoxControlResult
}

internal class DevBoxRoutes(private val calls: MemberCalls) : DevBoxRelay {
    override suspend fun devBoxes(workspaceId: String): DevBoxList =
        calls.get(calls.workspaceUrl(workspaceId, "devboxes"), DevBoxList.serializer())

    override suspend fun devBox(workspaceId: String, devBoxId: String): DevBox =
        calls.get(calls.workspaceUrl(workspaceId, "devboxes", uuid(devBoxId)), DevBoxEnvelope.serializer()).devbox

    override suspend fun devBoxTasks(workspaceId: String, devBoxId: String): DevBoxTaskList =
        calls.get(calls.workspaceUrl(workspaceId, "devboxes", uuid(devBoxId), "tasks"), DevBoxTaskList.serializer())

    override suspend fun controlDevBox(
        workspaceId: String,
        devBoxId: String,
        action: DevBoxAction,
        request: DevBoxControlRequest,
    ): DevBoxControlResult = calls.post(
        calls.workspaceUrl(workspaceId, "devboxes", uuid(devBoxId), action.segment),
        jsonBody(DevBoxControlRequest.serializer(), request),
        DevBoxControlResult.serializer(),
    )
}
