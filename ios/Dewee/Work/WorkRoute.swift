import DeweeFeatures
import SwiftUI

/// What the Inbox and Tasks open on top of themselves.
enum WorkRoute: Hashable {
    case approval(id: String)
    case interaction(id: String)
    case decidedApprovals
    case teamTask(team: String, id: String)

    init(_ item: InboxItem) {
        switch item {
        case .approval(let approval): self = .approval(id: approval.id)
        case .interaction(let interaction): self = .interaction(id: interaction.id)
        }
    }

    var tab: ShellTab {
        switch self {
        case .approval, .interaction, .decidedApprovals: return .inbox
        case .teamTask: return .tasks
        }
    }
}

struct WorkRouteScreen: View {
    let route: WorkRoute

    var body: some View {
        WorkspaceGate(tab: route.tab) { open in
            destination(open)
        }
        // Another request in the same place starts with its own confirmations and text.
        .id(route)
    }

    @ViewBuilder private func destination(_ open: OpenWorkspace) -> some View {
        switch route {
        case .approval(let id):
            ApprovalScreen(open: open, inbox: open.store { InboxStore($0) }, id: id)
        case .interaction(let id):
            InteractionScreen(open: open, inbox: open.store { InboxStore($0) }, id: id)
        case .decidedApprovals:
            DecidedApprovalsScreen(store: open.store { DecidedApprovalsStore($0) })
        case .teamTask(let team, let id):
            TeamTaskScreen(open: open, review: open.store { TeamTasksStore($0) }.review(team: team, task: id))
        }
    }
}
