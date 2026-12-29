import DeweeCore
import DeweeFeatures
import SwiftUI

/// One connector. Signing it in again happens on the console, in the system browser.
struct ConnectorScreen: View {
    let id: String
    let open: OpenWorkspace
    @State private var store: ConnectorStore?
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            let state = open.context.capabilities.state(of: .connectors)
            if !state.isUsable {
                CapabilityUnavailableView(state: state)
            } else if let store {
                ScreenList { ConnectorRows(store: store, open: open) }
                    .refreshable { await store.read.refresh() }
            } else {
                ProgressView(dataText("Loading…")).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle(dataText("Connector"))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: open.refreshCount) {
            let current = store ?? ConnectorStore(open.context, connectorID: id, consoleOrigin: consoleOrigin)
            store = current
            await current.read.refresh()
        }
        .onChange(of: scenePhase) {
            if scenePhase == .active { Task { await store?.read.refresh() } }
        }
    }

    private var consoleOrigin: URL? {
        if case .ready(let meta, _) = model.server { return meta.consoleOrigin }
        return nil
    }
}

private struct ConnectorRows: View {
    let store: ConnectorStore
    let open: OpenWorkspace
    @Environment(\.openURL) private var openURL
    @Environment(\.theme) private var theme

    var body: some View {
        Section {
            LiveReadRows(read: store.read) { connector in
                Text(verbatim: name(connector)).font(.headline)
                Label { Text(connector.health.label) } icon: { Image(systemName: connector.health.systemImage) }
                if connector.needsReconnect { reconnecting(connector) }
                TechnicalDetails(rows: [("Error code", connector.lastErrorCode?.plainLine ?? "")])
            }
        } footer: {
            Text(verbatim: dataText("Add and change connectors in Dewee on the web.")).footerNote()
        }
    }

    @ViewBuilder private func reconnecting(_ connector: Connector) -> some View {
        if store.mayReconnect(connector) {
            Button {
                Task {
                    if let url = await store.reconnect() { openURL(url) }
                }
            } label: {
                HStack {
                    Text(verbatim: dataText("Sign in again"))
                    if store.isStarting { ProgressView() }
                }
                .frame(minHeight: theme.minimumTouchTarget)
            }
            .disabled(store.isStarting)
            .accessibilityHint(Text(verbatim: dataText("Opens Dewee in your browser")))
            Text(verbatim: dataText("Opens Dewee in your browser. Come back here when you're done."))
                .font(.footnote)
                .foregroundStyle(theme.inkSecondary)
        } else {
            Text(verbatim: open.context.role.mayManageWorkspace
                ? dataText("Sign it in again in Dewee on the web.")
                : dataText("A workspace owner or admin can sign it in again."))
                .foregroundStyle(theme.inkSecondary)
        }
        if let problem = store.problem { SectionFailure(failure: problem) { Task { await store.read.refresh() } } }
    }

    private func name(_ connector: Connector) -> String {
        let name = connector.name.plainLine
        return name.isEmpty ? String(localized: "Unnamed connector") : name
    }
}
