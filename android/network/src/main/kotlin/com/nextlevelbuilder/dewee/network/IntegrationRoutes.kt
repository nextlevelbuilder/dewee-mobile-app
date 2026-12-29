package com.nextlevelbuilder.dewee.network

import com.nextlevelbuilder.dewee.core.Connector
import com.nextlevelbuilder.dewee.core.ConnectorDetail
import com.nextlevelbuilder.dewee.core.ConnectorHandoff
import com.nextlevelbuilder.dewee.core.GoogleConnectStart
import com.nextlevelbuilder.dewee.core.GoogleConnection
import com.nextlevelbuilder.dewee.core.GoogleConnectionAnswer
import com.nextlevelbuilder.dewee.core.GoogleDone
import com.nextlevelbuilder.dewee.core.GoogleStatus
import com.nextlevelbuilder.dewee.core.IdempotencyKey
import com.nextlevelbuilder.dewee.core.InstalledList
import com.nextlevelbuilder.dewee.core.SheetPickRequest
import com.nextlevelbuilder.dewee.core.SheetPickStart
import com.nextlevelbuilder.dewee.core.SheetPickStatus
import com.nextlevelbuilder.dewee.core.SheetPreset
import com.nextlevelbuilder.dewee.core.SourceBindingList
import com.nextlevelbuilder.dewee.core.SourceEvents
import com.nextlevelbuilder.dewee.core.SourceRows

/** One connector, the person's Google connection, the connected sources and the installed skills. */
interface IntegrationRelay {
    suspend fun connector(workspaceId: String, connectorId: String): Connector

    /** Starts nothing by itself: answers a console page for the person. A retry passes the same key. */
    suspend fun reconnectConnector(workspaceId: String, connectorId: String, key: IdempotencyKey): ConnectorHandoff

    suspend fun installedSkills(workspaceId: String): InstalledList

    suspend fun googleStatus(workspaceId: String): GoogleStatus

    suspend fun connectGoogle(workspaceId: String): GoogleConnectStart

    suspend fun confirmGoogle(workspaceId: String): GoogleConnection

    suspend fun cancelGoogle(workspaceId: String): GoogleDone

    suspend fun disconnectGoogle(workspaceId: String): GoogleDone

    suspend fun startSheetPick(workspaceId: String, name: String, preset: SheetPreset): SheetPickStart

    suspend fun sheetPick(workspaceId: String, pickId: String): SheetPickStatus

    suspend fun sourceBindings(workspaceId: String): SourceBindingList

    suspend fun sourceEvents(workspaceId: String, bindingId: String, from: String, to: String): SourceEvents

    suspend fun sourceRows(workspaceId: String, bindingId: String, limit: Int = 100): SourceRows
}

internal class IntegrationRoutes(private val calls: MemberCalls) : IntegrationRelay {
    private val connectorIds = Regex("^(mcp|channel)_[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$")

    private fun connectorId(id: String): String = id.also { require(connectorIds.matches(it)) { "connector id is malformed" } }

    private fun google(workspaceId: String, vararg more: String) = calls.workspaceUrl(workspaceId, "connectors", "google", *more)

    override suspend fun connector(workspaceId: String, connectorId: String): Connector =
        calls.getObject(calls.workspaceUrl(workspaceId, "connectors", connectorId(connectorId)), ConnectorDetail::parse)

    override suspend fun reconnectConnector(workspaceId: String, connectorId: String, key: IdempotencyKey): ConnectorHandoff = calls.post(
        calls.workspaceUrl(workspaceId, "connectors", connectorId(connectorId), "reconnect"),
        emptyJsonBody(),
        ConnectorHandoff.serializer(),
        key,
    )

    override suspend fun installedSkills(workspaceId: String): InstalledList =
        calls.getObject(calls.workspaceUrl(workspaceId, "installed").with("kind" to "skill"), InstalledList::parse)

    override suspend fun googleStatus(workspaceId: String): GoogleStatus = calls.get(google(workspaceId), GoogleStatus.serializer())

    override suspend fun connectGoogle(workspaceId: String): GoogleConnectStart =
        calls.post(google(workspaceId, "connect"), emptyJsonBody(), GoogleConnectStart.serializer())

    override suspend fun confirmGoogle(workspaceId: String): GoogleConnection =
        calls.post(google(workspaceId, "confirm"), emptyJsonBody(), GoogleConnectionAnswer.serializer()).connection

    override suspend fun cancelGoogle(workspaceId: String): GoogleDone =
        calls.post(google(workspaceId, "cancel"), emptyJsonBody(), GoogleDone.serializer())

    override suspend fun disconnectGoogle(workspaceId: String): GoogleDone = calls.delete(google(workspaceId), GoogleDone.serializer())

    override suspend fun startSheetPick(workspaceId: String, name: String, preset: SheetPreset): SheetPickStart = calls.post(
        google(workspaceId, "sheets", "pick"),
        jsonBody(SheetPickRequest.serializer(), SheetPickRequest(name, preset.wire)),
        SheetPickStart.serializer(),
    )

    override suspend fun sheetPick(workspaceId: String, pickId: String): SheetPickStatus =
        calls.get(google(workspaceId, "sheets", "pick", uuid(pickId)), SheetPickStatus.serializer())

    override suspend fun sourceBindings(workspaceId: String): SourceBindingList =
        calls.get(calls.workspaceUrl(workspaceId, "sources", "bindings"), SourceBindingList.serializer())

    override suspend fun sourceEvents(workspaceId: String, bindingId: String, from: String, to: String): SourceEvents = calls.get(
        calls.workspaceUrl(workspaceId, "sources", "events").with("binding" to uuid(bindingId), "from" to from, "to" to to),
        SourceEvents.serializer(),
    )

    override suspend fun sourceRows(workspaceId: String, bindingId: String, limit: Int): SourceRows {
        require(limit in 1..1000) { "page is out of range" }
        return calls.get(
            calls.workspaceUrl(workspaceId, "sources", "rows").with("binding" to uuid(bindingId), "limit" to limit),
            SourceRows.serializer(),
        )
    }
}
