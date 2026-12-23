package com.nextlevelbuilder.dewee.network

import com.nextlevelbuilder.dewee.core.ActivityOutcome
import com.nextlevelbuilder.dewee.core.ActivityPage
import com.nextlevelbuilder.dewee.core.AgentList
import com.nextlevelbuilder.dewee.core.ConnectorList
import com.nextlevelbuilder.dewee.core.KnowledgeDocument
import com.nextlevelbuilder.dewee.core.KnowledgeDocumentEnvelope
import com.nextlevelbuilder.dewee.core.KnowledgeDocumentList
import com.nextlevelbuilder.dewee.core.KnowledgeEntityList
import com.nextlevelbuilder.dewee.core.KnowledgeFilter
import com.nextlevelbuilder.dewee.core.KnowledgeQuery
import com.nextlevelbuilder.dewee.core.KnowledgeSearchResults
import com.nextlevelbuilder.dewee.core.Trace
import com.nextlevelbuilder.dewee.core.Usage
import com.nextlevelbuilder.dewee.core.UsageCaps
import com.nextlevelbuilder.dewee.core.UsageGroupBy
import com.nextlevelbuilder.dewee.core.UsageQuota
import com.nextlevelbuilder.dewee.core.UsageRange
import com.nextlevelbuilder.dewee.core.WorkspaceSearchQuery
import com.nextlevelbuilder.dewee.core.WorkspaceSearchResults

/** What a member may read about the workspace. Nothing here changes anything. */
interface WorkspaceDataRelay {
    suspend fun agents(workspaceId: String): AgentList

    /** Without a [range] the server picks its own. [agentId] narrows the answer to one agent. */
    suspend fun usage(
        workspaceId: String,
        range: UsageRange? = null,
        groupBy: UsageGroupBy? = null,
        agentId: String? = null,
    ): Usage

    suspend fun usageCaps(workspaceId: String): UsageCaps

    suspend fun usageQuota(workspaceId: String): UsageQuota

    suspend fun search(workspaceId: String, query: WorkspaceSearchQuery): WorkspaceSearchResults

    /** A [cursor] only continues the list it came from: same [filter], same [limit]. */
    suspend fun knowledgeDocuments(
        workspaceId: String,
        filter: KnowledgeFilter? = null,
        limit: Int = 25,
        cursor: String? = null,
    ): KnowledgeDocumentList

    suspend fun knowledgeDocument(workspaceId: String, documentId: String): KnowledgeDocument

    suspend fun knowledgeEntities(workspaceId: String, query: String? = null, limit: Int = 100): KnowledgeEntityList

    suspend fun knowledgeSearch(workspaceId: String, query: KnowledgeQuery): KnowledgeSearchResults

    suspend fun connectors(workspaceId: String): ConnectorList

    suspend fun activity(
        workspaceId: String,
        outcome: ActivityOutcome? = null,
        limit: Int = 50,
        cursor: String? = null,
    ): ActivityPage

    suspend fun trace(workspaceId: String, traceId: String): Trace
}

internal class WorkspaceDataRoutes(private val calls: MemberCalls) : WorkspaceDataRelay {
    override suspend fun agents(workspaceId: String): AgentList =
        calls.get(calls.workspaceUrl(workspaceId, "agents"), AgentList.serializer())

    override suspend fun usage(workspaceId: String, range: UsageRange?, groupBy: UsageGroupBy?, agentId: String?): Usage {
        require(agentId == null || agentId.length in 1..128) { "agent id is malformed" }
        val url = calls.workspaceUrl(workspaceId, "usage")
            .with("from" to range?.from, "to" to range?.to, "group_by" to groupBy?.wire, "agent_id" to agentId)
        return calls.get(url, Usage.serializer())
    }

    override suspend fun usageCaps(workspaceId: String): UsageCaps =
        calls.get(calls.workspaceUrl(workspaceId, "usage", "caps"), UsageCaps.serializer())

    override suspend fun usageQuota(workspaceId: String): UsageQuota =
        calls.get(calls.workspaceUrl(workspaceId, "usage", "quota"), UsageQuota.serializer())

    override suspend fun search(workspaceId: String, query: WorkspaceSearchQuery): WorkspaceSearchResults = calls.post(
        calls.workspaceUrl(workspaceId, "search"),
        jsonBody(WorkspaceSearchQuery.serializer(), query),
        WorkspaceSearchResults.serializer(),
    )

    override suspend fun knowledgeDocuments(
        workspaceId: String,
        filter: KnowledgeFilter?,
        limit: Int,
        cursor: String?,
    ): KnowledgeDocumentList {
        require(limit in 1..100) { "page is out of range" }
        requireCursor(cursor)
        val url = calls.workspaceUrl(workspaceId, "knowledge", "documents")
            .with("filter" to filter?.wire, "limit" to limit, "cursor" to cursor)
        return calls.get(url, KnowledgeDocumentList.serializer())
    }

    override suspend fun knowledgeDocument(workspaceId: String, documentId: String): KnowledgeDocument = calls.get(
        calls.workspaceUrl(workspaceId, "knowledge", "documents", uuid(documentId)),
        KnowledgeDocumentEnvelope.serializer(),
    ).document

    override suspend fun knowledgeEntities(workspaceId: String, query: String?, limit: Int): KnowledgeEntityList {
        val text = query?.trim()?.ifEmpty { null }
        require(text == null || text.codePointCount(0, text.length) <= 200) { "query is too long" }
        require(limit in 1..500) { "page is out of range" }
        val url = calls.workspaceUrl(workspaceId, "knowledge", "entities").with("query" to text, "limit" to limit)
        return calls.get(url, KnowledgeEntityList.serializer())
    }

    override suspend fun knowledgeSearch(workspaceId: String, query: KnowledgeQuery): KnowledgeSearchResults = calls.post(
        calls.workspaceUrl(workspaceId, "knowledge", "search"),
        jsonBody(KnowledgeQuery.serializer(), query),
        KnowledgeSearchResults.serializer(),
    )

    override suspend fun connectors(workspaceId: String): ConnectorList =
        calls.getObject(calls.workspaceUrl(workspaceId, "connectors"), ConnectorList::parse)

    override suspend fun activity(
        workspaceId: String,
        outcome: ActivityOutcome?,
        limit: Int,
        cursor: String?,
    ): ActivityPage {
        require(limit in 1..100) { "page is out of range" }
        requireCursor(cursor)
        val url = calls.workspaceUrl(workspaceId, "activity")
            .with("outcome" to outcome?.wire, "limit" to limit, "cursor" to cursor)
        return calls.getObject(url, ActivityPage::parse)
    }

    override suspend fun trace(workspaceId: String, traceId: String): Trace =
        calls.getObject(calls.workspaceUrl(workspaceId, "traces", uuid(traceId)), Trace::parse)
}
