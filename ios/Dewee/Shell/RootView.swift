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

/// Phone: a tab bar. iPad and other regular-width layouts: a sidebar, the tab's list and what is
/// open from it, side by side.
struct RootView: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.scenePhase) private var scenePhase
    @Environment(AppModel.self) private var model
    @State private var navigator: ShellNavigator
    @State private var wasInBackground = false
    @SceneStorage("dewee.shell.tab") private var savedTab: ShellTab = .chats

    init(navigator: ShellNavigator = ShellNavigator()) {
        _navigator = State(initialValue: navigator)
    }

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
    @Environment(AppModel.self) private var model
    @Environment(ShellNavigator.self) private var navigator
    @State private var columns: NavigationSplitViewVisibility = .doubleColumn

    var body: some View {
        content
            .navigationSplitViewStyle(.balanced)
            // Three columns need a wide window. In a narrower one the sidebar opens on demand.
            .onGeometryChange(for: Bool.self) { $0.size.width >= 1_100 } action: { isWide in
                columns = isWide ? .all : .doubleColumn
            }
    }

    @ViewBuilder private var content: some View {
        let tab = navigator.selection
        if hasList(tab) {
            NavigationSplitView(columnVisibility: $columns) {
                sidebar
            } content: {
                TabList(tab: tab)
                    .environment(\.opensBeside, true)
                    .navigationSplitViewColumnWidth(min: 300, ideal: 350, max: 420)
                    .id(tab)
            } detail: {
                BesideStack(tab: tab)
                    .id(tab)
            }
        } else {
            // Signed out, opening or closed: one explanation for the whole window.
            NavigationSplitView {
                sidebar
            } detail: {
                ShellStack(tab: tab)
                    .id(tab)
            }
        }
    }

    private var sidebar: some View {
        List(ShellTab.allCases, selection: selection) { tab in
            NavigationLink(value: tab) {
                Label(tab.title, systemImage: tab.systemImage)
            }
            .badge(tab == .inbox ? inboxCount : 0)
        }
        .navigationTitle("Dewee")
        .navigationSplitViewColumnWidth(min: 180, ideal: 220, max: 280)
    }

    private var selection: Binding<ShellTab?> {
        Binding(get: { navigator.selection }, set: { if let tab = $0 { navigator.selection = tab } })
    }

    private func hasList(_ tab: ShellTab) -> Bool {
        if tab == .more { return true }
        guard model.isSignedIn, let open = model.shell?.open else { return false }
        return tab.closedState(in: open.context.capabilities) == nil
    }
}

/// One tab on a phone: its list and everything that can be opened on top of it.
private struct ShellStack: View {
    let tab: ShellTab
    @Environment(ShellNavigator.self) private var navigator

    var body: some View {
        NavigationStack(path: navigator.path(in: tab)) {
            TabList(tab: tab)
                .navigationDestination(for: ShellStep.self) { StepScreen(step: $0) }
        }
    }
}

/// What was chosen in the list beside it. It is the first screen here, because the list never left.
private struct BesideStack: View {
    let tab: ShellTab
    @Environment(ShellNavigator.self) private var navigator

    var body: some View {
        NavigationStack(path: navigator.pathAboveChosen(in: tab)) {
            Group {
                if let step = navigator.chosen(in: tab) {
                    StepScreen(step: step).id(step)
                } else {
                    NothingChosenView(tab: tab)
                }
            }
            .navigationDestination(for: ShellStep.self) { StepScreen(step: $0) }
        }
    }
}

private struct NothingChosenView: View {
    let tab: ShellTab

    var body: some View {
        StateView(systemImage: tab.systemImage, title: title, message: message)
    }

    private var title: LocalizedStringKey {
        switch tab {
        case .chats: "Choose a chat"
        case .inbox: "Choose a request"
        case .tasks: "Choose a task"
        case .more: "Choose what to open"
        }
    }

    private var message: LocalizedStringKey {
        switch tab {
        case .chats: "Open a chat from the list, or start a new one."
        case .inbox: "Open a request from the list to read it and answer."
        case .tasks: "Open a task from the list to follow its steps."
        case .more: "Your account, workspace and settings are in the list."
        }
    }
}

private struct TabList: View {
    let tab: ShellTab
    @Environment(AppModel.self) private var model
    // Read here and not in the menu: a toolbar caps the text size of what is in it.
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        TabRoot(tab: tab)
            .navigationTitle(tab.title)
            .automationControls()
            .toolbar {
                if let shell = model.shell, shell.workspaces.count > 1 {
                    ToolbarItem(placement: .topBarLeading) {
                        WorkspaceMenu(shell: shell, marksInWords: typeSize.isAccessibilitySize)
                    }
                }
            }
    }
}

private struct StepScreen: View {
    let step: ShellStep

    var body: some View {
        switch step {
        case .app(let route): RouteScreen(route: route)
        case .work(let route): WorkRouteScreen(route: route)
        case .chat(let route): OpenChatScreen(route: route)
        case .more(let route): MoreRouteScreen(route: route)
        case .room(let id): RoomRouteScreen(roomID: id)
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
                ChatsHome(open: open)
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
    /// A menu leaves pictures out at accessibility text sizes, so the mark is in words there.
    let marksInWords: Bool

    var body: some View {
        Menu {
            ForEach(shell.workspaces) { workspace in
                Button {
                    Task { await shell.select(workspace.id) }
                } label: {
                    if workspace.id != shell.workspace?.id {
                        Text(workspace.displayName)
                    } else if marksInWords {
                        Text("\(workspace.displayName), in use")
                    } else {
                        Label(workspace.displayName, systemImage: "checkmark")
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(shell.workspace?.displayName ?? String(localized: "Switch workspace"))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Image(systemName: "chevron.down").imageScale(.small)
            }
            .frame(maxWidth: 200, minHeight: 44)
        }
        .accessibilityLabel(Text("Switch workspace"))
        .accessibilityValue(Text(shell.workspace?.displayName ?? ""))
    }
}
