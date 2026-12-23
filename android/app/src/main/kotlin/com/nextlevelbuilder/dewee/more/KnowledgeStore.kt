package com.nextlevelbuilder.dewee.more

import com.nextlevelbuilder.dewee.core.KnowledgeDocument
import com.nextlevelbuilder.dewee.core.KnowledgeFilter
import com.nextlevelbuilder.dewee.core.KnowledgeHit
import com.nextlevelbuilder.dewee.core.KnowledgeQuery
import com.nextlevelbuilder.dewee.network.WorkspaceDataRelay
import com.nextlevelbuilder.dewee.workspace.WorkspaceSession

data class KnowledgePages(val documents: List<KnowledgeDocument>, val hasMore: Boolean)

/** Which documents to list; [filter] null lists every document the member may read. */
data class KnowledgeScope(val filter: KnowledgeFilter? = null)

/** The workspace's documents as this member may read them, and a search in them. */
class KnowledgeStore(private val session: WorkspaceSession, private val relay: WorkspaceDataRelay) {
    private var pages = 1

    val list = Selection<KnowledgeScope, KnowledgePages>(session, isEmpty = { it.documents.isEmpty() }) { read(it.filter) }

    val results = Selection<KnowledgeQuery, List<KnowledgeHit>>(session, isEmpty = { it.isEmpty() }) { query ->
        relay.knowledgeSearch(session.workspaceId, query).results.distinctBy { it.document.id }
    }

    fun show(scope: KnowledgeScope) {
        if (list.shown.value?.choice != scope) pages = 1
        list.choose(scope)
    }

    /** Whether another page may be asked for; past the bound the person narrows by filter or search. */
    val canLoadMore: Boolean get() = pages < MAX_PAGES

    fun loadMore() {
        if (!canLoadMore) return
        pages += 1
        list.shown.value?.live?.refresh()
    }

    /**
     * Reads every page the person asked for so far, from the start, so a refresh never mixes pages
     * of two different states of the list.
     */
    private suspend fun read(filter: KnowledgeFilter?): KnowledgePages {
        val documents = mutableListOf<KnowledgeDocument>()
        var cursor: String? = null
        var read = 0
        do {
            val page = relay.knowledgeDocuments(session.workspaceId, filter, PAGE, cursor)
            documents += page.documents
            cursor = page.nextCursor
            read += 1
        } while (cursor != null && read < pages)
        return KnowledgePages(documents.distinctBy { it.id }, hasMore = cursor != null)
    }

    private companion object {
        const val PAGE = 50
        const val MAX_PAGES = 10
    }
}
