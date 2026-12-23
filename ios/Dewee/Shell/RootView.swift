import DeweeCore
import DeweeFeatures
import SwiftUI

extension ShellTab {
    var title: LocalizedStringKey {
        switch self {
        case .chats: "Chats"
        case .inbox: "Inbox"
        case .tasks: "Tasks"
        case .more: "More"
        }
    }

    var systemImage: String {
        switch self {
        case .chats: "bubble.left.and.bubble.right"
        case .inbox: "tray"
        case .tasks: "checklist"
        case .more: "ellipsis.circle"
        }
    }
}

/// Phone: a tab bar. iPad and other regular-width layouts: a sidebar split view.
struct RootView: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.scenePhase) private var scenePhase
    @Environment(AppModel.self) private var model
    @State private var navigator = ShellNavigator()
    @State private var wasInBackground = false
    @SceneStorage("dewee.shell.tab") private var savedTab: ShellTab = .chats

    var body: some View {
        layout
            .environment(navigator)
            .background(PrivacyCover(isEnabled: model.isSignedIn))
            .onAppear { navigator.selection = savedTab }
            .onChange(of: navigator.selection) { _, tab in savedTab = tab }
            .onChange(of: model.shell?.open?.workspace.id) { old, _ in
                if old != nil { navigator.leaveWorkspace() }
            }
            .onChange(of: scenePhase) { _, phase in phaseChanged(to: phase) }
            .task(id: model.shell.map { ObjectIdentifier($0) }) { await model.shell?.loadIfNeeded() }
            .task(id: inbox.map { ObjectIdentifier($0) }) {
                // The badge needs the list before the Inbox is opened, so it is read here.
                if let inbox, inbox.phase == .loading { await inbox.refresh() }
            }
    }

    @ViewBuilder private var layout: some View {
        if horizontalSizeClass == .regular {
            SplitShell(inboxCount: inboxCount)
        } else {
            TabShell(inboxCount: inboxCount)
        }
    }

    private var inbox: InboxStore? {
        guard let open = model.shell?.open, ShellTab.inbox.closedState(in: open.context.capabilities) == nil else {
            return nil
        }
        return open.store { InboxStore($0) }
    }

    private var inboxCount: Int { inbox?.needsMe().count ?? 0 }

    private func phaseChanged(to phase: ScenePhase) {
        switch phase {
        case .background:
            wasInBackground = true
        case .active where wasInBackground:
            wasInBackground = false
            Task { await model.shell?.refresh() }
        default:
            break
        }
    }
}

private struct TabShell: View {
    let inboxCount: Int
    @Environment(ShellNavigator.self) private var navigator

    var body: some View {
        @Bindable var navigator = navigator
        TabView(selection: $navigator.selection) {
            ForEach(ShellTab.allCases) { tab in
                ShellStack(tab: tab)
                    .tabItem { Label(tab.title, systemImage: tab.systemImage) }
                    .badge(tab == .inbox ? inboxCount : 0)
                    .tag(tab)
            }
        }
    }
}

private struct SplitShell: View {
    let inboxCount: Int
    @Environment(ShellNavigator.self) private var navigator

    var body: some View {
        NavigationSplitView {
            List(ShellTab.allCases, selection: selection) { tab in
                NavigationLink(value: tab) {
                    Label(tab.title, systemImage: tab.systemImage)
                }
                .badge(tab == .inbox ? inboxCount : 0)
            }
            .navigationTitle("Dewee")
        } detail: {
            ShellStack(tab: navigator.selection)
                .id(navigator.selection)
        }
    }

    private var selection: Binding<ShellTab?> {
        Binding(get: { navigator.selection }, set: { if let tab = $0 { navigator.selection = tab } })
    }
}

/// One tab: its first screen and everything that can be opened on top of it.
private struct ShellStack: View {
    let tab: ShellTab
    @Environment(AppModel.self) private var model
    @Environment(ShellNavigator.self) private var navigator

    var body: some View {
        NavigationStack(path: navigator.path(in: tab)) {
            TabRoot(tab: tab)
                .navigationTitle(tab.title)
                .toolbar {
                    if let shell = model.shell, shell.workspaces.count > 1 {
                        ToolbarItem(placement: .topBarLeading) { WorkspaceMenu(shell: shell) }
                    }
                }
                .navigationDestination(for: AppRoute.self) { RouteScreen(route: $0) }
                .navigationDestination(for: WorkRoute.self) { WorkRouteScreen(route: $0) }
                .navigationDestination(for: ChatRoute.self) { OpenChatScreen(route: $0) }
                .navigationDestination(for: MoreRoute.self) { MoreRouteScreen(route: $0) }
        }
    }
}

private struct TabRoot: View {
    let tab: ShellTab
    @Environment(AppModel.self) private var model

    var body: some View {
        switch tab {
        case .chats:
            WorkspaceGate(tab: tab) { open in
                if let chat = model.chat(in: open) { ChatsScreen(store: chat) }
            }
        case .inbox:
            WorkspaceGate(tab: tab) { open in
                InboxScreen(store: open.store { InboxStore($0) })
            }
        case .tasks:
            WorkspaceGate(tab: tab) { open in
                TasksScreen(open: open)
            }
        case .more:
            SettingsView()
        }
    }
}

private struct RouteScreen: View {
    let route: AppRoute
    @Environment(AppModel.self) private var model

    var body: some View {
        WorkspaceGate(tab: route.tab) { open in
            switch route {
            case .chat(let key):
                linkedChat(.session(key: key), open)
            case .agent(let key):
                linkedChat(.newChat(agentKey: key), open)
            case .task(let id):
                TaskScreen(id: id, open: open)
            case .run(let id):
                RunScreen(id: id, open: open)
            }
        }
    }

    @ViewBuilder private func linkedChat(_ target: LinkedChatScreen.Target, _ open: OpenWorkspace) -> some View {
        if let chat = model.chat(in: open) {
            LinkedChatScreen(store: chat, target: target, workspaceName: open.workspace.displayName)
        }
    }
}

private struct OpenChatScreen: View {
    let route: ChatRoute
    @Environment(AppModel.self) private var model

    var body: some View {
        WorkspaceGate(tab: .chats) { open in
            if let chat = model.chat(in: open) {
                ChatDestination(store: chat, route: route, workspaceName: open.workspace.displayName)
            }
        }
    }
}

private struct WorkspaceMenu: View {
    let shell: WorkspaceShell

    var body: some View {
        Menu {
            ForEach(shell.workspaces) { workspace in
                Button {
                    Task { await shell.select(workspace.id) }
                } label: {
                    if workspace.id == shell.workspace?.id {
                        Label(workspace.displayName, systemImage: "checkmark")
                    } else {
                        Text(workspace.displayName)
                    }
                }
            }
        } label: {
            Label("Switch workspace", systemImage: "building.2")
                .frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel(Text("Switch workspace"))
        .accessibilityValue(Text(shell.workspace?.displayName ?? ""))
    }
}
