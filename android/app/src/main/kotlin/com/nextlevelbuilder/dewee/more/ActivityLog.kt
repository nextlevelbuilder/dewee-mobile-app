package com.nextlevelbuilder.dewee.more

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

/** The activity log, newest first. Older pages are added on request and read again with the newest. */
class ActivityStore(private val session: WorkspaceSession, private val data: WorkspaceDataRelay) {
    private var pages = 1

    val log = LiveRead<ActivityLog>(session, isEmpty = { it.rows.isEmpty() && !it.isIncomplete && !it.hasMore && it.unreadable == 0 }) { read() }

    fun older() {
        pages++
        log.refresh()
    }

    private suspend fun read(): ActivityLog {
        val rows = mutableListOf<ActivityRow>()
        var unreadable = 0
        var incomplete = false
        var cursor: String? = null
        for (page in 1..pages) {
            val answer = data.activity(session.workspaceId, cursor = cursor)
            rows += answer.rows.rows
            unreadable += answer.rows.unreadable
            incomplete = incomplete || answer.unavailableSources.isNotEmpty()
            cursor = answer.nextCursor
            if (cursor == null) break
        }
        return ActivityLog(rows, unreadable, incomplete, hasMore = cursor != null)
    }
}
