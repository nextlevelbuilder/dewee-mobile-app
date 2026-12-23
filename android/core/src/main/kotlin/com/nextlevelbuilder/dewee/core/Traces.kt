package com.nextlevelbuilder.dewee.core

import kotlinx.serialization.json.JsonObject

data class TraceSpanHook(
    val event: String?,
    val handlerType: String?,
    val scope: String?,
    val source: String?,
    val decision: String?,
)

data class TraceSpan(
    val id: String,
    val parentId: String?,
    val type: String,
    val name: String,
    val status: String,
    val startedAt: String,
    val durationMs: Double,
    val provider: String?,
    val model: String?,
    val toolName: String?,
    val hook: TraceSpanHook?,
)

/** `GET /traces/{id}`: what one run did. Fields the server left out are null, never zero. */
data class Trace(
    val id: String,
    val name: String?,
    val status: String?,
    val stopReason: String?,
    val startedAt: String?,
    val endedAt: String?,
    val agentId: String?,
    val channel: String?,
    val durationMs: Double?,
    val cost: Double?,
    val spanCount: Long?,
    val inputTokens: Long?,
    val outputTokens: Long?,
    val spans: ReadableRows<TraceSpan>,
) {
    companion object {
        /** Reads `{trace}`. */
        fun parse(body: JsonObject): Trace {
            val trace = body.requiredObject("trace")
            val tokens = trace.child("tokens")
            return Trace(
                id = requireNotNull(trace.textOrNull("id")) { "id is missing" },
                name = trace.textOrNull("name"),
                status = trace.textOrNull("status"),
                stopReason = trace.textOrNull("stop_reason"),
                startedAt = trace.textOrNull("started_at"),
                endedAt = trace.textOrNull("ended_at"),
                agentId = trace.textOrNull("agent_id"),
                channel = trace.textOrNull("channel"),
                durationMs = trace.decimal("duration_ms"),
                cost = trace.decimal("cost"),
                spanCount = trace.count("span_count"),
                inputTokens = tokens?.count("input"),
                outputTokens = tokens?.count("output"),
                spans = ReadableRows.read(trace.requiredRows("spans"), ::span),
            )
        }

        private fun span(row: JsonObject): TraceSpan? {
            return TraceSpan(
                id = row.textOrNull("id") ?: return null,
                parentId = row.textOrNull("parent_id"),
                type = row.textOrNull("type") ?: return null,
                name = row.textOrNull("name") ?: return null,
                status = row.textOrNull("status") ?: return null,
                startedAt = row.textOrNull("started_at") ?: return null,
                durationMs = row.decimal("duration_ms") ?: return null,
                provider = row.textOrNull("provider"),
                model = row.textOrNull("model"),
                toolName = row.textOrNull("tool_name"),
                hook = row.child("hook")?.let {
                    TraceSpanHook(
                        event = it.textOrNull("event"),
                        handlerType = it.textOrNull("handler_type"),
                        scope = it.textOrNull("scope"),
                        source = it.textOrNull("source"),
                        decision = it.textOrNull("decision"),
                    )
                },
            )
        }
    }
}
