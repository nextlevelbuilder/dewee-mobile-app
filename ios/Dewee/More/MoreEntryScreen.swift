import DeweeCore
import DeweeFeatures
import SwiftUI

extension MoreEntry {
    var title: LocalizedStringKey {
        switch self {
        case .search: "Search"
        case .knowledge: "Knowledge"
        case .agents: "Agents"
        case .connectors: "Connectors"
        case .usage: "Usage"
        case .devices: "Devices"
        case .features: "Workspace features"
        }
    }

    var systemImage: String {
        switch self {
        case .search: "magnifyingglass"
        case .knowledge: "book"
        case .agents: "person.2"
        case .connectors: "link"
        case .usage: "chart.bar"
        case .devices: "laptopcomputer.and.iphone"
        case .features: "switch.2"
        }
    }
}

/// One workspace screen under More. It checks the workspace and the feature again, because either
/// can change while the screen is open, and starts over in another workspace.
struct MoreEntryScreen: View {
    let entry: MoreEntry

    var body: some View {
        WorkspaceGate(tab: .more) { open in
            screen(open).id(ObjectIdentifier(open))
        }
        .navigationTitle(entry.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private func screen(_ open: OpenWorkspace) -> some View {
        let state = entry.state(in: open.context)
        if state.isUsable {
            content(open)
        } else {
            // Agents come with chat; the other entries need permissions the sign-in does not ask for.
            CapabilityUnavailableView(state: state, isAskedAtSignIn: entry == .agents)
        }
    }

    @ViewBuilder private func content(_ open: OpenWorkspace) -> some View {
        switch entry {
        case .search: WorkspaceSearchScreen(open: open)
        case .knowledge: KnowledgeScreen(open: open)
        case .agents: AgentsScreen(open: open)
        case .connectors: ConnectorsScreen(open: open)
        case .usage: UsageScreen(open: open)
        case .devices: DevicesScreen(open: open)
        case .features: FeaturesScreen(open: open)
        }
    }
}
