import DeweeCore
import DeweeFeatures
import SwiftUI

/// The DevBoxes the person may read here. Looking never wakes one.
struct DevBoxesScreen: View {
    let open: OpenWorkspace

    var body: some View {
        let store = open.store { DevBoxStore($0) }
        content(store)
            // Read again each time the screen appears, keeping what is shown.
            .task(id: ObjectIdentifier(store)) { await store.refresh() }
    }

    @ViewBuilder private func content(_ store: DevBoxStore) -> some View {
        switch store.phase {
        case .loading:
            ProgressView("Loading…").frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let failure):
            LoadFailureView(failure: failure) { Task { await store.refresh() } }
        case .loaded:
            DevBoxRows(store: store)
        }
    }
}

private struct DevBoxRows: View {
    let store: DevBoxStore
    @Environment(\.theme) private var theme

    var body: some View {
        ScreenList {
            if let failure = store.staleFailure {
                Section { StaleNotice(failure: failure) { Task { await store.refresh() } } }
            }
            Section {
                if store.boxes.isEmpty {
                    empty
                }
                ForEach(store.boxes) { box in
                    NavigationLink(value: ShellStep.more(.devbox(.box(id: box.id)))) { row(box) }
                }
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    if store.isTruncated, !store.boxes.isEmpty {
                        Text("Only the first \(store.boxes.count) DevBoxes are listed. You can open more that aren't shown here.", tableName: "DevBox")
                    }
                    if store.controlState == .scopeRequired {
                        Text("Sign out and sign in again to wake, put to sleep or stop DevBoxes on this device.", tableName: "DevBox")
                    }
                }
                .footerNote()
            }
        }
        .refreshable { await store.refresh() }
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(store.isTruncated ? "Nothing listed" : "No DevBoxes to show", tableName: "DevBox")
                .font(.body.weight(.medium))
                .foregroundStyle(theme.ink)
            Text(store.isTruncated
                ? "There are DevBoxes you can open, but your server didn't list any of them here."
                : "This workspace has no DevBox you can open. If you expected one, ask a workspace admin.",
                tableName: "DevBox")
                .font(.callout)
                .foregroundStyle(theme.inkSecondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    private func row(_ box: DevBox) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                DevBoxName(box: box).foregroundStyle(theme.ink)
                Text(box.state.label, tableName: "DevBox")
                    .font(.callout)
                    .foregroundStyle(theme.inkSecondary)
                if store.control(of: box.id).confirmation != nil {
                    Text("Waiting for your answer", tableName: "DevBox")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(theme.warning)
                }
            }
        } icon: {
            Image(systemName: box.state.systemImage)
                .foregroundStyle(theme.inkSecondary)
                .accessibilityHidden(true)
        }
        .frame(minHeight: theme.minimumTouchTarget, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct DevBoxName: View {
    let box: DevBox

    var body: some View {
        let name = box.name.plainLine
        if name.isEmpty {
            Text("Unnamed DevBox", tableName: "DevBox")
        } else {
            Text(verbatim: name)
        }
    }
}

extension DevBoxState {
    var label: LocalizedStringKey {
        switch self {
        case .unprovisioned: "Not set up"
        case .provisioning: "Setting up"
        case .ready: "Ready"
        case .sleeping: "Asleep"
        case .stopped: "Stopped"
        case .failed: "Failed"
        case .unknown: "Unknown state"
        }
    }

    var about: LocalizedStringKey {
        switch self {
        case .unprovisioned: "This DevBox hasn't been set up yet, so nothing can run on it."
        case .provisioning: "This DevBox is being set up. It isn't ready for work yet."
        case .ready: "This DevBox is on and ready for work."
        case .sleeping: "This DevBox is asleep. Looking at it here doesn't wake it."
        case .stopped: "This DevBox is stopped. Looking at it here doesn't start it."
        case .failed: "Something went wrong with this DevBox. Ask a workspace admin to check it."
        case .unknown: "Your server reports a state this version of Dewee doesn't know yet."
        }
    }

    var systemImage: String {
        switch self {
        case .unprovisioned: "square.dashed"
        case .provisioning: "hourglass"
        case .ready: "checkmark.circle"
        case .sleeping: "moon.zzz"
        case .stopped: "stop.circle"
        case .failed: "exclamationmark.triangle"
        case .unknown: "questionmark.circle"
        }
    }
}
