import DeweeCore
import DeweeFeatures
import DeweeNetworking
import SwiftUI

/// The tasks of one team. It opens on what waits for a review.
struct TeamTasksList: View {
    let store: TeamTasksStore

    var body: some View {
        state
            .task(id: ObjectIdentifier(store)) {
                if store.teamsPhase == .loading { await store.refresh() }
            }
    }

    @ViewBuilder private var state: some View {
        if let closed = store.closedState {
            CapabilityUnavailableView(state: closed)
        } else {
            switch store.teamsPhase {
            case .loading:
                ProgressView("Loading…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let failure):
                LoadFailureView(failure: failure, retry: refresh)
            case .loaded:
                teams
            }
        }
    }

    @ViewBuilder private var teams: some View {
        if store.teams.isEmpty, !store.hasUnlistedTeams, store.staleFailure == nil {
            StateView(
                systemImage: "person.3",
                title: "No teams yet",
                message: "Create a team of agents in Dewee on the web, and follow its tasks here.",
                actionTitle: "Check again",
                action: refresh
            )
        } else {
            list.refreshable { await store.refresh() }
        }
    }

    private var list: some View {
        ScreenList {
            if let failure = store.staleFailure {
                Section { StaleNotice(failure: failure, retry: refresh) }
            }
            choices
            TeamTaskRows(store: store, retry: refresh)
        }
    }

    private var choices: some View {
        Section {
            Picker("Team", selection: chosenTeam) {
                ForEach(store.teams) { team in
                    (team.name.isEmpty ? Text("Unnamed team") : Text(verbatim: team.name)).tag(Optional(team.id))
                }
            }
            Picker("Show", selection: chosenFilter) {
                ForEach(TeamTaskFilter.allCases, id: \.self) { Text($0.label).tag($0) }
            }
        } footer: {
            if store.hasUnlistedTeams {
                Text("Some teams aren't shown here. See all of them in Dewee on the web.").footerNote()
            }
        }
    }

    private var chosenTeam: Binding<String?> {
        Binding(get: { store.teamID }, set: { id in
            guard let id else { return }
            Task { await store.choose(team: id) }
        })
    }

    private var chosenFilter: Binding<TeamTaskFilter> {
        Binding(get: { store.filter }, set: { filter in Task { await store.choose(filter: filter) } })
    }

    private func refresh() {
        Task { await store.refresh() }
    }
}

private struct TeamTaskRows: View {
    let store: TeamTasksStore
    let retry: @MainActor () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        if let team = store.teamID {
            switch store.phase {
            case .loading:
                Section { ProgressView("Loading…").frame(maxWidth: .infinity, minHeight: 88) }
            case .failed(let failure):
                Section { failed(failure) }
            case .loaded:
                loaded(team)
            }
        }
    }

    private func failed(_ failure: LoadFailure) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(failure.kind == .offline
                ? "Dewee can't reach the server. Check your connection and try again."
                : "The tasks of this team couldn't be loaded.")
                .foregroundStyle(theme.ink)
            Button(action: retry) {
                Text("Try again").frame(minHeight: theme.minimumTouchTarget)
            }
            .buttonStyle(.borderless)
            if let requestID = failure.requestID { RequestIDLabel(requestID: requestID) }
        }
    }

    private func loaded(_ team: String) -> some View {
        Section {
            if store.tasks.isEmpty, !store.hasMore, !store.hasUnreadable {
                Text(store.filter == .inReview ? "Nothing waits for a review in this team." : "No tasks here.")
                    .foregroundStyle(theme.inkSecondary)
            }
            ForEach(store.tasks) { task in
                StepLink(step: .work(.teamTask(team: team, id: task.id))) { TeamTaskRow(task: task) }
            }
            if store.hasMore {
                ShowMoreButton(isLoading: store.isLoadingMore) { Task { await store.loadMore() } }
            }
        } footer: {
            if store.hasUnreadable {
                Text("Some tasks can't be shown in this version of the app.").footerNote()
            }
        }
    }
}

private struct TeamTaskRow: View {
    let task: TeamTask
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(task.displaySubject)
                .font(.body.weight(.medium))
                .foregroundStyle(theme.ink)
                .lineLimit(typeSize.isAccessibilitySize ? 6 : 3)
            Label {
                Text(task.status.label)
            } icon: {
                Image(systemName: task.status.systemImage)
            }
            .labelStyle(InlineLabelStyle())
            .font(.footnote)
            .foregroundStyle(theme.inkSecondary)
            if let date = task.updatedAt ?? task.createdAt {
                Text(date, format: .relative(presentation: .named))
                    .font(.footnote)
                    .foregroundStyle(theme.inkSecondary)
            }
        }
        .frame(minHeight: theme.minimumTouchTarget, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// One task of a team, with its review when it waits for one.
struct TeamTaskScreen: View {
    let open: OpenWorkspace
    let review: TeamTaskReview

    var body: some View {
        DecisionList(open: open, review: review) { task, now in
            TeamTaskFacts(task: task, open: open)
            if task.status == .inReview {
                TeamTaskActions(review: review, mayReview: open.context.mayReview(task), now: now)
            }
            Section {
                TechnicalDetails(rows: [
                    ("Task ID", task.id),
                    ("Agent", task.ownerAgentKey ?? ""),
                ])
            }
        }
        .navigationTitle("Team task")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct TeamTaskFacts: View {
    let task: TeamTask
    let open: OpenWorkspace
    @Environment(\.theme) private var theme

    var body: some View {
        Section {
            Text(task.displaySubject)
                .font(.headline)
                .foregroundStyle(theme.ink)
                .textSelection(.enabled)
                .accessibilityAddTraits(.isHeader)
            Label {
                Text(task.status.label)
            } icon: {
                Image(systemName: task.status.systemImage)
            }
            if let reference = task.reference { FactRow("Reference", Text(verbatim: reference)) }
            if let agent = task.ownerAgentKey { AgentFact("Agent", agent: agent, open: open) }
        }
        if let description = task.description {
            Section("What was asked") {
                Text(verbatim: description).foregroundStyle(theme.ink).textSelection(.enabled)
            }
        }
        if task.status == .inProgress {
            TaskProgress(percent: task.progressPercent, step: task.progressStep)
        }
        TaskDates(created: task.createdAt, updated: task.updatedAt)
    }
}

private struct TeamTaskActions: View {
    let review: TeamTaskReview
    let mayReview: Bool
    let now: Date
    @State private var confirmsApproval = false
    @State private var asksForReason = false

    var body: some View {
        if mayReview {
            // Together, so neither answer is further away than the other.
            Section {
                approve
                reject
            }
        } else {
            Section {
                ExplanationRow(text: "This waits for a review. Your role in this workspace can't review it here.")
            }
        }
    }

    private var approve: some View {
        DecisionButton(title: "Approve", isEnabled: review.mayAnswer(.approve, at: now)) { confirmsApproval = true }
            .filledButton()
            .listRowSeparator(.hidden)
            .alert("Approve this task?", isPresented: $confirmsApproval) {
                Button("Approve") { Task { await review.decide(.approve) } }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The task leaves review and counts as done.")
            }
    }

    private var reject: some View {
        DecisionButton(
            title: "Reject…", isEnabled: review.mayAnswer(.reject(reason: ""), at: now), role: .destructive
        ) { asksForReason = true }
            .sheet(isPresented: $asksForReason) {
                ReasonSheet(
                    title: "Reject this task?",
                    explanation: "The task leaves review and is cancelled. It is not sent back for more work.",
                    sendTitle: "Reject", limit: TeamTaskAnswer.maxReasonLength
                ) { reason in
                    Task { await review.decide(.reject(reason: reason)) }
                }
            }
    }
}

extension TeamTask {
    var displaySubject: String { subject.isEmpty ? String(localized: "Untitled task") : subject }
}

extension TeamTaskFilter {
    var label: LocalizedStringResource {
        switch self {
        case .inReview: "Waiting for review"
        case .active: "In progress"
        case .completed: "Done"
        case .all: "All tasks"
        }
    }
}

extension TeamTaskStatus {
    var label: LocalizedStringResource {
        switch self {
        case .pending: "Not started"
        case .inProgress: "In progress"
        case .inReview: "Waiting for review"
        case .completed: "Done"
        case .blocked: "Blocked"
        case .failed: "Failed"
        case .cancelled: "Cancelled"
        case .stale: "No recent progress"
        case .unknown: "Status unknown"
        }
    }

    var systemImage: String {
        switch self {
        case .pending: "circle"
        case .inProgress: "circle.dotted"
        case .inReview: "eye"
        case .completed: "checkmark.circle"
        case .blocked: "pause.circle"
        case .failed: "xmark.octagon"
        case .cancelled: "minus.circle"
        case .stale: "clock.badge.exclamationmark"
        case .unknown: "questionmark.circle"
        }
    }
}
