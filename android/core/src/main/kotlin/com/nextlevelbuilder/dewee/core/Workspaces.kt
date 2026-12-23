package com.nextlevelbuilder.dewee.core

/**
 * A member's role in a workspace. Roles are display hints: they decide what the app offers, and the
 * Gateway decides what is allowed. A role this build does not know manages nothing.
 */
enum class WorkspaceRole(override val wire: String) : WireValue {
    OWNER("owner"),
    ADMIN("admin"),
    MEMBER("member"),
    UNKNOWN("unknown"),
    ;

    /** Whether workspace-wide settings and decisions are worth offering. */
    val canManageWorkspace: Boolean
        get() = this == OWNER || this == ADMIN

    companion object {
        fun fromWire(value: String): WorkspaceRole = entries.firstOrNull { it.wire == value } ?: UNKNOWN
    }
}

enum class WorkspaceStatus(override val wire: String) : WireValue {
    ACTIVE("active"),
    SUSPENDED("suspended"),
    NOT_READY("not_ready"),
    UNKNOWN("unknown"),
}

object WorkspaceStatusSerializer :
    OpenEnumSerializer<WorkspaceStatus>("WorkspaceStatus", WorkspaceStatus.entries, WorkspaceStatus.UNKNOWN)
