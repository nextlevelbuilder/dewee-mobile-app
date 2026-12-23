package com.nextlevelbuilder.dewee.more

import com.nextlevelbuilder.dewee.core.DecisionOutcome
import com.nextlevelbuilder.dewee.core.DecisionOutcomes
import com.nextlevelbuilder.dewee.core.Device
import com.nextlevelbuilder.dewee.core.DeviceGrant
import com.nextlevelbuilder.dewee.core.DeviceState
import com.nextlevelbuilder.dewee.core.IdempotencyKey
import com.nextlevelbuilder.dewee.core.WorkIds
import com.nextlevelbuilder.dewee.network.RelayError
import com.nextlevelbuilder.dewee.network.WorkspaceControlRelay
import com.nextlevelbuilder.dewee.network.toDecisionOutcome
import com.nextlevelbuilder.dewee.workspace.LiveRead
import com.nextlevelbuilder.dewee.workspace.LoadState
import com.nextlevelbuilder.dewee.workspace.WorkspaceSession
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch

/** The person's enrolled devices and what agents may do on them, read together so they agree. */
data class DeviceAccess(val devices: List<Device>, val grants: List<DeviceGrant>) {
    /** The grants of a device that is no longer listed. */
    val grantsElsewhere: List<DeviceGrant> get() = grants.filter { grant -> devices.none { it.id == grant.deviceId } }

    fun grantsOn(device: Device): List<DeviceGrant> = grants.filter { it.deviceId == device.id }
}

sealed interface RevokeTarget {
    val id: String

    data class OfDevice(val device: Device) : RevokeTarget {
        override val id: String get() = device.id
    }

    data class OfGrant(val grant: DeviceGrant, val deviceName: String) : RevokeTarget {
        override val id: String get() = grant.id
    }
}

/** One revoke, from the question to what the server answered. */
data class Revoke(
    val target: RevokeTarget,
    val isSending: Boolean = false,
    /** Null until something is known; nothing counts as revoked before the server says so. */
    val outcome: DecisionOutcome? = null,
    /** The request id of a failed answer, to copy for support. */
    val requestId: String? = null,
)

class DevicesStore(private val session: WorkspaceSession, private val relay: WorkspaceControlRelay) {
    val access = LiveRead(session, isEmpty = { it.devices.isEmpty() && it.grants.isEmpty() }, read = ::read)

    private val mutableRevoke = MutableStateFlow<Revoke?>(null)

    /** The revoke being asked, sent or explained. It is kept here so turning the device does not lose it. */
    val revoke: StateFlow<Revoke?> = mutableRevoke.asStateFlow()

    /** One key per confirmed revoke, kept until its outcome is known, so a repeat never acts twice. */
    private val keys = mutableMapOf<String, IdempotencyKey>()

    private suspend fun read(): DeviceAccess = coroutineScope {
        val devices = async { relay.devices(session.workspaceId).devices }
        val grants = async { relay.deviceGrants(session.workspaceId).grants }
        awaitAll(devices, grants)
        DeviceAccess(
            // A revoked device is no longer enrolled.
            devices.await().filter { it.state != DeviceState.REVOKED }.distinctBy { it.id },
            grants.await().distinctBy { it.id },
        )
    }

    fun canRevoke(device: Device): Boolean = device.state != DeviceState.REVOKED && WorkIds.isUuid(device.id)

    /** Opens the question. Nothing is sent before [confirm]. */
    fun ask(target: RevokeTarget) {
        if (revoke.value?.isSending == true || !target.isRevocable()) return
        mutableRevoke.value = Revoke(target)
    }

    /** Closes the dialog. A revoke already sent goes on, and the list is read again when it ends. */
    fun dismiss() {
        mutableRevoke.value = null
    }

    fun confirm() {
        val asked = revoke.value ?: return
        if (asked.isSending || (asked.outcome != null && !canRetry(asked, access.state.value, access.isRefreshing.value))) return
        val target = asked.target
        val key = keys.getOrPut(target.id, IdempotencyKey::create)
        val sending = Revoke(target, isSending = true)
        mutableRevoke.value = sending
        session.scope.launch {
            val answered = try {
                Revoke(target, outcome = session.confirmed { send(target, key) })
            } catch (e: RelayError) {
                Revoke(target, outcome = e.toDecisionOutcome(), requestId = e.requestId)
            }
            if (answered.outcome != DecisionOutcome.Unknown && answered.outcome != DecisionOutcome.NotSent) keys.remove(target.id)
            // Until this read ends, the list says nothing about what the revoke did.
            access.refresh()
            if (revoke.value === sending) mutableRevoke.value = answered
        }
    }

    private suspend fun send(target: RevokeTarget, key: IdempotencyKey): DecisionOutcome = when (target) {
        is RevokeTarget.OfDevice -> {
            val answer = relay.revokeDevice(session.workspaceId, target.id, key)
            if (answer.id == target.id) DecisionOutcomes.ofDeviceRevoke(answer) else DecisionOutcome.Unknown
        }
        is RevokeTarget.OfGrant -> {
            val answer = relay.revokeDeviceGrant(session.workspaceId, target.id, key)
            if (answer.id == target.id) DecisionOutcomes.ofGrantRevoke(answer) else DecisionOutcome.Unknown
        }
    }

    private fun RevokeTarget.isRevocable(): Boolean = when (this) {
        is RevokeTarget.OfDevice -> canRevoke(device)
        is RevokeTarget.OfGrant -> grant.canBeRevoked
    }

    /**
     * Trying again is offered when nothing was sent, or when the outcome is unknown and the list,
     * read again since, still shows the item. It always repeats the same confirmed revoke.
     */
    fun canRetry(revoke: Revoke, state: LoadState<DeviceAccess>, isRefreshing: Boolean): Boolean = when (revoke.outcome) {
        DecisionOutcome.NotSent -> true
        DecisionOutcome.Unknown -> !isRefreshing && state is LoadState.Content && state.problem == null && state.value.stillHas(revoke.target)
        else -> false
    }

    private fun DeviceAccess.stillHas(target: RevokeTarget): Boolean = when (target) {
        is RevokeTarget.OfDevice -> devices.any { it.id == target.id }
        is RevokeTarget.OfGrant -> grants.any { it.id == target.id && it.canBeRevoked }
    }
}

/**
 * An unknown revoke whose item is gone from the list read afterwards: it took effect, or someone
 * else ended it. Either way the access is over.
 */
fun isGoneAfterUnknown(revoke: Revoke, state: LoadState<DeviceAccess>, isRefreshing: Boolean): Boolean {
    if (revoke.outcome != DecisionOutcome.Unknown || isRefreshing) return false
    return when (state) {
        LoadState.Empty -> true
        is LoadState.Content -> state.problem == null && when (val target = revoke.target) {
            is RevokeTarget.OfDevice -> state.value.devices.none { it.id == target.id }
            is RevokeTarget.OfGrant -> state.value.grants.none { it.id == target.id && it.canBeRevoked }
        }
        else -> false
    }
}
