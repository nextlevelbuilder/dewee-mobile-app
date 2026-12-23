package com.nextlevelbuilder.dewee.work

import com.nextlevelbuilder.dewee.core.NativeTaskList
import com.nextlevelbuilder.dewee.network.WorkRelay
import com.nextlevelbuilder.dewee.workspace.LiveRead
import com.nextlevelbuilder.dewee.workspace.WorkspaceSession

/** The member's own agent tasks in the open workspace, newest first as the server lists them. */
class TasksStore(session: WorkspaceSession, relay: WorkRelay) {
    val list: LiveRead<NativeTaskList> = LiveRead(session, isEmpty = { it.tasks.isEmpty() }) { relay.tasks(session.workspaceId) }
}
