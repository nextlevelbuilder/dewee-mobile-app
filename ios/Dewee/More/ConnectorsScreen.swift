import DeweeCore
import DeweeFeatures
import SwiftUI

/// The workspace's connectors and how each is doing. Choosing one opens it.
struct ConnectorsScreen: View {
    let open: OpenWorkspace

    var body: some View {
        LiveReadView(open: open, read: LiveRead<ConnectorList>.connectors(in: open.context)) { list in
            let attention = list.connectors.items.filter(\.health.needsAttention)
            let others = list.connectors.items.filter { !$0.health.needsAttention }
            if !attention.isEmpty {
                Section("Needs attention") {
                    ForEach(attention) { ConnectorLink(connector: $0) }
                }
            }
            Section {
                if list.connectors.items.isEmpty, list.connectors.unreadableCount == 0 {
                    EmptyNote(
                        title: "No connectors yet",
                        message: "Connectors let agents work with other services. Add them in Dewee on the web."
                    )
                }
                ForEach(others) { ConnectorLink(connector: $0) }
            } footer: {
                ConnectorsFooter(isIncomplete: list.truncated || list.connectors.unreadableCount > 0)
            }
        }
    }
}

private struct ConnectorsFooter: View {
    let isIncomplete: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: dataText("Add and change connectors in Dewee on the web."))
            if isIncomplete {
                Text("Some connectors aren't shown here. See all of them in Dewee on the web.")
            }
        }
        .footerNote()
    }
}

private struct ConnectorLink: View {
    let connector: Connector

    var body: some View {
        NavigationLink(value: ShellStep.more(.integration(.connector(id: connector.id)))) {
            ConnectorRow(connector: connector)
        }
    }
}

private struct ConnectorRow: View {
    let connector: Connector
    @Environment(\.theme) private var theme

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(name).foregroundStyle(theme.ink)
                Text(connector.health.label)
                    .font(.footnote)
                    .foregroundStyle(theme.inkSecondary)
                if let code = connector.lastErrorCode {
                    Text("Error code: \(code.plainLine)")
                        .font(.footnote)
                        .foregroundStyle(theme.inkSecondary)
                }
            }
        } icon: {
            Image(systemName: connector.health.systemImage)
                .foregroundStyle(connector.health.needsAttention ? theme.warning : theme.inkSecondary)
        }
        .frame(minHeight: theme.minimumTouchTarget, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var name: String {
        let name = connector.name.plainLine
        return name.isEmpty ? String(localized: "Unnamed connector") : name
    }
}

extension ConnectorHealth {
    var label: LocalizedStringKey {
        switch self {
        case .connected: "Connected"
        case .on: "On"
        case .off: "Off"
        case .pending: "Being set up"
        case .needsConnecting: "Needs an account to be connected"
        case .needsReconnecting: "Needs to be connected again"
        case .needsConsent: "Waiting for someone to agree to its access"
        case .receivingUnverified: "Can send; receiving isn't confirmed"
        case .unknown: "Status unknown"
        }
    }

    var systemImage: String {
        switch self {
        case .connected: "checkmark.circle"
        case .on: "power.circle"
        case .off: "pause.circle"
        case .pending: "hourglass"
        case .needsConnecting, .needsReconnecting, .needsConsent, .receivingUnverified: "exclamationmark.triangle"
        case .unknown: "questionmark.circle"
        }
    }
}
