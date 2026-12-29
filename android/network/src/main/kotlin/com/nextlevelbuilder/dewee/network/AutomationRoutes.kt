package com.nextlevelbuilder.dewee.network

import com.nextlevelbuilder.dewee.core.AutomationPauseRequest
import com.nextlevelbuilder.dewee.core.AutomationState
import com.nextlevelbuilder.dewee.core.IdempotencyKey

/** "Pause all" and "Resume" for the whole workspace, and what is running. */
interface AutomationRelay {
    /** Any member. */
    suspend fun automationStatus(workspaceId: String): AutomationState

    /** Owners and admins. A new [key] for each action of the person; the same one only to retry it. */
    suspend fun pauseAllAutomations(workspaceId: String, key: IdempotencyKey, reason: String? = null): AutomationState

    suspend fun resumeAutomations(workspaceId: String, key: IdempotencyKey): AutomationState
}

internal class AutomationRoutes(private val calls: MemberCalls) : AutomationRelay {
    override suspend fun automationStatus(workspaceId: String): AutomationState =
        calls.get(calls.workspaceUrl(workspaceId, "automation", "status"), AutomationState.serializer())

    override suspend fun pauseAllAutomations(workspaceId: String, key: IdempotencyKey, reason: String?): AutomationState = calls.post(
        calls.workspaceUrl(workspaceId, "automation", "pause-all"),
        jsonBody(AutomationPauseRequest.serializer(), AutomationPauseRequest(reason?.trim()?.ifEmpty { null })),
        AutomationState.serializer(),
        key,
    )

    override suspend fun resumeAutomations(workspaceId: String, key: IdempotencyKey): AutomationState = calls.post(
        calls.workspaceUrl(workspaceId, "automation", "resume"),
        emptyJsonBody(),
        AutomationState.serializer(),
        key,
    )
}
