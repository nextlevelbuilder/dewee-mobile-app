package com.nextlevelbuilder.dewee.core

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

/** The person's own Google sign-in, the calendars and tables agents may read, and what was installed. */
@Serializable
data class GoogleStatus(
    val connections: List<GoogleConnection>,
    @SerialName("connectable_products") val connectableProducts: List<String>,
    @SerialName("handoff_available") val handoffAvailable: Boolean,
    @SerialName("picker_available") val pickerAvailable: Boolean,
) {
    val own: GoogleConnection? get() = connections.firstOrNull { it.scope == "personal" }
}

@Serializable
data class GoogleConnection(
    val scope: String,
    val status: String,
    val products: List<String> = emptyList(),
    @SerialName("google_email") val googleEmail: String? = null,
)

@Serializable
data class GoogleConnectionAnswer(val connection: GoogleConnection)

@Serializable
data class GoogleConnectStart(
    @SerialName("authorization_url") val authorizationUrl: String,
    @SerialName("expires_at") val expiresAt: String,
)

@Serializable
data class GoogleDone(val cancelled: Boolean = false, val disconnected: Boolean = false)

/** The two kinds of sheet the app can add without the person describing columns. */
enum class SheetPreset(val wire: String) { STOCK("stock"), ORDERS("orders") }

@Serializable
data class SheetPickRequest(val name: String, val preset: String)

@Serializable
data class SheetPickStart(
    @SerialName("pick_id") val pickId: String,
    @SerialName("picker_url") val pickerUrl: String,
    @SerialName("expires_at") val expiresAt: String,
)

@Serializable
data class SheetPickStatus(
    val status: String,
    @SerialName("binding_id") val bindingId: String? = null,
    @SerialName("error_code") val errorCode: String? = null,
)

@Serializable
data class SourceBindingList(val bindings: List<SourceBinding>, val truncated: Boolean = false)

@Serializable
data class SourceBinding(
    val id: String,
    val name: String,
    val kind: String,
    val scope: String,
    val title: String,
    val owned: Boolean,
    @SerialName("owner_name") val ownerName: String? = null,
) {
    init {
        require(WorkIds.isUuid(id)) { "id is not a uuid" }
    }
}

@Serializable
data class SourceEvents(val events: List<SourceEvent>, val truncated: Boolean, @SerialName("snapshot_at") val snapshotAt: String)

@Serializable
data class SourceEvent(
    val title: String,
    val start: String,
    val end: String,
    @SerialName("all_day") val allDay: Boolean,
    val location: String? = null,
    @SerialName("attendees_count") val attendeesCount: WireCount,
)

@Serializable
data class SourceColumn(val name: String, val type: String)

@Serializable
data class SourceRows(
    val columns: List<SourceColumn>,
    val rows: List<JsonObject>,
    @SerialName("total_rows") val totalRows: WireCount,
    @SerialName("snapshot_at") val snapshotAt: String,
) {
    /** A row's cells in column order; a cell that is empty or not a plain value is left out. */
    fun cells(row: JsonObject): List<Pair<String, String>> = columns.mapNotNull { column ->
        val value = (row[column.name] as? JsonPrimitive)?.content?.takeIf { it.isNotBlank() && it != "null" }
        value?.let { column.name to it }
    }
}

data class InstalledItem(val name: String, val version: String, val source: String, val status: String)

data class InstalledList(val items: ReadableRows<InstalledItem>, val truncated: Boolean, val incomplete: Boolean) {
    companion object {
        fun parse(body: JsonObject): InstalledList = InstalledList(
            items = ReadableRows.read(body.requiredRows("items")) { row ->
                val name = row.textOrNull("name") ?: return@read null
                InstalledItem(name, row.text("version"), row.text("source"), row.text("status"))
            },
            truncated = body.isTrue("truncated"),
            incomplete = body.texts("unavailable_sources").isNotEmpty(),
        )
    }
}

/** `GET /connectors/{id}`: one connector, with the same fields as its row in the list. */
object ConnectorDetail {
    fun parse(body: JsonObject): Connector {
        val list = ConnectorList.parse(JsonObject(mapOf("connectors" to kotlinx.serialization.json.JsonArray(listOf(body.requiredObject("connector"))))))
        return requireNotNull(list.connectors.rows.singleOrNull()) { "connector is unreadable" }
    }
}

@Serializable
data class ConnectorHandoff(
    @SerialName("handoff_url") val handoffUrl: String,
    @SerialName("expires_at") val expiresAt: String,
)
