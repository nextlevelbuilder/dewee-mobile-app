import SwiftUI

/// The four V1 sections. One job each (docs/SCREEN-MAP.md).
enum AppSection: String, CaseIterable, Identifiable, Hashable {
    case chats, inbox, tasks, more

    var id: String { rawValue }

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

/// Phone: a 4-tab bar. iPad and other regular-width layouts: a sidebar split view.
struct RootView: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var selection: AppSection = .chats

    var body: some View {
        if horizontalSizeClass == .regular {
            SplitShell(selection: $selection)
        } else {
            TabShell(selection: $selection)
        }
    }
}

private struct TabShell: View {
    @Binding var selection: AppSection

    var body: some View {
        TabView(selection: $selection) {
            ForEach(AppSection.allCases) { section in
                NavigationStack {
                    SectionScreen(section: section)
                }
                .tabItem { Label(section.title, systemImage: section.systemImage) }
                .tag(section)
            }
        }
    }
}

private struct SplitShell: View {
    @Binding var selection: AppSection

    var body: some View {
        NavigationSplitView {
            List(AppSection.allCases, selection: Binding<AppSection?>(get: { selection }, set: { if let s = $0 { selection = s } })) { section in
                NavigationLink(value: section) {
                    Label(section.title, systemImage: section.systemImage)
                }
            }
            .navigationTitle("Dewee")
        } detail: {
            NavigationStack {
                SectionScreen(section: selection)
            }
        }
    }
}

/// The content of one section. Until there is a sign-in, every section explains what it will hold
/// and leads to the one next action instead of showing invented data.
struct SectionScreen: View {
    let section: AppSection
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            switch section {
            case .chats:
                if model.isSignedIn {
                    StateView(
                        systemImage: "bubble.left.and.bubble.right",
                        title: "No chats on this device yet",
                        message: "Chats with your Super Agent arrive in the next release."
                    )
                } else {
                    SignInView()
                }
            case .inbox:
                StateView(
                    systemImage: "tray",
                    title: model.isSignedIn ? "Nothing waiting on you" : "Sign in to see your inbox",
                    message: "Approvals and questions from your agents will appear here."
                )
            case .tasks:
                StateView(
                    systemImage: "checklist",
                    title: model.isSignedIn ? "No tasks yet" : "Sign in to see your tasks",
                    message: "Work your agents are doing, and what they finished, will appear here."
                )
            case .more:
                MoreView()
            }
        }
        .navigationTitle(section.title)
    }
}
