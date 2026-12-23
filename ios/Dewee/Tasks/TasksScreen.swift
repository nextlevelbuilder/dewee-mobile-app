import DeweeCore
import DeweeFeatures
import SwiftUI

/// The person's own tasks, page by page.
struct TasksScreen: View {
    let store: TasksStore

    var body: some View {
        state
            // The store is a new one after the role or the workspace's features changed.
            .task(id: ObjectIdentifier(store)) {
                if store.phase == .loading { await store.refresh() }
            }
    }

    @ViewBuilder private var state: some View {
        switch store.phase {
        case .loading:
            ProgressView("Loading…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let failure):
            LoadFailureView(failure: failure, retry: refresh)
        case .loaded:
            if store.tasks.isEmpty, !store.hasMore, !store.hasUnreadable, store.staleFailure == nil {
                StateView(
                    systemImage: "checklist",
                    title: "No tasks yet",
                    message: "When an agent works on something for you, you can follow it here.",
                    actionTitle: "Check again",
                    action: refresh
                )
            } else {
                list.refreshable { await store.refresh() }
            }
        }
    }

    private var list: some View {
        List {
            if let failure = store.staleFailure {
                Section { StaleNotice(failure: failure, retry: refresh) }
            }
            Section {
                ForEach(store.tasks) { task in
                    NavigationLink(value: AppRoute.task(id: task.id)) { TaskRow(task: task) }
                }
                if store.hasMore {
                    Button {
                        Task { await store.loadMore() }
                    } label: {
                        HStack(spacing: 8) {
                            Text("Show more")
                            if store.isLoadingMore { ProgressView() }
                        }
                        .frame(minHeight: 44)
                    }
                    .disabled(store.isLoadingMore)
                }
            } footer: {
                if store.hasUnreadable {
                    Text("Some tasks can't be shown in this version of the app.")
                }
            }
        }
    }

    private func refresh() {
        Task { await store.refresh() }
    }
}

private struct TaskRow: View {
    let task: WorkTask
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(task.displaySubject)
                .font(.body.weight(.medium))
                .foregroundStyle(theme.ink)
                .lineLimit(2)
            Label(task.state.label, systemImage: task.state.systemImage)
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

/// One task as the server reports it now.
struct TaskScreen: View {
    let id: String
    let open: OpenWorkspace

    var body: some View {
        LiveReadView(open: open, read: LiveRead<WorkTask>.task(id, in: open.context)) { task in
            Section {
                Text(task.displaySubject)
                    .font(.headline)
                    .textSelection(.enabled)
                Label(task.state.label, systemImage: task.state.systemImage)
            }
            if task.state == .running { TaskProgress(task: task) }
            TaskDates(task: task)
        }
        .navigationTitle("Task")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct TaskProgress: View {
    let task: WorkTask

    var body: some View {
        Section("Progress") {
            ProgressView(value: Double(task.progressPercent), total: 100) {
                Text(Double(task.progressPercent) / 100, format: .percent)
            }
            if let step = task.progressStep {
                Text(verbatim: step)
            }
        }
    }
}

private struct TaskDates: View {
    let task: WorkTask

    var body: some View {
        Section {
            if let date = task.createdAt { row("Started", date) }
            if let date = task.updatedAt { row("Last update", date) }
            if let date = task.completedAt { row("Finished", date) }
        }
    }

    private func row(_ title: LocalizedStringKey, _ date: Date) -> some View {
        LabeledContent(title) {
            Text(date, format: .dateTime.day().month().hour().minute())
        }
    }
}

extension WorkTask {
    var displaySubject: String { subject.isEmpty ? String(localized: "Untitled task") : subject }
}

extension WorkTaskState {
    var label: LocalizedStringKey {
        switch self {
        case .running: "Working…"
        case .completed: "Done"
        case .failed: "Failed"
        case .stopped: "Stopped"
        case .needsHuman: "Waiting for a person"
        case .outcomeUnknown: "Outcome unknown"
        case .unknown: "Status unknown"
        }
    }

    var systemImage: String {
        switch self {
        case .running: "circle.dotted"
        case .completed: "checkmark.circle"
        case .failed: "xmark.octagon"
        case .stopped: "stop.circle"
        case .needsHuman: "person.crop.circle.badge.exclamationmark"
        case .outcomeUnknown, .unknown: "questionmark.circle"
        }
    }
}
