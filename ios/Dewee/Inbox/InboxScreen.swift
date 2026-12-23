import DeweeCore
import DeweeFeatures
import SwiftUI

/// What waits for an answer: this person's first, then what others answer.
struct InboxScreen: View {
    let store: InboxStore

    var body: some View {
        state.toolbar {
            ToolbarItem(placement: .topBarTrailing) { decided }
        }
    }

    @ViewBuilder private var state: some View {
        switch store.phase {
        case .loading:
            // The shell reads the Inbox as soon as the workspace opens, for its badge.
            ProgressView("Loading…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let failure):
            LoadFailureView(failure: failure, retry: refresh)
        case .loaded:
            // Requests run out while the list is open, so it is drawn again as time passes.
            TimelineView(.periodic(from: .now, by: 30)) { timeline in
                list(at: timeline.date)
            }
            .refreshable { await store.refresh() }
        }
    }

    @ViewBuilder private func list(at now: Date) -> some View {
        let mine = store.needsMe(at: now)
        let others = store.waitingOnOthers(at: now)
        if mine.isEmpty, others.isEmpty, store.isComplete {
            StateView(
                systemImage: "tray",
                title: "Nothing needs you",
                message: "When an agent asks for approval or has a question, it shows up here.",
                actionTitle: "Check again",
                action: refresh
            )
        } else {
            ScreenList {
                if let failure = store.staleFailure {
                    Section { StaleNotice(failure: failure, retry: refresh) }
                }
                if !mine.isEmpty {
                    Section("Needs you (\(mine.count))") {
                        ForEach(mine) { InboxLink(item: $0) }
                    }
                }
                if !others.isEmpty {
                    Section("Waiting on others") {
                        ForEach(others) { InboxLink(item: $0) }
                    }
                }
                if store.hasUnlisted {
                    Section {
                        Text("Some requests aren't shown here. See all of them in Dewee on the web.")
                            .font(.callout)
                    }
                }
            }
        }
    }

    private var decided: some View {
        StepLink(step: .work(.decidedApprovals)) {
            Label("Recently decided", systemImage: "clock.arrow.circlepath")
                .frame(minWidth: 44, minHeight: 44)
        }
    }

    private func refresh() {
        Task { await store.refresh() }
    }
}

private struct InboxLink: View {
    let item: InboxItem

    var body: some View {
        StepLink(step: .work(WorkRoute(item))) { InboxRow(item: item) }
    }
}

private struct InboxRow: View {
    let item: InboxItem
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.theme) private var theme

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 4) {
                heading
                    .font(.body.weight(.medium))
                    .foregroundStyle(theme.ink)
                if !detail.isEmpty {
                    Text(verbatim: detail)
                        .font(.callout)
                        .foregroundStyle(theme.inkSecondary)
                        .lineLimit(typeSize.isAccessibilitySize ? 6 : 3)
                }
                if let deadline = item.deadline {
                    Text("Expires \(deadline, format: .relative(presentation: .named))")
                        .font(.footnote)
                        .foregroundStyle(theme.inkSecondary)
                }
            }
        } icon: {
            Image(systemName: systemImage).foregroundStyle(theme.accent)
        }
        .frame(minHeight: theme.minimumTouchTarget, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var heading: Text {
        switch item {
        case .approval(let approval):
            return approval.isWorkflowApproval ? Text("Approve a workflow step") : Text("Approve a command")
        case .interaction(let interaction):
            return interaction.agentName.isEmpty
                ? Text("An agent is asking")
                : Text("\(interaction.agentName) is asking")
        }
    }

    private var detail: String {
        switch item {
        case .approval(let approval): return approval.commandSummary
        case .interaction(let interaction): return interaction.actionSummary
        }
    }

    private var systemImage: String {
        switch item {
        case .approval: return "checkmark.shield"
        case .interaction: return "questionmark.bubble"
        }
    }
}
