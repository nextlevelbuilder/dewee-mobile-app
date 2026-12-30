import DeweeCore
import DeweeFeatures
import SwiftUI

/// One question or request an agent asked this person, and the answer.
struct InteractionScreen: View {
    let open: OpenWorkspace
    let inbox: InboxStore
    let id: String

    var body: some View {
        let review = inbox.review(interaction: id)
        DecisionList(open: open, review: review) { detail, now in
            InteractionSummary(interaction: detail.summary, now: now)
            InteractionFacts(interaction: detail.summary)
            InteractionOutcome(detail: detail)
            InteractionActions(review: review, detail: detail, now: now)
                .id(detail.choice.map { $0.options.map(\.id) })
            if !detail.runID.isEmpty {
                Section {
                    NavigationLink(value: ShellStep.app(.run(id: detail.runID))) {
                        Label("See the run", systemImage: "list.bullet.rectangle").frame(minHeight: 44)
                    }
                }
            }
            if review.sending == nil, detail.summary.state != .pending {
                NextInboxItem(inbox: inbox, id: InboxItem.interaction(detail.summary).id, now: now)
            }
            Section {
                TechnicalDetails(rows: [
                    ("Request ID", detail.id),
                    ("Code", detail.summary.code),
                    ("Action hash", detail.summary.actionHash),
                    ("Agent", detail.summary.agentID),
                    ("Requested by", detail.requesterUserID),
                    ("Run", detail.runID),
                    ("Trace", detail.summary.traceID),
                    ("Closed because", detail.closedReason),
                ])
            }
        }
        .navigationTitle("Agent request")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct InteractionSummary: View {
    let interaction: InteractionCase
    let now: Date
    @Environment(\.theme) private var theme

    var body: some View {
        let state = hasRunOut ? InteractionState.expired : interaction.state
        Section {
            heading
                .font(.headline)
                .foregroundStyle(theme.ink)
                .accessibilityAddTraits(.isHeader)
            if !interaction.actionSummary.isEmpty {
                Text(verbatim: interaction.actionSummary)
                    .foregroundStyle(theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            Label {
                Text(state.label)
            } icon: {
                Image(systemName: state.systemImage)
            }
            if state == .pending, let deadline = interaction.deadline.date {
                Text("Expires \(deadline, format: .relative(presentation: .named))")
                    .font(.callout)
                    .foregroundStyle(theme.inkSecondary)
            }
            if let risk = riskText(interaction.risk.rawValue) {
                Label { risk } icon: { Image(systemName: "gauge.with.dots.needle.33percent") }
            }
        }
    }

    private var hasRunOut: Bool {
        guard interaction.state == .pending, let deadline = interaction.deadline.date else { return false }
        return deadline <= now
    }

    private var heading: Text {
        interaction.agentName.isEmpty ? Text("An agent is asking") : Text("\(interaction.agentName) is asking")
    }
}

private struct InteractionFacts: View {
    let interaction: InteractionCase

    var body: some View {
        if !interaction.actionFacts.isEmpty {
            Section("What it would do") {
                ForEach(interaction.actionFacts.indices, id: \.self) { index in
                    fact(interaction.actionFacts[index])
                }
            }
        }
    }

    private func fact(_ fact: InteractionCase.Fact) -> some View {
        FactRow(verbatim: fact.label, fact.withheld ? Text("Not shown here") : Text(verbatim: fact.value))
    }
}

private struct InteractionOutcome: View {
    let detail: InteractionCaseDetail

    var body: some View {
        if !detail.response.isEmpty {
            if detail.summary.needsChoiceElsewhere {
                // A choice is answered with option ids, which are never shown.
                Section("Your answer") {
                    if let labels = detail.choice?.labels(of: detail.response) {
                        ForEach(Array(labels.enumerated()), id: \.offset) { Text(verbatim: $0.element) }
                    } else {
                        Text("An option was chosen.")
                    }
                }
            } else {
                Section("Your answer") { Text(verbatim: detail.response).textSelection(.enabled) }
            }
        }
        if let text = commandOutcome {
            Section("Command") { ExplanationRow(text: text) }
        }
        if !detail.executionResult.isEmpty {
            Section("Result") { Text(verbatim: detail.executionResult).textSelection(.enabled) }
        }
    }
}

extension InteractionOutcome {
    /// Whether the approved command ran. A code new to this app says nothing.
    private var commandOutcome: LocalizedStringResource? {
        switch detail.summary.commandExecution?.outcome {
        case "completed": return "The command ran and finished."
        case "failed": return "The command ran but failed."
        case "retry_redeemed": return "The command started. Its result isn't known yet."
        default: return nil
        }
    }
}

private struct ChoiceRow: View {
    let option: InteractionChoice.Option
    let multi: Bool
    let isPicked: Bool
    let pick: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        Button(action: pick) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: symbol)
                    .foregroundStyle(isPicked ? theme.accent : theme.inkSecondary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: option.label).foregroundStyle(theme.ink)
                    if !option.description.isEmpty {
                        Text(verbatim: option.description).font(.callout).foregroundStyle(theme.inkSecondary)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .frame(minHeight: theme.minimumTouchTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isPicked ? .isSelected : [])
    }

    private var symbol: String {
        if multi { return isPicked ? "checkmark.square.fill" : "square" }
        return isPicked ? "largecircle.fill.circle" : "circle"
    }
}

private struct InteractionActions: View {
    let review: InteractionReview
    let detail: InteractionCaseDetail
    let now: Date

    private var interaction: InteractionCase { detail.summary }

    private enum Confirmation {
        case approve, deny, respond
    }

    @State private var confirmation: Confirmation?
    @State private var response = ""
    @State private var picked: Set<String> = []

    var body: some View {
        let decisions = detail.decisions(at: now)
        if interaction.state == .pending {
            if !interaction.canDecide {
                Section { ExplanationRow(text: "Someone else decides this. You can follow it here.") }
            } else if detail.needsChoiceElsewhere {
                Section {
                    ExplanationRow(text: "This question has set options, and they can't be shown here. Pick one in the chat where the agent asked.")
                }
            }
            if decisions.contains(.respond) {
                if let choice = detail.answerableChoice { options(choice) } else { respond }
            }
            if offersApproval || decisions.contains(.deny) {
                // Together, so neither answer is further away than the other.
                Section {
                    if offersApproval { approve }
                    if decisions.contains(.deny) { deny }
                } footer: {
                    if offersApproval, !interaction.isFullyShown {
                        Text("Part of this request can't be shown here, so it can't be approved here. You can still deny it.").footerNote()
                    }
                }
            }
            if decisions.contains(.askMore) { askMore }
        }
    }

    private var offersApproval: Bool {
        interaction.kind == .approval && detail.answerableChoice == nil && !detail.decisions(at: now).isEmpty
    }

    private var approve: some View {
        DecisionButton(title: "Approve", isEnabled: review.mayAnswer(.approve, at: now)) { confirmation = .approve }
            .filledButton()
            .listRowSeparator(.hidden)
            .alert("Approve exactly this?", isPresented: isConfirming(.approve)) {
                Button("Approve") { Task { await review.decide(.approve) } }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The agent goes ahead with what is shown.")
            }
    }

    private var deny: some View {
        DecisionButton(title: "Deny…", isEnabled: review.mayAnswer(.deny, at: now), role: .destructive) {
            confirmation = .deny
        }
        .alert("Deny this request?", isPresented: isConfirming(.deny)) {
            Button("Deny", role: .destructive) { Task { await review.decide(.deny) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The agent won't do it and is told you said no.")
        }
    }

    private var respond: some View {
        Section {
            TextField("Write what the agent should know", text: $response, axis: .vertical)
                .lineLimit(3...10)
            DecisionButton(title: "Send answer", isEnabled: answer.map { review.mayAnswer($0, at: now) } ?? false) {
                confirmation = .respond
            }
            .alert("Send this answer?", isPresented: isConfirming(.respond)) {
                Button("Send") { sendResponse() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The agent continues with it. You can't edit it after it is sent.")
            }
        } header: {
            Text("Your answer")
        } footer: {
            if response.utf16.count > InteractionAnswer.maxResponseLength {
                Text("Keep it under \(InteractionAnswer.maxResponseLength) characters.").footerNote()
            }
        }
    }

    private func options(_ choice: InteractionChoice) -> some View {
        Section {
            if !choice.body.isEmpty {
                Text(verbatim: choice.body).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(choice.options) { option in
                ChoiceRow(option: option, multi: choice.multi, isPicked: picked.contains(option.id)) {
                    if !choice.multi {
                        picked = [option.id]
                    } else if picked.remove(option.id) == nil {
                        picked.insert(option.id)
                    }
                }
                .disabled(review.sending != nil)
            }
            DecisionButton(
                title: "Send answer",
                isEnabled: choice.response(for: picked).map { review.mayAnswer(.respond($0), at: now) } ?? false
            ) {
                confirmation = .respond
            }
            .alert("Send this answer?", isPresented: isConfirming(.respond)) {
                Button("Send") {
                    guard let answer = choice.response(for: picked) else { return }
                    Task { await review.decide(.respond(answer)) }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(verbatim: choice.options.filter { picked.contains($0.id) }.map(\.label).joined(separator: ", "))
            }
        } header: {
            if choice.title.isEmpty { Text("Your answer") } else { Text(verbatim: choice.title) }
        } footer: {
            Text(choice.multi ? "Choose one or more options." : "Choose one option.").footerNote()
        }
    }

    private var askMore: some View {
        Section {
            DecisionButton(title: "Ask for more details", isEnabled: review.mayAnswer(.askMore, at: now)) {
                Task { await review.decide(.askMore) }
            }
        } footer: {
            Text("The agent explains more first. The request stays open.").footerNote()
        }
    }

    private var answer: InteractionAnswer? {
        DecisionText.prepared(response, limit: InteractionAnswer.maxResponseLength).map { .respond($0) }
    }

    private func sendResponse() {
        guard let answer else { return }
        Task { await review.decide(answer) }
    }

    private func isConfirming(_ kind: Confirmation) -> Binding<Bool> {
        Binding(get: { confirmation == kind }, set: { if !$0, confirmation == kind { confirmation = nil } })
    }
}
