import DeweeCore
import DeweeFeatures
import SwiftUI

/// The person's own paired devices, what agents may do on each, and taking either back.
struct DevicesScreen: View {
    let open: OpenWorkspace

    var body: some View {
        let store = open.store { DevicesStore($0) }
        content(store)
            .task(id: ObjectIdentifier(store)) {
                if store.phase == .loading { await store.refresh() }
            }
            .sheet(isPresented: asking(store)) {
                RevocationSheet(store: store)
            }
    }

    private func asking(_ store: DevicesStore) -> Binding<Bool> {
        Binding(get: { store.revocation != nil }, set: { if !$0 { store.dismiss() } })
    }

    @ViewBuilder private func content(_ store: DevicesStore) -> some View {
        switch store.phase {
        case .loading:
            ProgressView("Loading…").frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let failure):
            LoadFailureView(failure: failure) { Task { await store.refresh() } }
        case .loaded:
            DeviceList(store: store)
        }
    }
}

private struct DeviceList: View {
    let store: DevicesStore

    var body: some View {
        List {
            if let failure = store.staleFailure {
                Section { StaleNotice(failure: failure, retry: refresh) }
            }
            if let failure = store.accessFailure {
                Section("Access on your devices") { SectionFailure(failure: failure, retry: refresh) }
            }
            if store.groups.isEmpty, store.unreadableDevices == 0 {
                EmptyNote(
                    title: "No devices enrolled yet",
                    message: "Browsers with the Dewee extension and computers with Dewee Desktop appear here once you enrol them there. Enrolling grants nothing by itself."
                )
            }
            ForEach(store.groups) { DeviceSection(store: store, group: $0) }
            notes
        }
        .refreshable { await store.refresh() }
    }

    @ViewBuilder private var notes: some View {
        if store.unreadableDevices > 0 || store.unreadableAccess > 0 {
            Section {
                if store.unreadableDevices > 0 {
                    Text("Devices not shown because their details were unreadable: \(store.unreadableDevices)")
                }
                if store.unreadableAccess > 0 {
                    Text("Access not shown because its details were unreadable: \(store.unreadableAccess)")
                }
            }
            .font(.callout)
        }
        if !store.groups.isEmpty {
            Section {} footer: {
                Text("Agents get access to a device only when you approve a request. Approved access appears here, and you can revoke it at any time.")
            }
        }
    }

    private func refresh() {
        Task { await store.refresh() }
    }
}

private struct DeviceSection: View {
    let store: DevicesStore
    let group: DevicesStore.Group
    @Environment(\.theme) private var theme

    var body: some View {
        Section {
            if let device = group.device { DeviceRow(device: device) }
            if group.access.isEmpty, store.hasReadAccess {
                Text("No access granted on this device").foregroundStyle(theme.inkSecondary)
            }
            ForEach(group.access) { access in
                AccessRow(access: access, deviceName: name) { ask(access) }
            }
            if let device = group.device {
                Button("Remove device", role: .destructive) {
                    store.ask(.device(device.id), name: device.displayName)
                }
                .frame(minHeight: theme.minimumTouchTarget)
                .accessibilityLabel(Text("Remove \(device.displayName)"))
            }
        } header: {
            Text(verbatim: name)
        }
    }

    private var name: String { group.device?.displayName ?? String(localized: "Unknown device") }

    private func ask(_ access: DeviceAccess) {
        let question = String(localized: "\(access.agentsText) will lose this access on \(name): \(access.scopeText).")
        store.ask(.access(access.id), name: question)
    }
}

private struct DeviceRow: View {
    let device: PairedDevice
    @Environment(\.theme) private var theme

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(device.kindLabel).foregroundStyle(theme.ink)
                Text(device.state.label)
                if let date = device.lastSeenAt, device.state != .online {
                    Text("Last seen \(date, format: .relative(presentation: .named))")
                }
            }
            .font(.callout)
            .foregroundStyle(theme.inkSecondary)
        } icon: {
            Image(systemName: device.systemImage).foregroundStyle(theme.inkSecondary)
        }
        .frame(minHeight: theme.minimumTouchTarget, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct AccessRow: View {
    let access: DeviceAccess
    let deviceName: String
    let revoke: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            details
            if access.mayRevoke {
                Button(role: .destructive, action: revoke) {
                    Text("Revoke").frame(minHeight: theme.minimumTouchTarget)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(Text("Revoke the access of \(access.agentsText) on \(deviceName)"))
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: access.agentsText)
                .font(.body.weight(.medium))
                .foregroundStyle(theme.ink)
            Text(verbatim: access.scopeText).foregroundStyle(theme.ink)
            if let actions = access.actionsText { Text(verbatim: actions) }
            Text(access.state.label)
            if let date = access.expiresAt, access.state != .unknown { expiry(date) }
        }
        .font(.callout)
        .foregroundStyle(theme.inkSecondary)
        .fixedSize(horizontal: false, vertical: true)
        .frame(minHeight: theme.minimumTouchTarget, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func expiry(_ date: Date) -> some View {
        switch access.state {
        case .active: Text("Expires \(date, format: .relative(presentation: .named))")
        case .expired: Text("Ended \(date, format: .relative(presentation: .named))")
        case .revoked, .unknown: EmptyView()
        }
    }
}

/// Asks before anything is taken back, then says what the server answered. It stays open while the
/// request is under way, so the answer is never missed.
private struct RevocationSheet: View {
    let store: DevicesStore
    @Environment(\.theme) private var theme

    var body: some View {
        ScrollView {
            if let revocation = store.revocation {
                VStack(alignment: .leading, spacing: 16) {
                    RevocationText(revocation: revocation)
                    RevocationButtons(store: store, revocation: revocation)
                }
                .padding(24)
                .frame(maxWidth: 520, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
        .background(theme.paper)
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled(store.revocation?.step == .working)
    }
}

private struct RevocationText: View {
    let revocation: DevicesStore.Revocation
    @Environment(\.theme) private var theme

    var body: some View {
        let words = RevocationWords(revocation)
        Text(words.title)
            .font(.title3.weight(.semibold))
            .foregroundStyle(theme.ink)
            .accessibilityAddTraits(.isHeader)
        ForEach(Array(words.body.enumerated()), id: \.offset) { _, line in
            line
                .foregroundStyle(theme.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        if case .finished(_, let requestID?) = revocation.step {
            RequestIDLabel(requestID: requestID)
        }
    }
}

private struct RevocationButtons: View {
    let store: DevicesStore
    let revocation: DevicesStore.Revocation
    @Environment(\.theme) private var theme

    var body: some View {
        switch revocation.step {
        case .confirming:
            confirmButton(isDevice ? "Remove device" : "Revoke access")
            closeButton(isDevice ? "Keep device" : "Keep access")
        case .working:
            ProgressView(isDevice ? "Removing…" : "Revoking…")
                .frame(maxWidth: .infinity, minHeight: theme.minimumTouchTarget)
        case .finished:
            if revocation.mayTryAgain { confirmButton("Try again") }
            closeButton("Close")
        }
    }

    private var isDevice: Bool {
        if case .device = revocation.target { return true }
        return false
    }

    private func confirmButton(_ title: LocalizedStringKey) -> some View {
        Button(role: .destructive) {
            Task { await store.confirm() }
        } label: {
            Text(title).frame(maxWidth: .infinity, minHeight: theme.minimumTouchTarget)
        }
        .buttonStyle(.borderedProminent)
        .tint(theme.danger)
    }

    private func closeButton(_ title: LocalizedStringKey) -> some View {
        Button {
            store.dismiss()
        } label: {
            Text(title).frame(maxWidth: .infinity, minHeight: theme.minimumTouchTarget)
        }
        .buttonStyle(.bordered)
    }
}

@MainActor
private struct RevocationWords {
    let title: LocalizedStringKey
    let body: [Text]

    init(_ revocation: DevicesStore.Revocation) {
        switch (revocation.target, revocation.step) {
        case (.device, .finished(let result, _)): self.init(device: result)
        case (.access, .finished(let result, _)): self.init(access: result)
        case (.device, _):
            self.init(title: "Remove this device?", body: [
                Text("\(revocation.name) will be removed from your devices. Every agent loses its access there, and anything an agent is doing on it stops."),
                Text("Nothing is deleted on the device itself. To use it with agents again, enrol it again on that device."),
            ])
        case (.access, _):
            // The name is already a sentence in the person's language.
            self.init(title: "Revoke access?", body: [
                Text(verbatim: revocation.name),
                Text("The device stays enrolled, and other access is not changed."),
            ])
        }
    }

    private init(device result: DevicesStore.Result) {
        switch result {
        case .done:
            self.init("Removed", "This device is no longer enrolled, and all access on it has ended.")
        case .unconfirmed:
            self.init("Not confirmed", "Dewee didn't confirm the removal, so it may or may not have happened. Look at the list before you try again; trying again never removes it twice.")
        case .signedOut:
            self.init("Your session has expired", "Sign in again, then remove the device from this page. Nothing was removed.")
        case .denied:
            self.init("Not removed", "Nothing was removed. Only the person who enrolled this device can remove it; check that you're signed in with that account.")
        case .gone:
            self.init("Already gone", "This device was no longer enrolled.")
        case .busy:
            self.init("Not removed", "Dewee couldn't remove this device just now. Nothing was removed; try again in a moment.")
        case .refused:
            self.init("Not removed", "Dewee couldn't remove this device, and trying again won't change that.")
        }
    }

    private init(access result: DevicesStore.Result) {
        switch result {
        case .done:
            self.init("Revoked", "This access has ended. The device stays enrolled.")
        case .unconfirmed:
            self.init("Not confirmed", "Dewee didn't confirm the revoke, so it may or may not have happened. Look at the list before you try again; trying again never revokes it twice.")
        case .signedOut:
            self.init("Your session has expired", "Sign in again, then revoke from this page. Nothing was revoked.")
        case .denied:
            self.init("Not revoked", "Nothing was revoked. Only the person who enrolled this device can revoke access on it; check that you're signed in with that account.")
        case .gone:
            self.init("Already gone", "This access was no longer there.")
        case .busy:
            self.init("Not revoked", "Dewee couldn't revoke this just now. Nothing was revoked; try again in a moment.")
        case .refused:
            self.init("Not revoked", "Dewee couldn't revoke this access, and trying again won't change that.")
        }
    }

    private init(_ title: LocalizedStringKey, _ line: LocalizedStringKey) {
        self.init(title: title, body: [Text(line)])
    }

    private init(title: LocalizedStringKey, body: [Text]) {
        self.title = title
        self.body = body
    }
}
