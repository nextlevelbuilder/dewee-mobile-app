import DeweeCore
import DeweeFeatures
import SwiftUI

/// One approval: the full command, who asked, and the decision.
struct ApprovalScreen: View {
    let open: OpenWorkspace
    let inbox: InboxStore
    let id: String

    var body: some View {
        let review = inbox.review(approval: id)
        DecisionList(open: open, review: review) { approval, now in
            ApprovalSummary(approval: approval, now: now)
            ApprovalCommand(approval: approval)
            ApprovalRequest(approval: approval, open: open)
            if approval.status != .pending { ApprovalDecided(approval: approval) }
            if let runs = review.earlierRuns { EarlierRuns(runs: runs) }
            ApprovalActions(inbox: inbox, review: review, approval: approval, now: now)
            if review.sending == nil, approval.actionability(at: now).isClosed {
                NextInboxItem(inbox: inbox, id: InboxItem.approval(approval).id, now: now)
            }
            ApprovalTechnicalDetails(approval: approval)
        }
        .navigationTitle("Approval")
        .navigationBarTitleDisplayMode(.inline)
    }
}

extension ApprovalActionability {
    var isClosed: Bool {
        if case .closed = self { return true }
        return false
    }
}

private struct ApprovalSummary: View {
    let approval: Approval
    let now: Date
    @Environment(\.theme) private var theme

    var body: some View {
        let progress = hasRunOut ? ApprovalProgress.expired : approval.progress
        Section {
            Text(approval.isWorkflowApproval ? "Approve a workflow step" : "Approve a command")
                .font(.headline)
                .foregroundStyle(theme.ink)
                .accessibilityAddTraits(.isHeader)
            if !approval.isWorkflowApproval, let preview = approval.preview {
                Text(verbatim: preview)
                    .foregroundStyle(theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Label {
                Text(progress.label)
            } icon: {
                Image(systemName: progress.systemImage)
            }
            if progress == .waiting, let deadline = approval.expiresAt.date {
                Text("Expires \(deadline, format: .relative(presentation: .named))")
                    .font(.callout)
                    .foregroundStyle(theme.inkSecondary)
            }
            if let risk = riskText(approval.riskClass) {
                Label { risk } icon: { Image(systemName: "gauge.with.dots.needle.33percent") }
            }
        }
    }

    private var hasRunOut: Bool {
        guard approval.status == .pending, let deadline = approval.expiresAt.date else { return false }
        return deadline <= now
    }
}

/// Everything that would run, never shortened.
private struct ApprovalCommand: View {
    let approval: Approval
    @Environment(\.theme) private var theme

    var body: some View {
        if approval.isWorkflowApproval {
            workflow
        } else {
            command
        }
    }

    private var command: some View {
        Section {
            if approval.command.isEmpty {
                ExplanationRow(text: "The server didn't send the full command.")
            } else {
                Text(verbatim: approval.command)
                    .font(.callout.monospaced())
                    .foregroundStyle(theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            if !approval.workingDirectory.isEmpty {
                FactRow("Runs in", Text(verbatim: approval.workingDirectory).font(.callout.monospaced()))
            }
        } header: {
            if approval.command.isEmpty {
                Text("Command")
            } else {
                CopyHeader(title: "Command", text: approval.command)
            }
        }
    }

    private var workflow: some View {
        Section("What happens") {
            Text(approval.approvalType == "workflow_publish"
                ? "Approving publishes this version of the workflow."
                : "Approving lets the workflow go on with this step.")
            if !approval.commandSummary.isEmpty { Text(verbatim: approval.commandSummary) }
            evidence("Version", "version")
            evidence("Steps", "node_count")
            evidence("Steps that change something", "side_effect_nodes")
        }
    }

    @ViewBuilder private func evidence(_ name: LocalizedStringKey, _ key: String) -> some View {
        if let value = approval.evidence[key], !value.isEmpty {
            FactRow(name, Text(verbatim: value))
        }
    }
}

private struct ApprovalRequest: View {
    let approval: Approval
    let open: OpenWorkspace
    @Environment(ShellNavigator.self) private var navigator

    var body: some View {
        Section("Request") {
            requester
            if !approval.requestReason.isEmpty {
                FactRow("Reason", Text(verbatim: approval.requestReason))
            }
            if !approval.expectedEffects.isEmpty {
                FactRow("Expected effect", Text(verbatim: approval.expectedEffects))
            }
            if let date = approval.createdAt.date {
                FactRow("Asked", Text(date, format: .dateTime.day().month().hour().minute()))
            }
            // Only the person's own chats open here.
            if isMine, !approval.sessionKey.isEmpty {
                Button {
                    navigator.open(.chat(sessionKey: approval.sessionKey))
                } label: {
                    Label("Open the chat", systemImage: "bubble.left").frame(minHeight: 44)
                }
            }
        }
    }

    private var userID: String { open.context.userID }

    private var isMine: Bool { !approval.requesterUserID.isEmpty && approval.requesterUserID == userID }

    @ViewBuilder private var requester: some View {
        switch approval.requester {
        case .agent(let id):
            AgentFact("Asked by agent", agent: id, open: open)
            if !approval.requesterUserID.isEmpty { FactRow("Working for", person(approval.requesterUserID)) }
        case .person(let id):
            FactRow("Asked by", person(id))
        case .unknown:
            FactRow("Asked by", Text("The server didn't say"))
        }
    }

    /// The server sends no names; the id is under the technical details.
    private func person(_ id: String) -> Text { id == userID ? Text("You") : Text("Another person") }
}

private struct ApprovalDecided: View {
    let approval: Approval

    var body: some View {
        Section("Decision") {
            if !approval.decisionReason.isEmpty {
                FactRow("Reason", Text(verbatim: approval.decisionReason))
            }
            if let date = approval.settledAt {
                FactRow(approval.status == .expired ? "Ran out of time" : "Decided", time(date))
            }
            if let date = approval.executedAt.date {
                FactRow("Ran", time(date))
            }
        }
    }

    private func time(_ date: Date) -> Text { Text(date, format: .dateTime.day().month().hour().minute()) }
}

/// Runs of the same command that started and never reported how they ended.
private struct EarlierRuns: View {
    let runs: [PriorApproval]

    var body: some View {
        if !runs.isEmpty {
            Section("Earlier runs without a result") {
                ForEach(runs.indices, id: \.self) { index in
                    if let date = runs[index].executedAt.date {
                        FactRow("Started", Text(date, format: .dateTime.day().month().hour().minute()))
                    } else {
                        Text("Start time not known")
                    }
                }
            }
        }
    }
}

private struct ApprovalActions: View {
    let inbox: InboxStore
    let review: ApprovalReview
    let approval: Approval
    let now: Date
    @State private var confirmsApproval = false
    @State private var asksForReason = false

    var body: some View {
        switch approval.actionability(at: now) {
        case .closed:
            EmptyView()
        case .approveOrDeny, .denyOnly:
            if inbox.mayDecideApprovals {
                // Together, so neither answer is further away than the other.
                Section {
                    approve
                    deny
                } footer: {
                    if case .denyOnly(let reason) = approval.actionability(at: now) {
                        Text(approveBlockedText(reason)).footerNote()
                    } else if review.earlierRuns != nil {
                        Text("Approving stays closed here, because nobody knows how an earlier run of this command ended.").footerNote()
                    }
                }
            } else {
                Section { ExplanationRow(text: "You can follow this here. An owner or admin of the workspace decides it.") }
            }
        }
    }

    private var approve: some View {
        DecisionButton(title: "Approve", isEnabled: review.mayAnswer(.approve, at: now)) { confirmsApproval = true }
            .filledButton()
            .listRowSeparator(.hidden)
            .alert("Approve exactly this?", isPresented: $confirmsApproval) {
                Button("Approve") { Task { await review.decide(.approve) } }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(approval.isWorkflowApproval
                    ? "The workflow goes on as shown."
                    : "The agent runs the command exactly as shown.")
            }
    }

    private var deny: some View {
        DecisionButton(title: "Deny…", isEnabled: mayDeny, role: .destructive) { asksForReason = true }
            .sheet(isPresented: $asksForReason) {
                ReasonSheet(
                    title: "Deny this request?", explanation: "It won't run, and the agent is told why.",
                    sendTitle: "Deny", limit: ApprovalAnswer.maxReasonLength
                ) { reason in
                    Task { await review.decide(.deny(reason: reason)) }
                }
            }
    }

    private var mayDeny: Bool { review.mayAnswer(.deny(reason: ""), at: now) }
}

private struct ApprovalTechnicalDetails: View {
    let approval: Approval

    var body: some View {
        Section {
            TechnicalDetails(rows: [
                ("Approval ID", approval.id),
                ("Command hash", approval.commandHash),
                ("Agent", approval.agentID),
                ("Requested by", approval.requesterUserID),
                ("Decided by", approval.resolverUserID),
                ("Rule", approval.matchedRule),
                ("Risk class", approval.riskClass),
                ("Workflow", approval.evidence["workflow_id"] ?? ""),
                ("Run", approval.evidence["run_id"] ?? ""),
                ("Run result", approval.executionOutcome),
            ])
        }
    }
}

/// The way on after a decision, without going back to the list first.
struct NextInboxItem: View {
    let inbox: InboxStore
    let id: String
    let now: Date
    @Environment(ShellNavigator.self) private var navigator

    var body: some View {
        if let next = inbox.next(after: id, at: now) {
            Section {
                Button {
                    replace(with: WorkRoute(next))
                } label: {
                    Label("Next request (\(count) left)", systemImage: "arrow.right.circle")
                        .frame(minHeight: 44)
                }
            }
        }
    }

    private var count: Int { inbox.needsMe(at: now).filter { $0.id != id }.count }

    /// The next one takes this one's place, so Back leads to the list.
    private func replace(with route: WorkRoute) {
        let binding = navigator.path(in: .inbox)
        var path = binding.wrappedValue
        if !path.isEmpty { path.removeLast() }
        path.append(.work(route))
        binding.wrappedValue = path
    }
}
