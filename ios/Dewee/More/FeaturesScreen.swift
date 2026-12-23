import DeweeCore
import DeweeFeatures
import SwiftUI

/// The workspace's features and why each is on or off, for owners and admins.
struct FeaturesScreen: View {
    let open: OpenWorkspace

    var body: some View {
        let store = open.store { FeatureControlsStore($0) }
        content(store)
            .task(id: ObjectIdentifier(store)) {
                if store.phase == .loading { await store.refresh() }
            }
    }

    @ViewBuilder private func content(_ store: FeatureControlsStore) -> some View {
        switch store.phase {
        case .loading:
            ProgressView("Loading…").frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let failure):
            LoadFailureView(failure: failure) { Task { await store.refresh() } }
        case .loaded:
            FeatureList(store: store, open: open)
        }
    }
}

private struct FeatureList: View {
    let store: FeatureControlsStore
    let open: OpenWorkspace

    var body: some View {
        ScreenList {
            if let failure = store.staleFailure {
                Section { StaleNotice(failure: failure) { Task { await store.refresh() } } }
            }
            if store.choicesIgnored {
                Section { IgnoredChoicesNote() }
            }
            if store.flags.isEmpty, !store.hasUnreadable {
                EmptyNote(title: "This server has no features to choose from")
            }
            ForEach(groups, id: \.self) { group in
                Section {
                    ForEach(store.flags.filter { $0.group == group }) { flag in
                        NavigationLink(value: ShellStep.more(.feature(id: flag.id))) {
                            FeatureRow(flag: flag)
                        }
                    }
                } header: {
                    Text(verbatim: group.plainLine)
                }
            }
            if store.hasUnreadable {
                Section { Text("Some features can't be shown in this version of the app.") }
            }
        }
        .refreshable { await store.refresh() }
    }

    /// In the order the server lists them.
    private var groups: [String] {
        store.flags.reduce(into: []) { groups, flag in
            if !groups.contains(flag.group) { groups.append(flag.group) }
        }
    }
}

private struct IgnoredChoicesNote: View {
    var body: some View {
        Text("This server ignores workspace choices at the moment. They are kept, but have no effect and can't be changed.")
            .font(.callout)
            .footerNote()
    }
}

private struct FeatureRow: View {
    let flag: WorkspaceFeatureFlag
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: flag.displayName).foregroundStyle(theme.ink)
            Text(flag.effective ? "On" : "Off")
                .font(.footnote)
                .foregroundStyle(theme.inkSecondary)
        }
        .frame(minHeight: theme.minimumTouchTarget, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// One feature: its state, why, and the workspace's own choice, changed only after a question.
struct FeatureScreen: View {
    let id: String
    let store: FeatureControlsStore
    let open: OpenWorkspace
    @Environment(AppModel.self) private var model
    @State private var asked: FeatureControlsStore.Choice?
    @Environment(\.theme) private var theme

    var body: some View {
        StillOpen(open: open) {
            if let flag = store.flags.first(where: { $0.id == id }) {
                ScreenList {
                    FeatureStateSection(flag: flag, names: names)
                    choiceSection(flag)
                    Section { TechnicalDetails(rows: [("Feature ID", flag.id)]) }
                }
            } else {
                StateView(
                    systemImage: "questionmark.folder",
                    title: "This isn't here any more",
                    message: "Go back to the list and choose again."
                )
            }
        }
        .navigationTitle("Feature")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Change this for the whole workspace?", isPresented: isAsking, titleVisibility: .visible, presenting: asked) { choice in
            Button(choice.confirmTitle) { apply(choice) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text(verbatim: question)
        }
        .onDisappear { store.dismissProblem() }
    }

    @ViewBuilder private func choiceSection(_ flag: WorkspaceFeatureFlag) -> some View {
        Section {
            if flag.belongsToWorkspace {
                Picker("Choice for this workspace", selection: choice(flag)) {
                    Text("Server default").tag(FeatureControlsStore.Choice.followDefault)
                    Text("On").tag(FeatureControlsStore.Choice.on)
                    Text("Off").tag(FeatureControlsStore.Choice.off)
                }
                .pickerStyle(.inline)
                .disabled(!store.mayChange(flag))
                if store.changing == flag.id { ProgressView("Saving…") }
            } else {
                Text("The server runs this for every workspace, so it can't be changed here.")
                    .foregroundStyle(theme.inkSecondary)
            }
            if let problem = store.problem, problem.flagID == flag.id { FeatureProblem(problem: problem) }
        } footer: {
            if store.choicesIgnored { IgnoredChoicesNote() }
        }
    }

    private var names: [String: String] {
        Dictionary(store.flags.map { ($0.id, $0.displayName) }, uniquingKeysWith: { first, _ in first })
    }

    private func choice(_ flag: WorkspaceFeatureFlag) -> Binding<FeatureControlsStore.Choice> {
        Binding(
            get: { FeatureControlsStore.choice(of: flag) },
            set: { if $0 != FeatureControlsStore.choice(of: flag) { asked = $0 } }
        )
    }

    private var isAsking: Binding<Bool> {
        Binding(get: { asked != nil }, set: { if !$0 { asked = nil } })
    }

    /// Names the feature and repeats the server's own warning.
    private var question: String {
        guard let flag = store.flags.first(where: { $0.id == id }) else { return "" }
        let risk = flag.riskNote.plainLine
        return risk.isEmpty ? flag.displayName : "\(flag.displayName)\n\n\(risk)"
    }

    private func apply(_ choice: FeatureControlsStore.Choice) {
        let model = model
        Task {
            // The feature may open or close other screens, so the workspace is read again.
            if await store.set(id, to: choice) { await model.shell?.refresh() }
        }
    }
}

private struct FeatureStateSection: View {
    let flag: WorkspaceFeatureFlag
    let names: [String: String]
    @Environment(\.theme) private var theme

    var body: some View {
        Section {
            Text(verbatim: flag.displayName).font(.headline)
            LabeledContent("Status") { Text(flag.effective ? "On" : "Off") }
            reason.foregroundStyle(theme.inkSecondary)
            if case .needs(let parents) = flag.reason {
                ForEach(parents, id: \.self) { Text(verbatim: names[$0] ?? $0.plainLine) }
            }
            let risk = flag.riskNote.plainLine
            if !risk.isEmpty {
                Label { Text(verbatim: risk) } icon: { Image(systemName: "exclamationmark.triangle") }
            }
        }
    }

    private var reason: Text {
        switch flag.reason {
        case .stopped: Text("Turned off for everyone by an emergency switch.")
        case .heldBySystem: Text("The server's own setting keeps this off.")
        case .needs: Text("Off because these features are off:")
        case .workspaceChoice: Text("Chosen for this workspace.")
        case .systemDefault: Text("Follows the server's default.")
        case .unknown: Text("The server didn't give a reason this app knows.")
        }
    }
}

private struct FeatureProblem: View {
    let problem: FeatureControlsStore.Problem
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label { Text(message) } icon: {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(theme.warning)
            }
            if let requestID = problem.requestID { RequestIDLabel(requestID: requestID) }
        }
        .buttonStyle(.borderless)
        .accessibilityElement(children: .contain)
    }

    private var message: LocalizedStringKey {
        switch problem.kind {
        case .refused(.denied), .refused(.notMember):
            "The server doesn't allow this for your account in this workspace."
        case .refused(.signedOut):
            "Nothing was changed. Sign in again, then try once more."
        case .refused(.notFound), .refused(.unsupported):
            "Nothing was changed. This server no longer offers this feature."
        case .refused, .notChanged:
            "Nothing was changed. You can try again."
        case .unconfirmed:
            "Dewee didn't confirm the change, so it may or may not have happened. Go back and refresh the list before you try again."
        }
    }
}

extension FeatureControlsStore.Choice {
    fileprivate var confirmTitle: LocalizedStringKey {
        switch self {
        case .on: "Turn on for this workspace"
        case .off: "Turn off for this workspace"
        case .followDefault: "Follow the server's default"
        }
    }
}

extension WorkspaceFeatureFlag {
    /// The server describes its features; their ids are internal.
    fileprivate var displayName: String {
        let text = description.plainLine
        return text.isEmpty ? String(localized: "Feature without a description") : text
    }
}
