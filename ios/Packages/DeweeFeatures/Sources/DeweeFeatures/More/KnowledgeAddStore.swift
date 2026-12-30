import DeweeAuth
import DeweeCore
import DeweeNetworking
import Foundation
import Observation

/// Adding a text document to Knowledge. What the person typed is kept here while the workspace is
/// open, whatever happens to the screen.
///
/// Each document a person sends gets one idempotency key, kept for as long as the same document is
/// tried again: an unclear answer is retried with it, so nothing is added twice.
@MainActor
@Observable
public final class KnowledgeAddStore: WorkspaceStore {
    public enum Refusal: Equatable, Sendable {
        /// Only owners and admins add a shared document.
        case sharedNeedsAdmin
        case denied
        /// The chosen agent is not available any more.
        case agentGone
        /// This server does not take documents now.
        case unavailable
        case signInAgain
        case invalid
        case rateLimited
        case other
    }

    public enum Phase: Equatable, Sendable {
        case editing
        case sending
        /// Nobody can say whether it was added. Adding the same again repeats the same request.
        case unclear(requestID: String?)
        /// The server did not take it; nothing was added.
        case refused(Refusal, requestID: String?)
        case added(title: String)
    }

    public var title = ""
    public var content = ""
    public var scope: KnowledgeCreateScope = .personal
    /// The agent the person picked; nil follows the main agent.
    public var pickedAgentID: String?

    public private(set) var phase: Phase = .editing
    /// Goes up each time the server confirms a document, so lists are read again.
    public private(set) var addedCount = 0
    public let agents: LiveRead<AgentList>

    private var context: WorkspaceContext
    private let makeKey: @Sendable () -> String
    @ObservationIgnored private var sent: (draft: KnowledgeDocumentDraft, key: String)?
    @ObservationIgnored private var isClosed = false

    public init(_ context: WorkspaceContext, makeKey: @escaping @Sendable () -> String = { IdempotencyKey.make() }) {
        self.context = context
        self.makeKey = makeKey
        agents = .agents(in: context)
    }

    /// A shared document is offered to owners and admins only. The server checks again.
    public var mayShare: Bool { context.role.mayManageWorkspace }

    /// The agent a personal document belongs to: the picked one, else the main one, else the only one.
    public var agentID: String {
        let list = agents.value?.agents.items ?? []
        if let pickedAgentID, list.contains(where: { $0.id == pickedAgentID }) { return pickedAgentID }
        let main = list.first { $0.isSuper || $0.key == agents.value?.superAgentKey }
        return (main ?? (list.count == 1 ? list.first : nil))?.id ?? ""
    }

    public var draft: KnowledgeDocumentDraft {
        KnowledgeDocumentDraft(
            agentID: agentID, title: title, content: content, scope: mayShare ? scope : .personal)
    }

    public var canAdd: Bool {
        phase != .sending && context.capabilities.documentCreate.isUsable && draft.isSendable
    }

    /// Back to the form after a document was added or refused.
    public func edit() {
        switch phase {
        case .added, .refused: phase = .editing
        case .editing, .sending, .unclear: break
        }
    }

    public func add() async {
        guard canAdd else { return }
        let draft = draft
        let key = sent.flatMap { $0.draft == draft ? $0.key : nil } ?? makeKey()
        sent = (draft, key)
        phase = .sending
        do {
            let document = try await context.whileCurrent {
                try await $0.relay.createKnowledgeDocument(
                    workspaceID: $0.workspaceID, draft, idempotencyKey: key, tokens: $0.tokens)
            }
            guard !isClosed, let document else { return }
            sent = nil
            title = ""
            content = ""
            scope = .personal
            addedCount += 1
            let name = document.title.plainLine
            phase = .added(title: name.isEmpty ? draft.title : name)
        } catch {
            guard !isClosed else { return }
            let failure = LoadFailure(error)
            // Without a usable sign-in the request never left. A conflict can be the first try still running.
            let refused = error is AuthError
                || ((error as? RelayFailure)?.relayError.writeCertainlyRefused == true && failure.code != "response_conflict")
            phase = refused
                ? .refused(Self.refusal(failure, scope: draft.scope), requestID: failure.requestID)
                : .unclear(requestID: failure.requestID)
        }
    }

    private static func refusal(_ failure: LoadFailure, scope: KnowledgeCreateScope) -> Refusal {
        switch failure.code {
        case "scope_required": return .signInAgain
        case "forbidden": return scope == .shared ? .sharedNeedsAdmin : .denied
        case "not_found": return .agentGone
        default: break
        }
        switch failure.kind {
        case .signedOut: return .signInAgain
        case .denied, .notMember: return .denied
        case .unsupported, .notFound: return .unavailable
        case .invalid: return .invalid
        case .rateLimited: return .rateLimited
        case .conflict, .unavailable, .offline, .unknown: return .other
        }
    }

    public func adopt(_ context: WorkspaceContext) -> Bool {
        self.context = context
        return true
    }

    /// Nothing typed is lost: only a list of agents already on screen is read again.
    public func refresh() async {
        if agents.value != nil || agents.failure != nil { await agents.refresh() }
    }

    public func close() {
        isClosed = true
        sent = nil
        title = ""
        content = ""
        pickedAgentID = nil
        phase = .editing
    }
}
