import DeweeCore
import DeweeFeatures
import SwiftUI

/// One of the person's own tasks as the server reports it now, and the way to stop it.
struct TaskScreen: View {
    let id: String
    let open: OpenWorkspace

    var body: some View {
        let review = open.store { TasksStore($0) }.task(id)
        DecisionList(open: open, review: review) { task, now in
            TaskSummary(task: task, open: open)
            if task.state == .running { TaskProgress(percent: task.progressPercent, step: task.progressStep) }
            TaskStopSection(review: review, availability: open.context.stopAvailability(task), now: now)
            TaskOutcome(task: task)
            TaskLinks(task: task)
            TaskDates(created: task.createdAt, updated: task.updatedAt, completed: task.completedAt)
            Section {
                TechnicalDetails(rows: [
                    ("Task ID", task.id),
                    ("Run", task.runID ?? ""),
                    ("Trace", task.traceID ?? ""),
                    ("Agent", task.agentKey ?? ""),
                ])
            }
        }
        .id(ObjectIdentifier(review))
        .navigationTitle("Task")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct TaskSummary: View {
    let task: WorkTask
    let open: OpenWorkspace
    @Environment(\.theme) private var theme

    var body: some View {
        Section {
            Text(task.displaySubject)
                .font(.headline)
                .foregroundStyle(theme.ink)
                .textSelection(.enabled)
                .accessibilityAddTraits(.isHeader)
            Label(task.state.label, systemImage: task.state.systemImage)
            if let agent = task.agentKey { AgentFact("Agent", agent: agent, open: open) }
        }
        if let description = task.description {
            Section("What was asked") {
                Text(verbatim: description).foregroundStyle(theme.ink).textSelection(.enabled)
            }
        }
    }
}

private struct TaskStopSection: View {
    let review: TaskStopReview
    let availability: StopAvailability
    let now: Date
    @Environment(AppModel.self) private var model
    @State private var confirms = false

    var body: some View {
        switch availability {
        case .hidden:
            EmptyView()
        case .closed(let state):
            Section { ExplanationRow(text: reason(state)) }
        case .offered:
            Section {
                DecisionButton(title: "Stop task", isEnabled: review.mayAnswer(.stop, at: now), role: .destructive) {
                    confirms = true
                }
                .alert("Stop this task?", isPresented: $confirms) {
                    Button("Stop task", role: .destructive) { Task { await review.decide(.stop) } }
                    Button("Keep working", role: .cancel) {}
                } message: {
                    Text("The agent stops working on it. What it already did stays done.")
                }
            }
        }
    }

    private func reason(_ state: CapabilityState) -> LocalizedStringResource {
        switch state {
        case .scopeRequired where model.asksAtSignIn(.workspaceControls):
            "Stopping tasks needs another permission. Sign out and sign in again to allow it on your device."
        case .scopeRequired:
            "Stopping tasks isn't included in this sign-in. You can stop it in Dewee on the web."
        case .off:
            "Stopping tasks is turned off in this workspace."
        case .on, .forbidden, .unsupported, .unknown:
            "This server doesn't let the app stop tasks yet. You can stop it in Dewee on the web."
        }
    }
}

private struct TaskOutcome: View {
    let task: WorkTask
    @Environment(\.theme) private var theme

    var body: some View {
        if let result = task.result {
            Section {
                Text(verbatim: result).foregroundStyle(theme.ink).textSelection(.enabled)
            } header: {
                CopyHeader(title: "Result", text: result)
            }
        }
        if task.state != .running, let reason = task.stoppedReason {
            Section("Why it ended") {
                Text(verbatim: reason).foregroundStyle(theme.ink).textSelection(.enabled)
            }
        }
    }
}

private struct TaskLinks: View {
    let task: WorkTask
    @Environment(ShellNavigator.self) private var navigator

    var body: some View {
        Section {
            if let runID = task.runID {
                NavigationLink(value: ShellStep.app(.run(id: runID))) {
                    Label("See the steps", systemImage: "list.bullet.rectangle").frame(minHeight: 44)
                }
            }
            if let sessionKey = task.sessionKey {
                Button {
                    navigator.open(.chat(sessionKey: sessionKey))
                } label: {
                    Label("Open the chat", systemImage: "bubble.left").frame(minHeight: 44)
                }
            }
        } footer: {
            if task.runID == nil {
                Text("The steps show here once your server links this task to its run.").footerNote()
            }
        }
    }
}

struct TaskProgress: View {
    let percent: Int
    let step: String?

    var body: some View {
        Section("Progress") {
            ProgressView(value: Double(percent), total: 100) {
                Text(Double(percent) / 100, format: .percent)
            }
            if let step {
                Text(verbatim: step)
            }
        }
    }
}

struct TaskDates: View {
    let created: Date?
    let updated: Date?
    var completed: Date?

    var body: some View {
        Section {
            if let created { row("Started", created) }
            if let updated { row("Last update", updated) }
            if let completed { row("Finished", completed) }
        }
    }

    private func row(_ title: LocalizedStringKey, _ date: Date) -> some View {
        FactRow(title, Text(date, format: .dateTime.day().month().hour().minute()))
    }
}
