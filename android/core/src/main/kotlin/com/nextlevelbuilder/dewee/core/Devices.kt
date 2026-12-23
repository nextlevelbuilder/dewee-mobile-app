package com.nextlevelbuilder.dewee.core

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

enum class DeviceKind(override val wire: String) : WireValue {
    BROWSER("browser"),
    DESKTOP("desktop"),
    UNKNOWN("unknown"),
}

object DeviceKindSerializer : OpenEnumSerializer<DeviceKind>("DeviceKind", DeviceKind.entries, DeviceKind.UNKNOWN)

enum class DeviceState(override val wire: String) : WireValue {
    ONLINE("online"),
    OFFLINE("offline"),
    REVOKED("revoked"),
    UNKNOWN("unknown"),
}

object DeviceStateSerializer :
    OpenEnumSerializer<DeviceState>("DeviceState", DeviceState.entries, DeviceState.UNKNOWN)

@Serializable
data class Device(
    val id: String,
    @Serializable(with = DeviceKindSerializer::class) val kind: DeviceKind,
    val name: String,
    @Serializable(with = DeviceStateSerializer::class) val state: DeviceState,
    val platform: String? = null,
    @SerialName("broker_version") val brokerVersion: String? = null,
    @SerialName("last_seen_at") val lastSeenAt: String? = null,
) {
    init {
        require(id.isNotEmpty()) { "id is empty" }
    }
}

@Serializable
data class DeviceList(val devices: List<Device>)

@Serializable
data class DeviceEnvelope(val device: Device)

enum class DeviceGrantState(override val wire: String) : WireValue {
    ACTIVE("active"),
    EXPIRED("expired"),
    REVOKED("revoked"),
    UNKNOWN("unknown"),
}

object DeviceGrantStateSerializer :
    OpenEnumSerializer<DeviceGrantState>("DeviceGrantState", DeviceGrantState.entries, DeviceGrantState.UNKNOWN)

/**
 * What an agent may do on a device. The shared fields are always there; the rest depends on
 * [kind], and a kind this build does not know is shown with [scopeSummary] only.
 */
@Serializable
data class DeviceGrant(
    val id: String,
    @Serializable(with = DeviceKindSerializer::class) val kind: DeviceKind,
    @SerialName("device_id") val deviceId: String,
    @SerialName("scope_summary") val scopeSummary: String,
    @Serializable(with = DeviceGrantStateSerializer::class) val state: DeviceGrantState,
    @SerialName("expires_at") val expiresAt: String? = null,
    val agents: List<GrantAgent> = emptyList(),
    val access: String? = null,
    val sites: List<String> = emptyList(),
    @SerialName("tab_only") val tabOnly: Boolean = false,
    val mode: GrantMode? = null,
    val resource: String? = null,
    val actions: List<String> = emptyList(),
    @SerialName("session_id") val sessionId: String? = null,
    val agent: GrantAgent? = null,
) {
    init {
        require(id.isNotEmpty()) { "id is empty" }
        require(deviceId.isNotEmpty()) { "device_id is empty" }
    }

    /** Every agent the grant names, whichever kind of device it is for. */
    val grantedAgents: List<GrantAgent>
        get() = agents + listOfNotNull(agent)
}

@Serializable
data class GrantAgent(
    val id: String,
    val name: String = "",
)

@Serializable
data class GrantMode(
    val access: String? = null,
    val presence: String? = null,
)

@Serializable
data class DeviceGrantList(val grants: List<DeviceGrant>)

@Serializable
data class DeviceGrantEnvelope(val grant: DeviceGrant)
