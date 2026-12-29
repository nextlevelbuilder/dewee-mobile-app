import DeweeFeatures
import SwiftUI

/// One screen opened above a tab's list. Every way to open something is one of these, so a tab's
/// path can be read and stays the same when the window changes between the two layouts.
enum ShellStep: Hashable {
    case app(AppRoute)
    case work(WorkRoute)
    case chat(ChatRoute)
    case more(MoreRoute)
    case room(id: String)

    var tab: ShellTab {
        switch self {
        case .app(let route): route.tab
        case .work(let route): route.tab
        case .chat, .room: .chats
        case .more: .more
        }
    }
}

/// Where one window is: the chosen tab and what is open in each. Every screen can open a chat,
/// task or run from here (`@Environment(ShellNavigator.self)`).
@MainActor
@Observable
final class ShellNavigator {
    var selection: ShellTab = .chats
    /// The Tasks tab shows the teams' tasks instead of the person's own.
    var showsTeamTasks = false
    /// The Chats tab shows group and direct messages instead of the chats with agents.
    var showsRooms = false
    private var paths: [ShellTab: [ShellStep]] = [:]

    func path(in tab: ShellTab) -> Binding<[ShellStep]> {
        Binding(get: { self.paths[tab] ?? [] }, set: { self.paths[tab] = $0 })
    }

    /// What is open beside the tab's list, and what is pushed on top of it.
    func chosen(in tab: ShellTab) -> ShellStep? { paths[tab]?.first }

    func pathAboveChosen(in tab: ShellTab) -> Binding<[ShellStep]> {
        Binding(
            get: { Array((self.paths[tab] ?? []).dropFirst()) },
            set: { self.paths[tab] = Array((self.paths[tab] ?? []).prefix(1)) + $0 }
        )
    }

    /// Opens a route in its own tab. From that tab it goes on top; from another tab it opens above
    /// the tab's first screen, so Back leads somewhere that explains it.
    func open(_ route: AppRoute) { open(.app(route)) }

    func open(_ route: WorkRoute) { open(.work(route)) }

    private func open(_ step: ShellStep) {
        if selection != step.tab { paths[step.tab] = nil }
        paths[step.tab, default: []].append(step)
        selection = step.tab
    }

    /// Opens something chosen in a tab's list: it takes the place of what was open there.
    func choose(_ step: ShellStep) {
        paths[step.tab] = [step]
    }

    /// Leaves every screen of a workspace that closed. The screens under
    /// More check the open workspace themselves, so account and help stay where they are.
    func leaveWorkspace() {
        paths = paths.filter { $0.key == .more }
        showsTeamTasks = false
        showsRooms = false
    }
}
