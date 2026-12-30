package com.nextlevelbuilder.dewee.core

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

/** `GET /runs/{id}/timeline`. Item types and statuses are open: a new one is still a step. */
@Serializable
data class RunTimeline(
    @SerialName("run_id") val runId: String,
    val items: List<RunTimelineItem>,
    @SerialName("has_more") val hasMore: Boolean,
    /** The run's trace; served only when this person could read it with this sign-in. */
    @SerialName("trace_id") val traceId: String? = null,
)

@Serializable
data class RunTimelineItem(
    val id: String,
    val seq: WireCount,
    val type: String,
    @SerialName("created_at") val createdAt: String,
    val status: String? = null,
    val title: String? = null,
    @SerialName("tool_name") val toolName: String? = null,
)

enum class RunStepState { DONE, CURRENT, FAILED, STOPPED, UNKNOWN }

enum class RunState {
    RUNNING,
    COMPLETED,
    FAILED,
    CANCELLED,
    UNKNOWN,
    ;

    val isFinished: Boolean
        get() = this == COMPLETED || this == FAILED || this == CANCELLED
}

data class RunStep(
    val key: String,
    /** The server's title, else the tool; null when the step has neither. */
    val title: String?,
    val type: String,
    val state: RunStepState,
    val toolName: String?,
    val startedAt: String,
    val endedAt: String? = null,
    /** The step never reported an end; the end of the run closed it. */
    val closedByRun: Boolean = false,
)

data class RunView(
    val steps: List<RunStep>,
    val run: RunState,
) {
    companion object {
        /**
         * Folds timeline items into steps: a tool result closes the earliest open call of the same
         * tool, and the end of the run closes whatever is still open. When the server holds
         * [hasMore] items beyond an unfinished run, an open step and the run itself read as unknown,
         * since the rest may already have ended them.
         */
        fun of(items: List<RunTimelineItem>, hasMore: Boolean): RunView {
            val steps = mutableListOf<RunStep>()
            var run = RunState.UNKNOWN
            for (item in items.sortedBy { it.seq }) {
                if (item.type == "run.status") {
                    run = runState(item.status)
                    continue
                }
                if (item.type == "tool.result" && item.toolName != null) {
                    val open = steps.indexOfFirst { it.isWaitingCallOf(item.toolName) }
                    if (open >= 0) {
                        val ended = if (stepState(item.status) == RunStepState.FAILED) RunStepState.FAILED else RunStepState.DONE
                        steps[open] = steps[open].copy(state = ended, endedAt = item.createdAt)
                        continue
                    }
                }
                steps += RunStep(
                    key = item.id,
                    title = item.title ?: item.toolName,
                    type = item.type,
                    state = if (item.type == TOOL_CALL) RunStepState.CURRENT else stepState(item.status),
                    toolName = item.toolName,
                    startedAt = item.createdAt,
                )
            }
            return close(steps, run, hasMore)
        }

        private const val TOOL_CALL = "tool.call"

        private fun RunStep.isWaitingCallOf(tool: String): Boolean =
            type == TOOL_CALL && endedAt == null && toolName == tool

        private fun close(steps: List<RunStep>, run: RunState, hasMore: Boolean): RunView {
            val closed = when (run) {
                RunState.COMPLETED -> RunStepState.DONE
                RunState.FAILED -> RunStepState.FAILED
                RunState.CANCELLED -> RunStepState.STOPPED
                RunState.RUNNING, RunState.UNKNOWN -> if (hasMore) RunStepState.UNKNOWN else return RunView(steps, run)
            }
            return RunView(
                steps = steps.map {
                    if (it.state == RunStepState.CURRENT) it.copy(state = closed, closedByRun = run.isFinished) else it
                },
                run = if (run.isFinished) run else RunState.UNKNOWN,
            )
        }

        private fun stepState(status: String?): RunStepState = when (status) {
            "failed", "error" -> RunStepState.FAILED
            "cancelled" -> RunStepState.STOPPED
            "started", "running", "waiting" -> RunStepState.CURRENT
            else -> RunStepState.DONE
        }

        private fun runState(status: String?): RunState = when (status) {
            "started", "running" -> RunState.RUNNING
            "completed" -> RunState.COMPLETED
            "failed" -> RunState.FAILED
            "cancelled" -> RunState.CANCELLED
            else -> RunState.UNKNOWN
        }
    }
}
