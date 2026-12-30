import DeweeCore
import DeweeNetworking
import Foundation

/// What the Action Inbox asks of the relay.
public protocol InboxRelay: Sendable {
    func approvals(
        workspaceID: String, scope: ApprovalScope, status: ApprovalStatus?, limit: Int?, offset: Int?,
        tokens: AccessTokenProviding
    ) async throws -> ApprovalList
    func approval(
        workspaceID: String, approvalID: String, scope: ApprovalScope, tokens: AccessTokenProviding
    ) async throws -> Approval
    func approve(
        workspaceID: String, approvalID: String, commandHash: String?, reason: String?, confirmUnknownOutcome: Bool,
        idempotencyKey: String, tokens: AccessTokenProviding
    ) async throws -> Approval
    func deny(
        workspaceID: String, approvalID: String, commandHash: String?, reason: String, idempotencyKey: String,
        tokens: AccessTokenProviding
    ) async throws -> Approval
    func interactions(
        workspaceID: String, state: InteractionState?, kind: InteractionKind?, limit: Int?, cursor: String?,
        tokens: AccessTokenProviding
    ) async throws -> InteractionCaseList
    func interaction(
        workspaceID: String, caseID: String, tokens: AccessTokenProviding
    ) async throws -> InteractionCaseDetail
    func resolveInteraction(
        workspaceID: String, caseID: String, decision: InteractionDecision, expectedActionHash: String,
        response: String?, idempotencyKey: String, tokens: AccessTokenProviding
    ) async throws -> InteractionCaseDetail
}

/// What the task screens ask of the relay.
public protocol TasksRelay: Sendable {
    func tasks(
        workspaceID: String, mineOnly: Bool, status: WorkTaskStatus?, limit: Int?, offset: Int?,
        tokens: AccessTokenProviding
    ) async throws -> WorkTaskList
    func task(workspaceID: String, taskID: String, tokens: AccessTokenProviding) async throws -> WorkTask
    func stopTask(
        workspaceID: String, taskID: String, idempotencyKey: String, tokens: AccessTokenProviding
    ) async throws -> WorkTask
    func runTimeline(
        workspaceID: String, runID: String, limit: Int?, offset: Int?, tokens: AccessTokenProviding
    ) async throws -> RunTimeline
    func teams(workspaceID: String, limit: Int?, offset: Int?, tokens: AccessTokenProviding) async throws -> TeamList
    func teamTasks(
        workspaceID: String, teamID: String, filter: TeamTaskFilter?, limit: Int?, offset: Int?,
        tokens: AccessTokenProviding
    ) async throws -> TeamTaskList
    func teamTask(
        workspaceID: String, teamID: String, taskID: String, tokens: AccessTokenProviding
    ) async throws -> TeamTask
    func approveTeamTask(
        workspaceID: String, teamID: String, taskID: String, idempotencyKey: String, tokens: AccessTokenProviding
    ) async throws -> TeamTask
    func rejectTeamTask(
        workspaceID: String, teamID: String, taskID: String, reason: String?, idempotencyKey: String,
        tokens: AccessTokenProviding
    ) async throws -> TeamTask
}

/// What opening a workspace asks of the relay: who is signed in, where they belong, what is offered.
public protocol ShellRelay: Sendable {
    func me(tokens: AccessTokenProviding) async throws -> AccountIdentity
    func workspaces(tokens: AccessTokenProviding) async throws -> WorkspaceList
    func capabilities(workspaceID: String, tokens: AccessTokenProviding) async throws -> WorkspaceCapabilities
    func featureFlags(workspaceID: String, tokens: AccessTokenProviding) async throws -> WorkspaceFeatureFlagList
}

/// The relay as feature stores see it, so a store runs against `RelayClient` in the app and a
/// scripted relay in tests. A new feature adds its own small protocol here.
public typealias WorkspaceRelay = InboxRelay & TasksRelay & MoreRelay & DevBoxRelay & AgentsRelay & IntegrationsRelay
    & ActivityRelay & AutomationRelay & RoomsRelay

extension RelayClient: ShellRelay, InboxRelay, TasksRelay {}
