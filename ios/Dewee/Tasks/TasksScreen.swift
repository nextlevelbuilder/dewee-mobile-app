import DeweeCore
import DeweeFeatures
import SwiftUI

/// The person's own tasks and, for roles that manage teams, what the teams work on.
struct TasksScreen: View {
    let open: OpenWorkspace
    @Environment(ShellNavigator.self) private var navigator

    var body: some View {
        @Bindable var navigator = navigator
        if open.context.teamTasksClosed == .forbidden {
            own
        } else {
            VStack(spacing: 0) {
                Picker("Whose tasks", selection: $navigator.showsTeamTasks) {
                    Text("Mine").tag(false)
                    Text("Teams").tag(true)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.vertical, 8)
                if navigator.showsTeamTasks {
                    TeamTasksList(store: open.store { TeamTasksStore($0) })
                } else {
                    own
                }
            }
            .background(Color(uiColor: .systemGroupedBackground))
        }
    }

    private var own: some View { OwnTasksList(store: open.store { TasksStore($0) }) }
}

/// The person's own tasks, page by page.
private struct OwnTasksList: View {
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
        ScreenList {
            if let failure = store.staleFailure {
                Section { StaleNotice(failure: failure, retry: refresh) }
            }
            Section {
                ForEach(store.tasks) { task in
                    StepLink(step: .app(.task(id: task.id))) { TaskRow(task: task) }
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

    private func refresh() {
        Task { await store.refresh() }
    }
}

private struct TaskRow: View {
    let task: WorkTask
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(task.displaySubject)
                .font(.body.weight(.medium))
                .foregroundStyle(theme.ink)
                .lineLimit(typeSize.isAccessibilitySize ? 6 : 3)
            Label(task.state.label, systemImage: task.state.systemImage)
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
