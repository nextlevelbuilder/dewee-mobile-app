package com.nextlevelbuilder.dewee.core

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

enum class ActivityOutcome(override val wire: String) : WireValue {
    SUCCEEDED("succeeded"),
    FAILED("failed"),
    DENIED("denied"),
    UNKNOWN("unknown"),
    ;

    companion object {
        fun fromWire(value: String): ActivityOutcome = entries.firstOrNull { it.wire == value } ?: UNKNOWN
    }
}

data class ActivityActor(val kind: String, val id: String?, val name: String?)

data class ActivityTarget(val type: String, val id: String?)

data class ActivityRow(
    val at: String,
    val action: String,
    val outcome: ActivityOutcome,
    val target: ActivityTarget,
    /** Who acted, from the person down to the agent that did it. */
    val actors: List<ActivityActor>,
    /** The trace to open for this row, when the server named one. */
    val traceId: String?,
)

data class ActivityPage(
    val rows: ReadableRows<ActivityRow>,
    val nextCursor: String?,
    /** Sources that did not answer: the page is incomplete and says so. */
    val unavailableSources: List<String>,
) {
    companion object {
        fun parse(body: JsonObject): ActivityPage = ActivityPage(
            rows = ReadableRows.read(body.requiredRows("rows"), ::row),
            nextCursor = body.textOrNull("next_cursor"),
            unavailableSources = (body["unavailable_sources"] as? JsonArray).orEmpty().map { source ->
                when (source) {
                    is JsonPrimitive -> if (source.isString) source.content else ""
                    is JsonObject -> source.textOrNull("source") ?: source.text("name")
                    else -> ""
                }
            }.filter { it.isNotBlank() },
        )

        private fun row(row: JsonObject): ActivityRow? {
            val at = row.textOrNull("at") ?: return null
            val action = row.textOrNull("action") ?: return null
            val target = row.child("target") ?: return null
            val targetType = target.textOrNull("type") ?: return null
            return ActivityRow(
                at = at,
                action = action,
                outcome = ActivityOutcome.fromWire(row.text("outcome")),
                target = ActivityTarget(targetType, target.textOrNull("id")),
                actors = (row["actor_chain"] as? JsonArray).orEmpty().mapNotNull { entry ->
                    val actor = entry as? JsonObject ?: return@mapNotNull null
                    actor.textOrNull("kind")?.let { ActivityActor(it, actor.textOrNull("id"), actor.textOrNull("name")) }
                },
                traceId = row.textOrNull("trace_ref")?.takeIf(WorkIds::isUuid),
            )
        }
    }
}
