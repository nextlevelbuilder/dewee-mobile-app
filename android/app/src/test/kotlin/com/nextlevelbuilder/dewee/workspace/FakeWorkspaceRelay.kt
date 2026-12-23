package com.nextlevelbuilder.dewee.workspace

import com.nextlevelbuilder.dewee.core.FeatureStatus
import com.nextlevelbuilder.dewee.core.RelayJson
import com.nextlevelbuilder.dewee.core.RelayMeta
import com.nextlevelbuilder.dewee.core.RelaySupports
import com.nextlevelbuilder.dewee.core.Workspace
import com.nextlevelbuilder.dewee.core.WorkspaceCapabilities
import com.nextlevelbuilder.dewee.core.WorkspaceList
import com.nextlevelbuilder.dewee.network.RelayError
import com.nextlevelbuilder.dewee.network.WorkspaceRelay
import java.io.File
import java.io.IOException
import java.lang.reflect.Proxy
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.withContext
import kotlinx.serialization.DeserializationStrategy

/**
 * Test relay for the shell: serves the lists the test sets, or throws [failure]. A gate holds one
 * workspace's capabilities back and answers even when the reader is gone, like a response already
 * on its way. Test-only.
 */
class FakeWorkspaceRelay(vararg initial: Workspace) : WorkspaceRelay {
    var workspaces = initial.toList()
    var supports = RelaySupports()
    var failure: RelayError? = null
    var metaFailure: RelayError? = null
    val features = mutableMapOf<String, Map<String, String>>()
    val gates = mutableMapOf<String, CompletableDeferred<Unit>>()
    var workspaceReads = 0
        private set
    val capabilityReads = mutableListOf<String>()

    override suspend fun meta(): RelayMeta {
        metaFailure?.let { throw it }
        return fixture("meta-ok.json", RelayMeta.serializer()).copy(supports = supports)
    }

    override suspend fun workspaces(): WorkspaceList {
        workspaceReads += 1
        failure?.let { throw it }
        return WorkspaceList(workspaces)
    }

    override suspend fun capabilities(workspaceId: String): WorkspaceCapabilities {
        capabilityReads += workspaceId
        gates[workspaceId]?.let { gate -> withContext(NonCancellable) { gate.await() } }
        failure?.let { throw it }
        return WorkspaceCapabilities(CONTRACT, features[workspaceId].orEmpty().mapValues { FeatureStatus(wireState = it.value) })
    }

    companion object {
        const val CONTRACT = "2026-12-03"
    }
}

fun <T> fixture(file: String, deserializer: DeserializationStrategy<T>): T = RelayJson.json.decodeFromString(
    deserializer,
    File(requireNotNull(System.getProperty("dewee.conformanceDir")), "fixtures/http/$file").readText(),
)

fun workspace(id: String, role: String = "member", status: String = "active") = Workspace(id, "Name of $id", role, status)

fun session(scope: CoroutineScope, role: String = "member", supports: RelaySupports = RelaySupports()) = WorkspaceSession(
    WorkspaceAccess(workspace("ws_a", role), WorkspaceCapabilities(FakeWorkspaceRelay.CONTRACT, emptyMap()), supports),
    scope,
)

val offline = RelayError.Network("req-offline", IOException("synthetic"), mayHaveReachedServer = false)

fun refused(status: Int, code: String) = RelayError.Server(status, code, "", null, "req-$status")

/** The routes of [T] a test does not expect to be called; any call fails it. */
inline fun <reified T : Any> unexpected(): T =
    T::class.java.cast(Proxy.newProxyInstance(T::class.java.classLoader, arrayOf(T::class.java)) { _, method, _ ->
        throw AssertionError("unexpected call to ${method.name}")
    })!!
