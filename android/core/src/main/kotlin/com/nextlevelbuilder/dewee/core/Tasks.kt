package com.nextlevelbuilder.dewee.core

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.decodeFromJsonElement

/** The state the app shows for a background task. */
enum class NativeTaskState {
    RUNNING,
    NEEDS_HUMAN,
    COMPLETED,
    FAILED,
    STOPPED,
    OUTCOME_UNKNOWN,
    UNKNOWN,
    ;

    /** Only a task known to be going on can be stopped. */
    val canStop: Boolean
        get() = this == RUNNING || this == NEEDS_HUMAN

    val isFinished: Boolean
        get() = this == COMPLETED || this == FAILED || this == STOPPED

    companion object {
        /** A display state this build knows wins over the raw status; neither known reads as unknown. */
        fun of(displayState: String?, status: String): NativeTaskState = when (displayState) {
            "running" -> RUNNING
            "needs_human" -> NEEDS_HUMAN
            "completed" -> COMPLETED
            "failed" -> FAILED
            "stopped" -> STOPPED
            "outcome_unknown" -> OUTCOME_UNKNOWN
            "unknown" -> UNKNOWN
            else -> when (status) {
                "running" -> RUNNING
                "completed" -> COMPLETED
                "failed" -> FAILED
                "cancelled" -> STOPPED
                else -> UNKNOWN
            }
        }
    }
}

/** The status a task list can be filtered by. */
enum class NativeTaskFilter(override val wire: String) : WireValue {
    RUNNING("running"),
    COMPLETED("completed"),
    FAILED("failed"),
    CANCELLED("cancelled"),
}

@Serializable
data class NativeTask(
    val id: String,
    val subject: String,
    val status: String,
    @SerialName("progress_percent") val reportedProgress: Double,
    @SerialName("created_at") val createdAt: String,
    @SerialName("updated_at") val updatedAt: String,
    @SerialName("display_state") val displayState: String? = null,
    @SerialName("agent_key") val agentKey: String? = null,
    @SerialName("progress_step") val progressStep: String? = null,
    @SerialName("completed_at") val completedAt: String? = null,
    /** Served with a single task only. */
    val usage: NativeTaskUsage? = null,
    /** The chat the task was started from, and its run; null from a server that does not link them. */
    @SerialName("session_key") val sessionKey: String? = null,
    @SerialName("run_id") val runId: String? = null,
) {
    init {
        require(id.isNotEmpty()) { "id is empty" }
    }

    val state: NativeTaskState
        get() = NativeTaskState.of(displayState, status)

    val progressPercent: Int
        get() = clampPercent(reportedProgress)
}

@Serializable
data class NativeTaskUsage(
    @SerialName("input_tokens") val inputTokens: WireCount = 0,
    @SerialName("output_tokens") val outputTokens: WireCount = 0,
    @SerialName("total_tokens") val totalTokens: WireCount = 0,
    val model: String? = null,
)

@Serializable
data class NativeTaskList(
    val tasks: List<NativeTask>,
    @SerialName("has_more") val hasMore: Boolean = false,
)

@Serializable
data class NativeTaskEnvelope(val task: NativeTask)

@Serializable
data class Team(
    val id: String,
    val name: String,
    val status: String,
    val description: String? = null,
    @SerialName("lead_agent_key") val leadAgentKey: String? = null,
    @SerialName("member_count") val memberCount: WireCount? = null,
    @SerialName("updated_at") val updatedAt: String? = null,
) {
    init {
        require(id.isNotEmpty()) { "id is empty" }
    }
}

@Serializable
data class TeamList(val teams: List<Team>)

enum class TeamTaskStatus(override val wire: String) : WireValue {
    PENDING("pending"),
    IN_PROGRESS("in_progress"),
    COMPLETED("completed"),
    BLOCKED("blocked"),
    FAILED("failed"),
    IN_REVIEW("in_review"),
    CANCELLED("cancelled"),
    STALE("stale"),
    UNKNOWN("unknown"),
    ;

    /** Only a task waiting for a review takes one. */
    val canReview: Boolean
        get() = this == IN_REVIEW
}

object TeamTaskStatusSerializer :
    OpenEnumSerializer<TeamTaskStatus>("TeamTaskStatus", TeamTaskStatus.entries, TeamTaskStatus.UNKNOWN)

enum class TeamTaskFilter(override val wire: String) : WireValue {
    ACTIVE("active"),
    IN_REVIEW("in_review"),
    COMPLETED("completed"),
    ALL("all"),
}

@Serializable
data class TeamTask(
    val id: String,
    val number: WireCount,
    val identifier: String,
    val subject: String,
    @Serializable(with = TeamTaskStatusSerializer::class) val status: TeamTaskStatus,
    @SerialName("progress_percent") val reportedProgress: Double,
    @SerialName("updated_at") val updatedAt: String,
    val description: String? = null,
    val priority: Double? = null,
    @SerialName("owner_agent_key") val ownerAgentKey: String? = null,
    val result: String? = null,
    @SerialName("progress_step") val progressStep: String? = null,
    @SerialName("comment_count") val commentCount: WireCount? = null,
    @SerialName("attachment_count") val attachmentCount: WireCount? = null,
    @SerialName("created_at") val createdAt: String? = null,
) {
    init {
        require(id.isNotEmpty()) { "id is empty" }
    }

    val progressPercent: Int
        get() = clampPercent(reportedProgress)
}

@Serializable
data class TeamTaskList(
    val tasks: List<TeamTask>,
    /** Null when the server did not say; a full page may then have another one after it. */
    @SerialName("has_more") val hasMore: Boolean? = null,
)

@Serializable
data class TeamTaskEnvelope(val task: TeamTask)

/** The checks on a team review before it is sent. */
object TeamReviews {
    const val REASON_MAX = 2000

    /** A rejection may go without a reason; one that is given must be readable text. */
    fun isReason(reason: String): Boolean = TextRules.paragraph(reason, REASON_MAX) != null

    /** The task as it stands inside a refused review, or null when the server did not send one. */
    fun closedTask(error: ErrorBody): TeamTask? {
        val task = error.details?.child("task") ?: return null
        return try {
            RelayJson.json.decodeFromJsonElement<TeamTask>(task)
        } catch (_: IllegalArgumentException) {
            null
        }
    }
}

/** Ids of tasks, teams, devices, grants, documents and traces are UUIDs. */
object WorkIds {
    private val UUID_TEXT = Regex("^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$")

    private val ROW_ID = Regex("^[A-Za-z0-9._:-]{1,119}$")

    /** An approval or case id. `.` and `..` would name another route. */
    fun isRowId(value: String): Boolean = ROW_ID.matches(value) && value != "." && value != ".."

    fun isUuid(value: String): Boolean = UUID_TEXT.matches(value)

    fun isRunId(value: String): Boolean = TextRules.isPrintableAscii(value, 200)
}

private fun clampPercent(value: Double): Int = if (value.isNaN()) 0 else value.coerceIn(0.0, 100.0).toInt()
