import DeweeCore
import DeweeFeatures
import SwiftUI

/// What an agent did in one run, step by step.
struct RunScreen: View {
    let id: String
    let open: OpenWorkspace
    @Environment(\.theme) private var theme

    var body: some View {
        LiveReadView(open: open, read: LiveRead<RunView>.run(id, in: open.context)) { run in
            Section {
                Label(run.state.label, systemImage: run.state.systemImage)
            }
            Section("Steps") {
                if run.steps.isEmpty {
                    Text("No steps were recorded.").foregroundStyle(theme.inkSecondary)
                }
                ForEach(run.steps) { RunStepRow(step: $0) }
            }
            if let trace = run.traceID, open.context.capabilities.state(of: .activity).isUsable {
                Section {
                    NavigationLink(value: ShellStep.more(.activity(.trace(id: trace)))) {
                        Label("See the full trace", systemImage: "clock.arrow.circlepath")
                            .frame(minHeight: theme.minimumTouchTarget)
                    }
                }
            }
        }
        .navigationTitle("Run")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct RunStepRow: View {
    let step: RunStep
    @Environment(\.theme) private var theme

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 4) {
                title.foregroundStyle(theme.ink)
                Text(step.state.label)
                    .font(.footnote)
                    .foregroundStyle(theme.inkSecondary)
                if let date = step.startedAt {
                    Text(date, format: .dateTime.hour().minute().second())
                        .font(.footnote)
                        .foregroundStyle(theme.inkSecondary)
                }
            }
        } icon: {
            Image(systemName: step.state.systemImage)
                .foregroundStyle(step.state == .failed ? theme.danger : theme.inkSecondary)
        }
        .frame(minHeight: theme.minimumTouchTarget, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var title: Text {
        if let title = step.title, !title.isEmpty { return Text(verbatim: title) }
        return Text("Step")
    }
}

extension RunState {
    var label: LocalizedStringKey {
        switch self {
        case .running: "Working…"
        case .completed: "Done"
        case .failed: "Failed"
        case .cancelled: "Stopped"
        case .unknown: "Outcome unknown"
        }
    }

    var systemImage: String {
        switch self {
        case .running: "circle.dotted"
        case .completed: "checkmark.circle"
        case .failed: "xmark.octagon"
        case .cancelled: "stop.circle"
        case .unknown: "questionmark.circle"
        }
    }
}

extension RunStep.State {
    var label: LocalizedStringKey {
        switch self {
        case .current: "Working…"
        case .done: "Done"
        case .failed: "Failed"
        case .stopped: "Stopped"
        case .unknown: "Outcome unknown"
        }
    }

    var systemImage: String {
        switch self {
        case .current: "circle.dotted"
        case .done: "checkmark.circle"
        case .failed: "xmark.octagon"
        case .stopped: "stop.circle"
        case .unknown: "questionmark.circle"
        }
    }
}
