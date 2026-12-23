package com.nextlevelbuilder.dewee.more

import com.nextlevelbuilder.dewee.core.DecisionOutcome
import com.nextlevelbuilder.dewee.core.DecisionRefusal
import com.nextlevelbuilder.dewee.core.Device
import com.nextlevelbuilder.dewee.core.DeviceEnvelope
import com.nextlevelbuilder.dewee.core.DeviceGrant
import com.nextlevelbuilder.dewee.core.DeviceGrantEnvelope
import com.nextlevelbuilder.dewee.core.DeviceGrantList
import com.nextlevelbuilder.dewee.core.DeviceGrantState
import com.nextlevelbuilder.dewee.core.DeviceList
import com.nextlevelbuilder.dewee.core.DeviceKind
import com.nextlevelbuilder.dewee.core.DeviceState
import com.nextlevelbuilder.dewee.core.GrantMode
import com.nextlevelbuilder.dewee.core.IdempotencyKey
import com.nextlevelbuilder.dewee.network.RelayError
import com.nextlevelbuilder.dewee.network.WorkspaceControlRelay
import com.nextlevelbuilder.dewee.workspace.LoadState
import com.nextlevelbuilder.dewee.workspace.fixture
import com.nextlevelbuilder.dewee.workspace.offline
import com.nextlevelbuilder.dewee.workspace.refused
import com.nextlevelbuilder.dewee.workspace.session
import com.nextlevelbuilder.dewee.workspace.unexpected
import java.io.IOException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class DevicesStoreTest {
    private class FakeControl : WorkspaceControlRelay by unexpected() {
        var devices = fixture("devices-ok.json", DeviceList.serializer()).devices
        var grants = fixture("device-grants-ok.json", DeviceGrantList.serializer()).grants
        val keys = mutableListOf<IdempotencyKey>()
        var reads = 0
        var revokeDevice: suspend () -> Device = { fixture("device-revoke-ok.json", DeviceEnvelope.serializer()).device }
        var revokeGrant: suspend () -> DeviceGrant = { fixture("device-grant-revoke-ok.json", DeviceGrantEnvelope.serializer()).grant }

        override suspend fun devices(workspaceId: String): DeviceList {
            reads += 1
            return DeviceList(devices)
        }

        override suspend fun deviceGrants(workspaceId: String) = DeviceGrantList(grants)

        override suspend fun revokeDevice(workspaceId: String, deviceId: String, key: IdempotencyKey): Device {
            keys += key
            return revokeDevice()
        }

        override suspend fun revokeDeviceGrant(workspaceId: String, grantId: String, key: IdempotencyKey): DeviceGrant {
            keys += key
            return revokeGrant()
        }
    }

    private val relay = FakeControl()
    private val browser get() = relay.devices.first { it.kind == DeviceKind.BROWSER }
    private val lost = RelayError.Network("req-lost", IOException("synthetic"), mayHaveReachedServer = true)

    private fun TestScope.scope() = CoroutineScope(SupervisorJob() + StandardTestDispatcher(testScheduler))

    private fun TestScope.opened(): DevicesStore {
        val store = DevicesStore(session(scope()), relay)
        store.access.ensureLoaded()
        advanceUntilIdle()
        return store
    }

    private fun DevicesStore.canRetryNow() = canRetry(revoke.value!!, access.state.value, access.isRefreshing.value)

    @Test
    fun askingSendsNothingAndTheServersAnswerEndsIt() = runTest {
        val store = opened()
        store.ask(RevokeTarget.OfDevice(browser))
        advanceUntilIdle()
        assertTrue(relay.keys.isEmpty())
        assertNull(store.revoke.value?.outcome)
        relay.revokeDevice = {
            fixture("device-revoke-ok.json", DeviceEnvelope.serializer()).device.also { relay.devices = relay.devices.filter { it.kind != DeviceKind.BROWSER } }
        }
        store.confirm()
        store.confirm()
        assertTrue(store.revoke.value!!.isSending)
        advanceUntilIdle()
        assertEquals(1, relay.keys.size)
        assertEquals(DecisionOutcome.Resolved, store.revoke.value?.outcome)
        assertTrue((store.access.state.value as LoadState.Content).value.devices.none { it.kind == DeviceKind.BROWSER })
    }

    @Test
    fun anAnswerThatDoesNotSayRevokedIsNotASuccess() = runTest {
        val store = opened()
        store.ask(RevokeTarget.OfDevice(browser))
        relay.revokeDevice = { browser }
        store.confirm()
        advanceUntilIdle()
        assertEquals(DecisionOutcome.Unknown, store.revoke.value?.outcome)
    }

    @Test
    fun anUnknownOutcomeIsRepeatedOnlyWithTheSameKeyAndOnlyWhileItIsStillListed() = runTest {
        val store = opened()
        relay.revokeDevice = { throw lost }
        store.ask(RevokeTarget.OfDevice(browser))
        store.confirm()
        advanceUntilIdle()
        val unknown = store.revoke.value!!
        assertEquals(DecisionOutcome.Unknown, unknown.outcome)
        assertEquals("req-lost", unknown.requestId)
        assertTrue(store.canRetryNow())
        assertFalse(store.canRetry(unknown, store.access.state.value, isRefreshing = true))
        // Closing the question and asking again is still the same confirmed revoke.
        store.dismiss()
        store.ask(RevokeTarget.OfDevice(browser))
        store.confirm()
        advanceUntilIdle()
        assertEquals(relay.keys[0], relay.keys[1])
        relay.devices = relay.devices.filter { it.kind != DeviceKind.BROWSER }
        store.access.refresh()
        advanceUntilIdle()
        assertFalse(store.canRetryNow())
        assertTrue(isGoneAfterUnknown(store.revoke.value!!, store.access.state.value, isRefreshing = false))
        store.confirm()
        advanceUntilIdle()
        assertEquals(2, relay.keys.size)
    }

    @Test
    fun aRefusalIsFinalAndTheNextQuestionIsANewOne() = runTest {
        val store = opened()
        relay.revokeDevice = { throw refused(403, "forbidden") }
        store.ask(RevokeTarget.OfDevice(browser))
        store.confirm()
        advanceUntilIdle()
        assertEquals(DecisionOutcome.Refused(DecisionRefusal.ACCESS), store.revoke.value?.outcome)
        assertEquals(WriteResult.DENIED, store.revoke.value?.outcome?.toWriteResult())
        assertEquals("req-403", store.revoke.value?.requestId)
        assertFalse(store.canRetryNow())
        store.confirm()
        advanceUntilIdle()
        assertEquals(1, relay.keys.size)
        store.ask(RevokeTarget.OfDevice(browser))
        store.confirm()
        advanceUntilIdle()
        assertNotEquals(relay.keys[0], relay.keys[1])
    }

    @Test
    fun somethingAlreadyGoneOrChangedIsReadAgain() = runTest {
        val store = opened()
        for (error in listOf(refused(404, "not_found"), refused(409, "conflict"))) {
            relay.revokeGrant = { throw error }
            val before = relay.reads
            store.ask(RevokeTarget.OfGrant(relay.grants.first { it.canBeRevoked }, "Browser"))
            store.confirm()
            advanceUntilIdle()
            assertEquals(WriteResult.GONE, store.revoke.value?.outcome?.toWriteResult())
            assertTrue(relay.reads > before)
        }
    }

    @Test
    fun whatNeverLeftTheDeviceCanBeSentAgainAtOnce() = runTest {
        val store = opened()
        relay.revokeDevice = { throw offline }
        store.ask(RevokeTarget.OfDevice(browser))
        store.confirm()
        advanceUntilIdle()
        assertEquals(DecisionOutcome.NotSent, store.revoke.value?.outcome)
        assertTrue(store.canRetryNow())
        store.confirm()
        advanceUntilIdle()
        assertEquals(relay.keys[0], relay.keys[1])
    }

    @Test
    fun aConfirmedRevokeFinishesAfterTheWorkspaceIsClosed() = runTest {
        val opened = session(scope())
        val store = DevicesStore(opened, relay)
        store.access.ensureLoaded()
        advanceUntilIdle()
        val gate = CompletableDeferred<Unit>()
        var isDone = false
        relay.revokeDevice = {
            gate.await()
            isDone = true
            fixture("device-revoke-ok.json", DeviceEnvelope.serializer()).device
        }
        store.ask(RevokeTarget.OfDevice(browser))
        store.confirm()
        testScheduler.runCurrent()
        opened.close()
        gate.complete(Unit)
        advanceUntilIdle()
        assertTrue(isDone)
        assertNull(store.revoke.value?.outcome)
    }

    @Test
    fun onlyKnownActiveAccessIsOfferedForRevoking() = runTest {
        val store = opened()
        val active = relay.grants.first { it.canBeRevoked }
        for (state in DeviceGrantState.entries - DeviceGrantState.ACTIVE) assertFalse(active.copy(state = state).canBeRevoked)
        assertFalse(active.copy(kind = DeviceKind.UNKNOWN).canBeRevoked)
        assertFalse(active.copy(id = "../x").canBeRevoked)
        store.ask(RevokeTarget.OfGrant(active.copy(state = DeviceGrantState.EXPIRED), "Browser"))
        assertNull(store.revoke.value)
        assertFalse(store.canRevoke(browser.copy(state = DeviceState.REVOKED)))
    }

    @Test
    fun aGrantOfAnUnlistedDeviceIsStillShown() {
        val grants = relay.grants
        val access = DeviceAccess(emptyList(), grants)
        assertEquals(grants, access.grantsElsewhere)
        assertEquals(grants.filter { it.deviceId == browser.id }, DeviceAccess(relay.devices, grants).grantsOn(browser))
    }

    @Test
    fun accessIsDescribedOrSaidToBeUnknownButNeverGuessed() {
        val grant = relay.grants.first { it.kind == DeviceKind.BROWSER }
        assertEquals(GrantAccess.Browser(false, grant.sites, grant.tabOnly), grant.copy(access = "read").describedAccess)
        assertEquals(GrantAccess.Browser(true, grant.sites, grant.tabOnly), grant.copy(access = "control").describedAccess)
        assertEquals(GrantAccess.Unknown, grant.copy(access = "later").describedAccess)
        val desktop = grant.copy(
            kind = DeviceKind.DESKTOP,
            mode = GrantMode("control", "background"),
            resource = "app: Notes",
            actions = listOf("pointer.click", "pointer.click", "later.action"),
        )
        assertEquals(
            GrantAccess.Desktop(true, false, DesktopTarget.App("Notes"), listOf(GrantAction.CLICK), 1),
            desktop.describedAccess,
        )
        assertEquals(GrantAccess.Unknown, desktop.copy(mode = GrantMode("later", "background")).describedAccess)
        assertEquals(GrantAccess.Unknown, desktop.copy(mode = null).describedAccess)
        assertEquals(GrantAccess.Unknown, desktop.copy(kind = DeviceKind.UNKNOWN).describedAccess)
        fun target(resource: String?) = (desktop.copy(resource = resource).describedAccess as GrantAccess.Desktop).target
        assertEquals(DesktopTarget.WholeDesktop, target("desktop:all"))
        assertEquals(DesktopTarget.Folder, target("folder:x"))
        assertEquals(DesktopTarget.Other, target("app:"))
        assertEquals(DesktopTarget.Other, target(null))
    }
}
