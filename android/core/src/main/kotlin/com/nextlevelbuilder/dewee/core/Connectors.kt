package com.nextlevelbuilder.dewee.core

import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull

/** One connected app or channel. Read only on mobile. */
data class Connector(
    val id: String,
    val kind: String,
    val name: String,
    val transport: String,
    val enabled: Boolean,
    val status: String,
    val needsReconnect: Boolean,
    val lastErrorCode: String?,
)

data class ConnectorList(
    val connectors: ReadableRows<Connector>,
    /** The server cut the list off. */
    val truncated: Boolean,
) {
    companion object {
        private val CONNECTOR_ID = Regex("^(mcp|channel)_[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$")

        fun parse(body: JsonObject): ConnectorList = ConnectorList(
            connectors = ReadableRows.read(body.requiredRows("connectors"), ::connector),
            truncated = body.isTrue("truncated"),
        )

        private fun connector(row: JsonObject): Connector? {
            val id = row.text("id").takeIf(CONNECTOR_ID::matches) ?: return null
            val kind = row.textOrNull("kind") ?: return null
            val name = row.textOrNull("name") ?: return null
            val transport = row.textOrNull("transport") ?: return null
            val enabled = (row["enabled"] as? JsonPrimitive)?.takeUnless { it.isString }?.booleanOrNull ?: return null
            val status = row.textOrNull("status") ?: return null
            return Connector(
                id = id,
                kind = kind,
                name = name,
                transport = transport,
                enabled = enabled,
                status = status,
                needsReconnect = row.isTrue("needs_reconnect"),
                lastErrorCode = row.textOrNull("last_error_code"),
            )
        }
    }
}
