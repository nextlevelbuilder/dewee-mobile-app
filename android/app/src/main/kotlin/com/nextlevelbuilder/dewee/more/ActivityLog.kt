package com.nextlevelbuilder.dewee.more

import com.nextlevelbuilder.dewee.core.ActivityPage
import com.nextlevelbuilder.dewee.core.ActivityRow
import com.nextlevelbuilder.dewee.network.WorkspaceDataRelay
import com.nextlevelbuilder.dewee.workspace.LiveRead
import com.nextlevelbuilder.dewee.workspace.WorkspaceSession

data class ActivityLog(
    val rows: List<ActivityRow>,
    val unreadable: Int,
    /** Some source did not answer, so entries may be missing. */
    val isIncomplete: Boolean,
    val hasMore: Boolean,
)

/**
 * The activity log, newest first. Older pages are read once, on request, and kept; a refresh reads
 * the newest page only, so it costs one request however far back the person went.
 */
class ActivityStore(private val session: WorkspaceSession, private val data: WorkspaceDataRelay) {
    private var pages = 1

    /** The newest page, and the rows that newer ones have since pushed off it. */
    private var newest: List<ActivityRow> = emptyList()
    private var older: List<ActivityPage> = emptyList()

    val log = LiveRead<ActivityLog>(session, isEmpty = { it.rows.isEmpty() && !it.isIncomplete && !it.hasMore && it.unreadable == 0 }) { read() }

    fun older() {
        pages++
        log.refresh()
    }

    private suspend fun read(): ActivityLog {
        val first = data.activity(session.workspaceId, cursor = null)
        val fresh = first.rows.rows
        val freshSet = fresh.toSet()
        // With nothing in common, rows are missing between this page and the kept ones: start over.
        val continues = older.isNotEmpty() && newest.any { it in freshSet }
        if (older.isNotEmpty() && !continues) pages = 1
        val head = if (continues) fresh + newest.filterNot { it in freshSet } else fresh
        val kept = if (continues) older.toMutableList() else mutableListOf()
        while (kept.size < pages - 1) {
            val cursor = (if (kept.isEmpty()) first.nextCursor else kept.last().nextCursor) ?: break
            kept += data.activity(session.workspaceId, cursor = cursor)
        }
        // Only now, so a read that failed or was replaced leaves what was kept.
        newest = head
        older = kept
        val all = listOf(first) + kept
        return ActivityLog(
            rows = head + kept.flatMap { it.rows.rows }.filterNot { it in freshSet },
            unreadable = all.sumOf { it.rows.unreadable },
            isIncomplete = all.any { it.unavailableSources.isNotEmpty() },
            hasMore = (if (kept.isEmpty()) first.nextCursor else kept.last().nextCursor) != null,
        )
    }
}
