import DeweeAuth
import DeweeCore
import DeweeNetworking
import Foundation
import Observation

/// The person's answer to "may the agent read what I type?", per workspace. The app keeps it; chat
/// only asks before anything leaves the device and records a yes.
@MainActor
public protocol ChatAIConsent: AnyObject {
    func isAllowed(workspaceID: String) -> Bool
    func setAllowed(_ allowed: Bool, workspaceID: String)
}

/// What the chats of one open workspace share.
@MainActor
@Observable
final class ChatServices {
    /// What this server offers beside plain chat. Nothing until the server said so.
    var supports: RelayMeta.Supports = .none
    /// Where console links lead, once the server named it.
    var consoleOrigin: URL?
    /// Whether this sign-in may answer setup cards here.
    var actions: CapabilityState = .unsupported
    /// Whether files the person attached can be downloaded again.
    var ownAttachments: CapabilityState = .unsupported
    /// Chooses what is offered; the server checks again.
    var role: WorkspaceRole = .unknown

    let workspaceID: String
    let client: RelayClient
    let tokens: AccessTokenProviding
    let drafts: ChatDraftStore
    let consent: any ChatAIConsent
    @ObservationIgnored let now: @Sendable () -> Date
    @ObservationIgnored let sleep: @Sendable (TimeInterval) async throws -> Void

    init(
        workspaceID: String, client: RelayClient, tokens: AccessTokenProviding, drafts: ChatDraftStore,
        consent: any ChatAIConsent, now: @escaping @Sendable () -> Date,
        sleep: @escaping @Sendable (TimeInterval) async throws -> Void
    ) {
        self.workspaceID = workspaceID
        self.client = client
        self.tokens = tokens
        self.drafts = drafts
        self.consent = consent
        self.now = now
        self.sleep = sleep
    }
}
