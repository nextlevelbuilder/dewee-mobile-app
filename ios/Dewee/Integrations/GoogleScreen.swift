import DeweeCore
import DeweeFeatures
import SwiftUI

/// The person's own Google connection, and the calendars and tables agents can read for them.
struct GoogleScreen: View {
    let open: OpenWorkspace
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let store = open.store { GoogleStore($0) }
        Group {
            switch store.phase {
            case .loading:
                ProgressView(dataText("Loading…")).frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let failure):
                LoadFailureView(failure: failure) { Task { await store.refresh() } }
            case .loaded:
                ScreenList {
                    if let failure = store.staleFailure {
                        Section { StaleNotice(failure: failure) { Task { await store.refresh() } } }
                    }
                    if store.offersGoogle, let status = store.status {
                        GoogleAccountSection(store: store, status: status)
                    }
                    SourceListSection(store: store)
                }
                .refreshable { await store.refresh() }
            }
        }
        .task(id: ObjectIdentifier(store)) { await store.refresh() }
        // Coming back from the browser.
        .onChange(of: scenePhase) {
            if scenePhase == .active { Task { await store.refresh() } }
        }
    }
}

private struct GoogleAccountSection: View {
    let store: GoogleStore
    let status: GoogleStatus
    @State private var isDisconnecting = false
    @Environment(\.openURL) private var openURL
    @Environment(\.theme) private var theme

    var body: some View {
        Section {
            account
            if store.inFlight != nil {
                ProgressView(dataText("Working…")).frame(maxWidth: .infinity, minHeight: 44)
            }
            if let problem = store.problem {
                SectionFailure(failure: problem) { Task { await store.refresh() } }
            }
        } header: {
            Text(verbatim: dataText("Your Google account"))
        } footer: {
            Text(verbatim: dataText("Signing in and choosing files happen in your browser. The app never sees your Google password."))
                .footerNote()
        }
    }

    @ViewBuilder private var account: some View {
        let email = status.personal?.email?.plainLine ?? dataText("your Google account")
        switch status.personal?.status {
        case nil:
            NoteRow(title: dataText("Not connected"))
            connect(dataText("Connect Google"))
        case .pendingAuthorization:
            NoteRow(title: dataText("Waiting for you to finish signing in"), systemImage: "hourglass")
            button(dataText("Check again")) { await store.refresh() }
            connect(dataText("Open Google again"))
            button(dataText("Cancel")) { await store.cancel() }
        case .pendingConfirmation:
            NoteRow(
                title: dataText("Is this the right account?"),
                message: email,
                systemImage: "person.crop.circle.badge.questionmark")
            button(dataText("Yes, connect \(email)")) { await store.confirm() }
            button(dataText("Cancel")) { await store.cancel() }
        case .connected:
            NoteRow(title: dataText("Connected"), message: email, systemImage: "checkmark.circle")
            if status.pickerAvailable, status.personal?.products.contains(.sheets) == true {
                NavigationLink(value: ShellStep.more(.integration(.addSheet))) {
                    Text(verbatim: dataText("Add a spreadsheet")).frame(minHeight: theme.minimumTouchTarget)
                }
            }
            disconnect(email)
        case .reconnectRequired:
            NoteRow(title: dataText("Needs to be connected again"), message: email, systemImage: "exclamationmark.triangle")
            connect(dataText("Connect again"))
            disconnect(email)
        case .unknown:
            NoteRow(title: dataText("Status unknown"), message: dataText("Update the app, or check in Dewee on the web."))
        }
    }

    @ViewBuilder private func connect(_ title: String) -> some View {
        if status.handoffAvailable, !status.connectableProducts.isEmpty {
            button(title) {
                if let url = await store.connect() { openURL(url) }
            }
        } else {
            NoteRow(title: dataText("This server can't connect Google from the app. Use Dewee on the web."))
        }
    }

    private func disconnect(_ email: String) -> some View {
        Button(role: .destructive) {
            isDisconnecting = true
        } label: {
            Text(verbatim: dataText("Disconnect")).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        }
        .disabled(store.inFlight != nil)
        .confirmationDialog(
            dataText("Disconnect \(email)? Agents can no longer read your calendar or sheets from it."),
            isPresented: $isDisconnecting, titleVisibility: .visible
        ) {
            Button(dataText("Disconnect"), role: .destructive) { Task { await store.disconnect() } }
        }
    }

    private func button(_ title: String, _ action: @escaping @MainActor () async -> Void) -> some View {
        Button {
            Task { await action() }
        } label: {
            Text(verbatim: title).frame(maxWidth: .infinity, minHeight: theme.minimumTouchTarget, alignment: .leading)
        }
        .disabled(store.inFlight != nil)
    }
}

private struct SourceListSection: View {
    let store: GoogleStore
    @Environment(\.theme) private var theme

    var body: some View {
        Section {
            let bindings = store.sources?.bindings.items ?? []
            if bindings.isEmpty {
                NoteRow(
                    title: dataText("No calendars or tables yet"),
                    message: dataText("Connect Google and add a spreadsheet, or ask a member to share one."))
            }
            ForEach(bindings) { binding in
                NavigationLink(value: ShellStep.more(.integration(.source(id: binding.id)))) {
                    NoteRow(
                        title: binding.displayTitle, message: binding.ownerLine,
                        systemImage: binding.kind == .calendar ? "calendar" : "tablecells")
                }
                .disabled(binding.kind == .unknown)
            }
        } header: {
            Text(verbatim: dataText("Calendars and tables"))
        } footer: {
            if store.sources?.truncated == true || (store.sources?.bindings.unreadableCount ?? 0) > 0 {
                Text(verbatim: dataText("Some aren't shown here. See all of them in Dewee on the web.")).footerNote()
            }
        }
    }
}

extension SourceBinding {
    var displayTitle: String {
        let title = title.plainLine
        return title.isEmpty ? dataText("Untitled") : title
    }

    var ownerLine: String {
        if owned { return scope == .workspace ? dataText("Yours, shared with the workspace") : dataText("Only yours") }
        if let owner = ownerName?.plainLine, !owner.isEmpty { return dataText("Shared by \(owner)") }
        return dataText("Shared with the workspace")
    }
}
