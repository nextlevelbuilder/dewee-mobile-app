import DeweeCore
import DeweeFeatures
import DeweeNetworking
import SwiftUI

/// Where one change of an agent stands, with the next step. Nothing is called done before the
/// server said so.
struct AgentChangeRows: View {
    let store: AgentChangeStore
    let target: AgentChangeTarget
    let open: OpenWorkspace
    @Environment(\.theme) private var theme

    var body: some View {
        if let entry = store.entry(target) {
            Section {
                rows(entry.stage)
            } header: {
                Text(verbatim: heading(entry.change))
            }
        }
    }

    @ViewBuilder private func rows(_ stage: AgentChangeStore.Stage) -> some View {
        switch stage {
        case .sending:
            ProgressView(agentText("Sending…")).frame(maxWidth: .infinity, minHeight: 44)
        case .waiting(let approval):
            waiting(approval)
        case .unclear(let requestID):
            NoteRow(
                title: agentText("Not confirmed"),
                message: agentText("Dewee didn't confirm this, so it may or may not have happened. Try again sends the same request, not a second one."),
                systemImage: "questionmark.circle")
            button(agentText("Try again")) { await store.retry(target) }
            button(agentText("Dismiss")) { store.dismiss(target) }
            if let requestID { TechnicalDetails(requestID: requestID) }
        case .refused(let kind, _, let requestID):
            NoteRow(title: agentText("Nothing was changed"), message: reason(kind), systemImage: "exclamationmark.triangle")
            button(agentText("Dismiss")) { store.dismiss(target) }
            if let requestID { TechnicalDetails(requestID: requestID) }
        case .declined(let state):
            NoteRow(
                title: agentText("Nothing was changed"),
                message: state == .expired
                    ? agentText("The approval ran out of time. You can send the change again.")
                    : agentText("The request wasn't approved."),
                systemImage: "xmark.circle")
            button(agentText("Dismiss")) { store.dismiss(target) }
        case .done:
            NoteRow(title: agentText("Done"), systemImage: "checkmark.circle")
            button(agentText("Dismiss")) { store.dismiss(target) }
        }
    }

    @ViewBuilder private func waiting(_ approval: AgentChangeApproval) -> some View {
        NoteRow(title: agentText("Waiting for approval"), message: waitingMessage(approval), systemImage: "hourglass")
            // Coming back from the decision looks the approval up again.
            .task(id: approval.approvalID) { await store.check(target) }
        if let deadline = approval.deadline {
            Text(verbatim: agentText("Decide before \(MoreFormat.dateTime(deadline))."))
                .font(.footnote)
                .foregroundStyle(theme.inkSecondary)
        }
        if let caseID = approval.caseID, open.context.capabilities.state(of: .work).isUsable {
            NavigationLink(value: ShellStep.work(.interaction(id: caseID))) {
                Text(verbatim: agentText("Review and decide")).frame(minHeight: theme.minimumTouchTarget)
            }
            button(agentText("Check again")) { await store.check(target) }
        } else {
            Text(verbatim: agentText("Approve it in Dewee on the web, then finish it here."))
                .font(.footnote)
                .foregroundStyle(theme.inkSecondary)
            button(agentText("It was approved — finish")) { await store.finish(target) }
        }
        button(agentText("Stop waiting")) { store.dismiss(target) }
    }

    private func waitingMessage(_ approval: AgentChangeApproval) -> String {
        if approval.denyOnly {
            return agentText("This change couldn't be shown whole, so it can only be denied. Stop waiting and send shorter, plain values.")
        }
        if approval.selfDecided {
            return agentText("A person has to approve this, and you are the one who can. It happens after you approve it.")
        }
        return agentText("A person has to approve this. It happens after it is approved and you come back here.")
    }

    private func heading(_ change: AgentChange) -> String {
        switch change {
        case .create(let draft): agentText("New agent: \(draft.name.plainLine)")
        case .tools: agentText("Change of tools")
        case .oversight: agentText("Change of human oversight")
        }
    }

    private func reason(_ kind: RelayErrorKind) -> String {
        switch kind {
        case .offline: agentText("Dewee can't reach the server. Check your connection and try again.")
        case .signedOut: agentText("Sign in again, then try once more.")
        case .denied, .notMember: agentText("The server doesn't allow this for your account in this workspace.")
        case .conflict: agentText("It was changed meanwhile, or settings already exist. Look again before you send it.")
        case .rateLimited: agentText("Too many requests. Wait a moment, then try again.")
        case .notFound, .unsupported: agentText("This server no longer offers this, or it was removed.")
        case .invalid: agentText("The server didn't accept these values.")
        case .unavailable, .unknown: agentText("The server couldn't do it right now. Try again in a moment.")
        }
    }

    private func button(_ title: String, _ action: @escaping @MainActor () async -> Void) -> some View {
        Button {
            Task { await action() }
        } label: {
            Text(verbatim: title).frame(maxWidth: .infinity, minHeight: theme.minimumTouchTarget, alignment: .leading)
        }
    }
}
