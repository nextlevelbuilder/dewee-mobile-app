package com.nextlevelbuilder.dewee.network

import com.nextlevelbuilder.dewee.core.Device
import com.nextlevelbuilder.dewee.core.DeviceEnvelope
import com.nextlevelbuilder.dewee.core.DeviceGrant
import com.nextlevelbuilder.dewee.core.DeviceGrantEnvelope
import com.nextlevelbuilder.dewee.core.DeviceGrantList
import com.nextlevelbuilder.dewee.core.DeviceList
import com.nextlevelbuilder.dewee.core.IdempotencyKey
import com.nextlevelbuilder.dewee.core.WorkspaceFeatureFlag
import com.nextlevelbuilder.dewee.core.WorkspaceFeatureFlags
import com.nextlevelbuilder.dewee.core.WorkspaceFeatureResult
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

/** Devices, what agents may do on them, and the workspace's features. */
interface WorkspaceControlRelay {
    suspend fun devices(workspaceId: String): DeviceList

    suspend fun deviceGrants(workspaceId: String): DeviceGrantList

    /** Revoked only when the returned device says so. A retry passes the same key. */
    suspend fun revokeDevice(workspaceId: String, deviceId: String, key: IdempotencyKey): Device

    suspend fun revokeDeviceGrant(workspaceId: String, grantId: String, key: IdempotencyKey): DeviceGrant

    suspend fun featureFlags(workspaceId: String): WorkspaceFeatureFlags

    /** Sets the workspace's own value of a feature; null goes back to the system value. */
    suspend fun setFeatureFlag(workspaceId: String, flagId: String, enabled: Boolean?): WorkspaceFeatureResult
}

internal class WorkspaceControlRoutes(private val calls: MemberCalls) : WorkspaceControlRelay {
    override suspend fun devices(workspaceId: String): DeviceList =
        calls.get(calls.workspaceUrl(workspaceId, "devices"), DeviceList.serializer())

    override suspend fun deviceGrants(workspaceId: String): DeviceGrantList =
        calls.get(calls.workspaceUrl(workspaceId, "devices", "grants"), DeviceGrantList.serializer())

    override suspend fun revokeDevice(workspaceId: String, deviceId: String, key: IdempotencyKey): Device = calls.post(
        calls.workspaceUrl(workspaceId, "devices", uuid(deviceId), "revoke"),
        emptyJsonBody(),
        DeviceEnvelope.serializer(),
        key,
    ).device

    override suspend fun revokeDeviceGrant(workspaceId: String, grantId: String, key: IdempotencyKey): DeviceGrant = calls.post(
        calls.workspaceUrl(workspaceId, "devices", "grants", uuid(grantId), "revoke"),
        emptyJsonBody(),
        DeviceGrantEnvelope.serializer(),
        key,
    ).grant

    override suspend fun featureFlags(workspaceId: String): WorkspaceFeatureFlags =
        calls.get(calls.workspaceUrl(workspaceId, "feature-flags"), WorkspaceFeatureFlags.serializer())

    override suspend fun setFeatureFlag(workspaceId: String, flagId: String, enabled: Boolean?): WorkspaceFeatureResult {
        require(WorkspaceFeatureFlag.isId(flagId)) { "flag id is malformed" }
        // A null must be sent: it is what clears the workspace's own value.
        val body = JsonObject(mapOf("enabled" to JsonPrimitive(enabled)))
        return calls.put(
            calls.workspaceUrl(workspaceId, "feature-flags", flagId),
            jsonBody(JsonObject.serializer(), body),
            WorkspaceFeatureResult.serializer(),
        )
    }
}
