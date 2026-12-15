import SwiftUI

/// The iOS 1.0 sections: Chats and Settings (DECISIONS.md, early iOS submission). Inbox and Tasks
/// join when they hold real data; until then there is no empty tab (docs/SCREEN-MAP.md).
enum AppSection: String, CaseIterable, Identifiable, Hashable {
    case chats, settings

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .chats: "Chats"
        case .settings: "Settings"
        }
    }

    var systemImage: String {
        switch self {
        case .chats: "bubble.left.and.bubble.right"
        case .settings: "gearshape"
        }
    }
}

/// Phone: a tab bar. iPad and other regular-width layouts: a sidebar split view.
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

/// The content of one section. Until there is a sign-in, Chats leads to the one next action
/// instead of showing invented data.
struct SectionScreen: View {
    let section: AppSection
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            switch section {
            case .chats:
                if model.isSignedIn, let chat = model.chat {
                    ChatsScreen(store: chat)
                } else {
                    SignInView()
                }
            case .settings:
                SettingsView()
            }
        }
        .navigationTitle(section.title)
    }
}
