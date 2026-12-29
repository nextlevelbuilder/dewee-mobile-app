import DeweeFeatures
import SwiftUI

/// A screen under More. Opened by value, so it stays open when the window changes between the tab
/// bar and the sidebar.
enum MoreRoute: Hashable {
    case privacy, support, about, deleteAccount
    case entry(MoreEntry)
    case document(id: String)
    case feature(id: String)
    case devbox(DevBoxRoute)
}

struct MoreRouteScreen: View {
    let route: MoreRoute

    var body: some View {
        switch route {
        case .privacy: PrivacyView()
        case .support: SupportView()
        case .about: AboutScreen()
        case .deleteAccount: AccountDeletionScreen()
        case .entry(let entry): MoreEntryScreen(entry: entry)
        case .devbox(let route): OpenWorkspaceScreen { DevBoxRouteScreen(route: route, open: $0) }
        case .document(let id): OpenWorkspaceScreen { DocumentScreen(id: id, open: $0) }
        case .feature(let id):
            OpenWorkspaceScreen { FeatureScreen(id: id, store: $0.store { FeatureControlsStore($0) }, open: $0) }
        }
    }
}

/// A screen that belongs to the workspace it was opened in.
private struct OpenWorkspaceScreen<Content: View>: View {
    @ViewBuilder let content: (OpenWorkspace) -> Content
    @Environment(AppModel.self) private var model
    @State private var openedIn: OpenWorkspace?

    var body: some View {
        WorkspaceGate(tab: .more) { open in
            // Kept from the first time, so the screen can tell that another workspace is open now.
            content(openedIn ?? open).onAppear { openedIn = openedIn ?? open }
        }
    }
}
