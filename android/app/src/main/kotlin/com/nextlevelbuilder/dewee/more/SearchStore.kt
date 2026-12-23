package com.nextlevelbuilder.dewee.more

import com.nextlevelbuilder.dewee.core.SearchScope
import com.nextlevelbuilder.dewee.core.SearchSection
import com.nextlevelbuilder.dewee.core.SearchTarget
import com.nextlevelbuilder.dewee.core.WorkspaceSearchQuery
import com.nextlevelbuilder.dewee.navigation.AppRoute
import com.nextlevelbuilder.dewee.navigation.MoreRoute
import com.nextlevelbuilder.dewee.network.WorkspaceDataRelay
import com.nextlevelbuilder.dewee.workspace.WorkspaceSession

/** One search over the workspace. [limits] is how many results of a scope the person asked to see. */
class SearchStore(private val session: WorkspaceSession, private val relay: WorkspaceDataRelay) {
    private val limits = mutableMapOf<SearchScope, Int>()

    val results = Selection<WorkspaceSearchQuery, List<SearchSection>>(session) { query ->
        relay.search(session.workspaceId, query).shown().map { complete(query, it) }
    }

    /** Searches for what was typed; false, changing nothing, while it is too short or too long. */
    fun search(text: String): Boolean {
        val query = WorkspaceSearchQuery.of(text, limit = PAGE) ?: return false
        limits.clear()
        results.choose(query)
        return true
    }

    fun canShowMore(section: SearchSection): Boolean = section.nextCursor != null && limitOf(section.scope) < MAX_RESULTS

    fun showMore(scope: SearchScope) {
        limits[scope] = limitOf(scope) + PAGE
        results.shown.value?.live?.refresh()
    }

    private fun limitOf(scope: SearchScope): Int = limits[scope] ?: PAGE

    /** Follows the section's own cursor until it holds as many results as the person asked for. */
    private suspend fun complete(query: WorkspaceSearchQuery, first: SearchSection): SearchSection {
        var section = first
        var cursor = first.nextCursor
        while (cursor != null && section.results.size < limitOf(first.scope)) {
            val next = relay.search(session.workspaceId, query.copy(scopes = listOf(first.scope), cursor = cursor))
                .shown().firstOrNull { it.scope == first.scope }
                // A page that did not answer keeps what was found and offers the rest again.
                ?.takeIf { it.status.hasResults && it.results.isNotEmpty() } ?: break
            // A cursor that does not move would ask for the same page for ever.
            val following = next.nextCursor.takeIf { it != cursor }
            section = section.copy(results = (section.results + next.results).distinctBy { it.kind to it.id }, nextCursor = following)
            cursor = following
        }
        return section
    }

    private companion object {
        const val PAGE = 10
        const val MAX_RESULTS = 100
    }
}

/** The screen a result opens. */
val SearchTarget.route: AppRoute
    get() = when (this) {
        is SearchTarget.Document -> MoreRoute.Document(id)
        is SearchTarget.Agent -> AppRoute.Agent(key)
        is SearchTarget.Task -> AppRoute.Task(id)
        is SearchTarget.TeamTask -> AppRoute.TeamTask(teamId, id)
    }
