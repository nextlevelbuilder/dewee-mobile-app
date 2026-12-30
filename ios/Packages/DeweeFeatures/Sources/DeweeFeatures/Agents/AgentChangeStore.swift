import DeweeAuth
import DeweeCore
import DeweeNetworking
import Foundation
import Observation

/// One change of an agent that a person asked for.
public enum AgentChange: Equatable, Sendable {
    case create(AgentDraft)
    case tools(agent: String, ToolPolicyEdit, expectedVersion: String)
    /// `expectedHash` "" means "only when nothing is set yet"; nil replaces whatever there is.
    case oversight(agent: String, OversightChange, expectedHash: String?)

    /// What it changes: one change at a time per target.
    public var target: AgentChangeTarget {
        switch self {
        case .create: return .newAgent
        case .tools(let agent, _, _): return .tools(agent: agent)
        case .oversight(let agent, _, _): return .oversight(agent: agent)
        }
    }
}

public enum AgentChangeTarget: Hashable, Sendable {
    case newAgent
    case tools(agent: String)
    case oversight(agent: String)
}

/// The changes of agents under way in one workspace.
///
/// A change can wait for approval. It is kept here, with its key, until the approval is decided, and
/// is then sent again exactly as before with the approval's id. An unclear answer is retried with the
/// same key. Nothing is reported as done before the server says so.
@MainActor
@Observable
public final class AgentChangeStore: WorkspaceStore {
    public enum Stage: Equatable, Sendable {
        case sending
        /// A person has to approve it first.
        case waiting(AgentChangeApproval)
        /// Nobody can say whether it happened. "Try again" repeats the same request.
        case unclear(requestID: String?)
        /// The server did not take it; nothing changed.
        case refused(RelayErrorKind, code: String?, requestID: String?)
        /// The approval was denied, or ran out. Nothing changed.
        case declined(InteractionState)
        case done
    }

    public struct Entry: Equatable, Sendable {
        public let change: AgentChange
        public fileprivate(set) var stage: Stage
        fileprivate let key: String
        fileprivate var approval: AgentChangeApproval?
    }

    public private(set) var entries: [AgentChangeTarget: Entry] = [:]
    /// The oversight hashes the server returned, by agent, for the next change of the same one.
    public private(set) var oversightHashes: [String: String] = [:]
    /// Goes up each time the server confirms a change, so lists can be read again.
    public private(set) var doneCount = 0

    private let context: WorkspaceContext
    private let makeKey: @Sendable () -> String
    @ObservationIgnored private var isClosed = false

    public init(_ context: WorkspaceContext, makeKey: @escaping @Sendable () -> String = { IdempotencyKey.make() }) {
        self.context = context
        self.makeKey = makeKey
    }

    /// Whether to offer changing agents. The server checks again.
    public var mayChange: Bool {
        context.role.mayManageWorkspace && context.capabilities.state(of: .agents).isUsable
    }

    public func entry(_ target: AgentChangeTarget) -> Entry? { entries[target] }

    public func close() {
        isClosed = true
        entries = [:]
        oversightHashes = [:]
    }

    /// Looks up every change that waits for approval, and finishes those that were approved.
    public func refresh() async {
        for target in entries.keys { await check(target) }
    }

    /// A new change, with a new key. Nothing happens while one of the same target is being sent or waits.
    public func submit(_ change: AgentChange) async {
        guard mayChange, !isPending(change.target) else { return }
        entries[change.target] = Entry(change: change, stage: .sending, key: makeKey())
        await send(change.target, isRetry: false)
    }

    /// Repeats a request whose outcome was unclear, with its key.
    public func retry(_ target: AgentChangeTarget) async {
        guard case .unclear = entries[target]?.stage else { return }
        entries[target]?.stage = .sending
        await send(target, isRetry: true)
    }

    /// Reads the approval's case: approved is sent again, denied or expired ends the change.
    public func check(_ target: AgentChangeTarget) async {
        guard case .waiting(let approval) = entries[target]?.stage, let caseID = approval.caseID else { return }
        let detail = try? await context.whileCurrent {
            try await $0.relay.interaction(workspaceID: $0.workspaceID, caseID: caseID, tokens: $0.tokens)
        }
        // Read again: another call may have moved this change meanwhile.
        guard !isClosed, let detail, case .waiting = entries[target]?.stage else { return }
        switch detail.summary.state {
        case .approved, .executing, .completed: await finish(target)
        case .denied, .expired, .cancelled, .revoked, .failed: entries[target]?.stage = .declined(detail.summary.state)
        case .pending, .responded, .unknown: break
        }
    }

    /// Sends an approved change again. While it is still undecided the server keeps it waiting.
    public func finish(_ target: AgentChangeTarget) async {
        guard case .waiting = entries[target]?.stage else { return }
        entries[target]?.stage = .sending
        await send(target, isRetry: false)
    }

    /// Takes a settled or waiting change off the screen. A waiting request stays in the inbox.
    public func dismiss(_ target: AgentChangeTarget) {
        if entries[target]?.stage != .sending { entries[target] = nil }
    }

    private func isPending(_ target: AgentChangeTarget) -> Bool {
        switch entries[target]?.stage {
        case .sending, .waiting: return true
        default: return false
        }
    }

    private func send(_ target: AgentChangeTarget, isRetry: Bool) async {
        guard let entry = entries[target] else { return }
        let key = entry.key
        let approvalID = entry.approval?.approvalID
        let change = entry.change
        do {
            let answer = try await context.whileCurrent { context in
                switch change {
                case .create(let draft):
                    try await context.relay.createAgent(
                        workspaceID: context.workspaceID, draft, approvalID: approvalID, idempotencyKey: key,
                        tokens: context.tokens)
                case .tools(let agent, let edit, let version):
                    try await context.relay.changeAgentTools(
                        workspaceID: context.workspaceID, agent: agent, edit, expectedVersion: version,
                        approvalID: approvalID, idempotencyKey: key, tokens: context.tokens)
                case .oversight(let agent, let oversight, let hash):
                    try await context.relay.changeAgentOversight(
                        workspaceID: context.workspaceID, agent: agent, oversight, expectedHash: hash,
                        approvalID: approvalID, idempotencyKey: key, tokens: context.tokens)
                }
            }
            guard !isClosed, let answer else { return }
            switch answer {
            case .waiting(let approval):
                entries[target]?.approval = approval
                entries[target]?.stage = .waiting(approval)
            case .done(let hash):
                if case .oversight(let agent, _, _) = change { oversightHashes[agent] = hash }
                entries[target]?.stage = .done
                doneCount += 1
            }
        } catch {
            guard !isClosed else { return }
            let failure = LoadFailure(error)
            // Without a usable sign-in the request never left.
            let refused = error is AuthError || (error as? RelayFailure)?.relayError.writeCertainlyRefused == true
            // A conflict on a repeat can be the first attempt still running.
            if refused, !(isRetry && failure.code == "response_conflict") {
                entries[target]?.stage = .refused(failure.kind, code: failure.code, requestID: failure.requestID)
            } else {
                entries[target]?.stage = .unclear(requestID: failure.requestID)
            }
        }
    }

    /// What a change of `edit` would do to an agent. It changes nothing on the server.
    public func preview(agent: String, _ edit: ToolPolicyEdit) async throws -> ToolPolicyPreview? {
        let key = makeKey()
        do {
            return try await context.whileCurrent {
                try await $0.relay.previewAgentTools(
                    workspaceID: $0.workspaceID, agent: agent, edit, idempotencyKey: key, tokens: $0.tokens)
            }
        } catch {
            throw LoadFailure(error)
        }
    }
}
