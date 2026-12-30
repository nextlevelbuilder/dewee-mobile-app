package com.nextlevelbuilder.dewee.network

import com.nextlevelbuilder.dewee.core.RelayJson
import com.nextlevelbuilder.dewee.core.SessionKeys
import com.nextlevelbuilder.dewee.core.SetupActionConflictBody
import com.nextlevelbuilder.dewee.core.SetupActionList
import com.nextlevelbuilder.dewee.core.SetupRespondRequest
import com.nextlevelbuilder.dewee.core.SetupRespondResult
import com.nextlevelbuilder.dewee.core.SetupResponse

/** Setup cards of a chat. They need the `actions` scope and the workspace's setup actions. */
interface SetupActionsRelay {
    suspend fun setupActions(workspaceId: String, sessionKey: String): SetupActionList

    /** The same answer sent again gets the stored outcome; a different one is a [RelayError.SetupConflict]. */
    suspend fun respondSetupAction(workspaceId: String, actionId: String, response: SetupResponse): SetupRespondResult
}

internal class SetupActionRoutes(private val calls: MemberCalls) : SetupActionsRelay {
    override suspend fun setupActions(workspaceId: String, sessionKey: String): SetupActionList {
        require(SessionKeys.isValid(sessionKey)) { "session_key is malformed" }
        return calls.get(calls.workspaceUrl(workspaceId, "actions").with("session_key" to sessionKey), SetupActionList.serializer())
    }

    override suspend fun respondSetupAction(workspaceId: String, actionId: String, response: SetupResponse): SetupRespondResult {
        val body = jsonBody(SetupRespondRequest.serializer(), SetupRespondRequest(response))
        require(body.contentLength() <= SetupRespondRequest.MAX_BYTES + ENVELOPE_BYTES) { "answer is too long" }
        return calls.post(
            calls.workspaceUrl(workspaceId, "actions", uuid(actionId), "respond"),
            body,
            SetupRespondResult.serializer(),
            conflict = ConflictReader { text, requestId ->
                val conflict = RelayJson.json.decodeFromString(SetupActionConflictBody.serializer(), text)
                RelayError.SetupConflict(conflict.error, requestId, conflict.action)
            },
        )
    }

    private companion object {
        const val ENVELOPE_BYTES = 64
    }
}
