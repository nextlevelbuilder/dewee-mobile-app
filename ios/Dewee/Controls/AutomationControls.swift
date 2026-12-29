import DeweeCore
import DeweeFeatures
import SwiftUI

extension AppModel {
    /// Whether this server can pause and resume a workspace's background work.
    var offersAutomationControls: Bool {
        guard case .ready(let meta, _) = server else { return false }
        return meta.supports.automationControls
    }
}

extension View {
    /// Puts "Pause all / Resume" and today's spend one step away, on a server that has them.
    func automationControls(isShown: Bool = true) -> some View {
        modifier(AutomationControlsButton(isShown: isShown))
    }
}

private struct AutomationControlsButton: ViewModifier {
    let isShown: Bool
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var openedIn: OpenWorkspace?

    func body(content: Content) -> some View {
        let open = isShown && model.isSignedIn && model.offersAutomationControls ? model.shell?.open : nil
        let store = open.map { open in open.store { AutomationStore($0) } }
        content
            .toolbar {
                if let open, let store, !store.isSwitchedOff {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            openedIn = open
                        } label: {
                            Image(systemName: store.isPaused ? "play.circle.fill" : "pause.circle")
                                .foregroundStyle(store.isPaused ? theme.warning : theme.accent)
                                .frame(minWidth: theme.minimumTouchTarget, minHeight: theme.minimumTouchTarget)
                        }
                        .accessibilityLabel(Text("Background work and spend", tableName: "Controls"))
                        .accessibilityValue(store.isPaused ? Text("Paused", tableName: "Controls") : Text(verbatim: ""))
                    }
                }
            }
            .task(id: store.map { ObjectIdentifier($0) }) {
                if let store, store.phase == .loading { await store.refresh() }
            }
            .sheet(isPresented: Binding(get: { openedIn != nil }, set: { if !$0 { openedIn = nil } })) {
                if let openedIn { AutomationSheet(open: openedIn) }
            }
    }
}

/// The workspace's background work, today's spend, and the one button that stops or restarts it all.
struct AutomationSheet: View {
    let open: OpenWorkspace
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            StillOpen(open: open) {
                AutomationContent(open: open, store: open.store { AutomationStore($0) })
            }
            .navigationTitle(Text("Background work", tableName: "Controls"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button { dismiss() } label: { Text("Done", tableName: "Controls") }
                }
            }
        }
    }
}

private struct AutomationContent: View {
    let open: OpenWorkspace
    let store: AutomationStore
    @Environment(AppModel.self) private var model

    var body: some View {
        content
            .task(id: ObjectIdentifier(store)) { await store.refresh() }
            .onDisappear { store.dismissProblem() }
    }

    @ViewBuilder private var content: some View {
        switch store.phase {
        case .loading:
            ProgressView("Loading…").frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let failure):
            if failure.code == "scope_required" {
                CapabilityUnavailableView(state: .scopeRequired, isAskedAtSignIn: model.asksAtSignIn(.workspaceControls))
            } else if store.isSwitchedOff {
                CapabilityUnavailableView(state: .off)
            } else {
                LoadFailureView(failure: failure) { Task { await store.refresh() } }
            }
        case .loaded:
            if let state = store.state {
                AutomationList(store: store, state: state, workspaceName: open.workspace.displayName)
            }
        }
    }
}

private struct AutomationList: View {
    let store: AutomationStore
    let state: AutomationState
    let workspaceName: String
    @State private var confirmingPause = false
    @Environment(\.theme) private var theme

    var body: some View {
        ScreenList {
            if let failure = store.staleFailure {
                Section { StaleNotice(failure: failure) { Task { await store.refresh() } } }
            }
            statusSection
            spendSection
            categoriesSection
        }
        .refreshable { await store.refresh() }
        .confirmationDialog(
            Text("Pause all background work in \(workspaceName)?", tableName: "Controls"),
            isPresented: $confirmingPause, titleVisibility: .visible
        ) {
            Button(role: .destructive) { perform(.pauseAll) } label: { Text("Pause all", tableName: "Controls") }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Scheduled and automatic work stops until you resume. Runs in progress are cancelled and don't start again.", tableName: "Controls")
        }
    }

    private var statusSection: some View {
        Section {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(state.active ? "All background work is paused" : "Background work is on", tableName: "Controls")
                        .font(.headline)
                    if state.active, let since = state.pausedAt {
                        Text("Since \(MoreFormat.dateTime(since))", tableName: "Controls")
                            .font(.footnote)
                            .foregroundStyle(theme.inkSecondary)
                    }
                    if let running = state.running {
                        Text("Running now: \(running)", tableName: "Controls")
                            .font(.footnote)
                            .foregroundStyle(theme.inkSecondary)
                    }
                }
            } icon: {
                Image(systemName: state.active ? "pause.circle.fill" : "checkmark.circle")
                    .foregroundStyle(state.active ? theme.warning : theme.inkSecondary)
            }
            .accessibilityElement(children: .combine)
            if state.spend?.budgetPaused == true {
                warning(Text("Today's spending limit is reached, so work is held and can't be resumed yet.", tableName: "Controls"))
            }
            if state.partialFailure {
                warning(Text(state.active ? "Some work couldn't be paused." : "Some work couldn't be restored.", tableName: "Controls"))
            }
            if state.totals.skippedModified > 0 {
                Text("Left as they are because they changed during the pause: \(state.totals.skippedModified)", tableName: "Controls")
                    .font(.footnote)
                    .foregroundStyle(theme.inkSecondary)
            }
            if let problem = store.problem { AutomationProblemView(store: store, problem: problem) }
            action
        }
    }

    @ViewBuilder private var action: some View {
        if let inFlight = store.inFlight {
            ProgressView {
                Text(inFlight == .pauseAll ? "Pausing…" : "Resuming…", tableName: "Controls")
            }
            .frame(maxWidth: .infinity, minHeight: theme.minimumTouchTarget)
        } else if !state.canManage {
            Text("Only a workspace owner or admin can pause or resume.", tableName: "Controls")
                .foregroundStyle(theme.inkSecondary)
        } else if state.active {
            Button { perform(.resume) } label: {
                Text("Resume", tableName: "Controls").frame(maxWidth: .infinity, minHeight: theme.minimumTouchTarget)
            }
            .filledButton()
            .disabled(state.spend?.budgetPaused == true)
        } else {
            Button(role: .destructive) { confirmingPause = true } label: {
                Text("Pause all", tableName: "Controls").frame(maxWidth: .infinity, minHeight: theme.minimumTouchTarget)
            }
            .filledButton(destructive: true)
        }
    }

    private var spendSection: some View {
        Section {
            if let spend = state.spend {
                LabeledContent {
                    if let today = spend.todayUSD {
                        Text(verbatim: MoreFormat.money(today, "USD"))
                    } else {
                        Text("Not known", tableName: "Controls")
                    }
                } label: {
                    Text("Spent today", tableName: "Controls")
                }
                LabeledContent {
                    switch spend.dailyCap {
                    case .limit(let limit): Text(verbatim: MoreFormat.money(limit, "USD"))
                    case .unlimited: Text("No daily limit", tableName: "Controls")
                    case .unknown: Text("Couldn't be read", tableName: "Controls")
                    }
                } label: {
                    Text("Daily limit", tableName: "Controls")
                }
            } else {
                Text("Today's spend and daily limit aren't shown here.", tableName: "Controls")
                    .foregroundStyle(theme.inkSecondary)
            }
        } header: {
            Text("Spend", tableName: "Controls")
        }
    }

    @ViewBuilder private var categoriesSection: some View {
        let rows = AutomationRow.rows(state.categories)
        if !rows.isEmpty {
            Section {
                ForEach(rows) { row in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: row.name).foregroundStyle(theme.ink)
                        Text("Running: \(row.running) · Paused: \(row.paused) · Cancelled: \(row.cancelled)", tableName: "Controls")
                            .font(.footnote)
                            .foregroundStyle(theme.inkSecondary)
                    }
                    .frame(minHeight: theme.minimumTouchTarget, alignment: .leading)
                    .accessibilityElement(children: .combine)
                }
            } header: {
                Text("What runs in the background", tableName: "Controls")
            }
        }
    }

    private func warning(_ text: Text) -> some View {
        Label { text } icon: {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(theme.warning)
        }
    }

    private func perform(_ action: AutomationStore.Action) {
        let store = store
        Task {
            await store.perform(action)
            announce(store)
        }
    }

    private func announce(_ store: AutomationStore) {
        guard store.problem == nil, let state = store.state else { return }
        AccessibilityNotification.Announcement(state.active
            ? String(localized: "All background work is paused", table: "Controls")
            : String(localized: "Background work is on", table: "Controls")
        ).post()
    }
}

private struct AutomationProblemView: View {
    let store: AutomationStore
    let problem: AutomationStore.Problem
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label { Text(message, tableName: "Controls") } icon: {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(theme.warning)
            }
            if problem.mayRetry {
                Button {
                    Task { await store.retry() }
                } label: {
                    Text("Try again", tableName: "Controls")
                        .frame(minHeight: theme.minimumTouchTarget)
                        .contentShape(Rectangle())
                }
            }
            if let requestID = problem.requestID { RequestIDLabel(requestID: requestID) }
        }
        .buttonStyle(.borderless)
        .accessibilityElement(children: .contain)
    }

    private var message: LocalizedStringKey {
        switch problem.kind {
        case .spendExhausted: "Today's spending limit is reached, so work is held and can't be resumed yet."
        case .busy: "Another pause or resume is still running. Check again in a moment."
        case .refused(.denied), .refused(.notMember): "The server doesn't allow this for your account in this workspace."
        case .refused(.signedOut): "Nothing was changed. Sign in again, then try once more."
        case .refused(.rateLimited): "Too many tries. Wait a minute, then try again."
        case .refused: "Nothing was changed."
        case .notDone: "That didn't happen. You can try again."
        case .unconfirmed: "Dewee didn't confirm the change, so it may or may not have happened."
        }
    }
}

/// One line of what runs in the background. Categories this app has no name for are added up.
private struct AutomationRow: Identifiable {
    let name: String
    var running = 0
    var paused = 0
    var cancelled = 0

    var id: String { name }

    static func rows(_ categories: [AutomationState.Category]) -> [AutomationRow] {
        var rows: [AutomationRow] = []
        for category in categories where category.running + category.paused + category.cancelled > 0 {
            let name = title(category.name)
            if let index = rows.firstIndex(where: { $0.name == name }) {
                rows[index].add(category)
            } else {
                var row = AutomationRow(name: name)
                row.add(category)
                rows.append(row)
            }
        }
        return rows
    }

    private mutating func add(_ category: AutomationState.Category) {
        running += category.running
        paused += category.paused
        cancelled += category.cancelled
    }

    private static func title(_ name: String) -> String {
        switch name {
        case "cron": String(localized: "Scheduled tasks", table: "Controls")
        case "proactive": String(localized: "Work agents start on their own", table: "Controls")
        case "team_room": String(localized: "Team room work", table: "Controls")
        case "devbox_work": String(localized: "DevBox work", table: "Controls")
        case "workflow": String(localized: "Workflows", table: "Controls")
        case "heartbeat": String(localized: "Regular check-ins", table: "Controls")
        case "event_triggers": String(localized: "Work started by events", table: "Controls")
        case "work_center": String(localized: "Work queue", table: "Controls")
        case "consolidation": String(localized: "Memory upkeep", table: "Controls")
        case "active_runs": String(localized: "Runs in progress", table: "Controls")
        case "delegations": String(localized: "Work handed to other agents", table: "Controls")
        default: String(localized: "Other background work", table: "Controls")
        }
    }
}
