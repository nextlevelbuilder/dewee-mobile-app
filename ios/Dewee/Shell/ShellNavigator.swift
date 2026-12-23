import DeweeFeatures
import SwiftUI

/// Where one window is: the chosen tab and what is pushed in each. Every screen can open a chat,
/// task or run from here (`@Environment(ShellNavigator.self)`).
@MainActor
@Observable
final class ShellNavigator {
    var selection: ShellTab = .chats
    private var paths: [ShellTab: NavigationPath] = [:]

    func path(in tab: ShellTab) -> Binding<NavigationPath> {
        Binding(get: { self.paths[tab] ?? NavigationPath() }, set: { self.paths[tab] = $0 })
    }

    /// Opens a route in its own tab. From that tab it goes on top; from another tab it opens above
    /// the tab's first screen, so Back leads somewhere that explains it.
    func open(_ route: AppRoute) {
        open(route, in: route.tab)
    }

    func open(_ route: WorkRoute) {
        open(route, in: route.tab)
    }

    private func open(_ value: some Hashable, in tab: ShellTab) {
        if selection != tab { paths[tab] = nil }
        push(value, in: tab)
        selection = tab
    }

    func push(_ value: some Hashable, in tab: ShellTab) {
        paths[tab, default: NavigationPath()].append(value)
    }

    /// Leaves every screen of a workspace that closed. The screens under
    /// More check the open workspace themselves, so account and help stay where they are.
    func leaveWorkspace() {
        paths = paths.filter { $0.key == .more }
    }
}
