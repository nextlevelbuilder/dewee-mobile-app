package com.nextlevelbuilder.dewee.core

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

/** `state`, `preset` and `runtime` are short identifiers from sets that may grow, never free text. */
private val DEVBOX_WORD = Regex("^[a-z][a-z0-9_-]{0,31}$")
private val DEVBOX_REVISION = Regex("^[A-Za-z0-9_-]{1,128}$")

object CanControlSerializer : WireFlagSerializer("can_control")

object TruncatedSerializer : WireFlagSerializer("truncated")

object ChecksWaitingSerializer : WireFlagSerializer("checks_waiting")

/**
 * A DevBox as the person may read it. Controls are offered only when [canControl] is true, and
 * [revision] goes back with an action exactly as it came.
 */
@Serializable
data class DevBox(
    val id: String,
    val name: String,
    val state: String,
    val preset: String,
    val revision: String? = null,
    @SerialName("can_control") val canControl: @Serializable(with = CanControlSerializer::class) Boolean = false,
) {
    init {
        require(id.isNotEmpty()) { "id is empty" }
        require(DEVBOX_WORD.matches(state)) { "state is malformed" }
        require(DEVBOX_WORD.matches(preset)) { "preset is malformed" }
        require(revision == null || DEVBOX_REVISION.matches(revision)) { "revision is malformed" }
    }

    val lifecycle: DevBoxState get() = DevBoxState.entries.firstOrNull { it.wire == state } ?: DevBoxState.UNKNOWN
}

/** The states this build has words for; a later one reads as unknown and offers no action. */
enum class DevBoxState(val wire: String) {
    UNPROVISIONED("unprovisioned"),
    PROVISIONING("provisioning"),
    READY("ready"),
    SLEEPING("sleeping"),
    STOPPED("stopped"),
    FAILED("failed"),
    UNKNOWN(""),
}

/** [truncated]: the person may read more boxes than the list holds. */
@Serializable
data class DevBoxList(val devboxes: List<DevBox>, val truncated: @Serializable(with = TruncatedSerializer::class) Boolean)

@Serializable
data class DevBoxEnvelope(val devbox: DevBox)

/** One task's run on a box. No prompt, output, repository or person is part of it. */
@Serializable
data class DevBoxTask(
    val id: String,
    val runtime: String,
    val state: String,
    @SerialName("created_at") val createdAt: String,
    @SerialName("started_at") val startedAt: String?,
    @SerialName("finished_at") val finishedAt: String?,
) {
    init {
        require(id.isNotEmpty()) { "id is empty" }
        require(DEVBOX_WORD.matches(runtime)) { "runtime is malformed" }
        require(DEVBOX_WORD.matches(state)) { "state is malformed" }
    }
}

/** Newest first. */
@Serializable
data class DevBoxTaskList(val tasks: List<DevBoxTask>)

@Serializable
data class DevBoxControlRequest(
    val revision: String,
    /** Sent only after the person confirmed that running work may be interrupted. */
    @SerialName("interrupt_tasks") val interruptTasks: Boolean? = null,
) {
    init {
        require(DEVBOX_REVISION.matches(revision)) { "revision is malformed" }
    }
}

@Serializable
data class DevBoxControlResult(
    val devbox: DevBox,
    /** Finished work on the box still waits for its checks. */
    @SerialName("checks_waiting") val checksWaiting: @Serializable(with = ChecksWaitingSerializer::class) Boolean = false,
)
