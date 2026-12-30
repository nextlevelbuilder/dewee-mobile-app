import DeweeCore
import DeweeFeatures
import SwiftUI

/// Words for what the room screens show. Nothing here is an identifier.
enum RoomCopy {
    static func fallbackTitle(_ kind: RoomKind) -> String {
        kind == .dm
            ? String(localized: "Direct message", table: "Rooms")
            : String(localized: "Group", table: "Rooms")
    }

    static func role(_ role: RoomRole) -> String {
        switch role {
        case .owner: String(localized: "Group owner", table: "Rooms")
        case .admin: String(localized: "Group admin", table: "Rooms")
        case .member: String(localized: "Member", table: "Rooms")
        case .viewer: String(localized: "Can only read", table: "Rooms")
        case .suggest: String(localized: "Can only suggest", table: "Rooms")
        case .unknown: String(localized: "Role unknown", table: "Rooms")
        }
    }

    static func listing(_ listing: RoomListing) -> String {
        switch listing {
        case .membersOnly: String(localized: "Members only", table: "Rooms")
        case .workspace: String(localized: "Workspace", table: "Rooms")
        case .unknown: String(localized: "Not known", table: "Rooms")
        }
    }

    static func history(_ history: RoomHistory) -> String {
        switch history {
        case .newOnly: String(localized: "Only new messages", table: "Rooms")
        case .last20: String(localized: "Last 20 messages", table: "Rooms")
        case .last100: String(localized: "Last 100 messages", table: "Rooms")
        case .last500: String(localized: "Last 500 messages", table: "Rooms")
        case .all: String(localized: "All messages", table: "Rooms")
        case .unknown: String(localized: "Not known", table: "Rooms")
        }
    }

    /// How an agent's run is going. A phase this app does not know is an unconfirmed outcome.
    static func phase(_ phase: String) -> String {
        switch phase {
        case "running": String(localized: "Working", table: "Rooms")
        case "completed": String(localized: "Completed", table: "Rooms")
        case "accepted": String(localized: "You accepted this result.", table: "Rooms")
        case "failed": String(localized: "Couldn't complete the request", table: "Rooms")
        case "cancelled": String(localized: "Cancelled", table: "Rooms")
        case "needs_approval": String(localized: "Waiting for approval", table: "Rooms")
        default: String(localized: "Outcome unconfirmed", table: "Rooms")
        }
    }

    @MainActor
    static func personName(_ userID: String?, _ store: RoomsStore) -> String {
        if userID != nil && userID == store.directory?.selfUserID { return String(localized: "You", table: "Rooms") }
        let name = store.directory?.name(of: userID)?.plainLine ?? ""
        return name.isEmpty ? String(localized: "Unknown member", table: "Rooms") : name
    }

    static func agentName(_ agent: RoomAgent?) -> String {
        let name = agent?.name.plainLine ?? ""
        return name.isEmpty ? String(localized: "Agent", table: "Rooms") : name
    }

    @MainActor
    static func sender(of message: RoomMessage, _ feed: RoomFeed, _ store: RoomsStore) -> String {
        switch message.sender {
        case .system: String(localized: "Group update", table: "Rooms")
        case .agent: agentName(feed.agents.first { $0.key == message.senderAgentKey })
        case .human: personName(message.senderUserID, store)
        }
    }
}
