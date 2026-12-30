import DeweeAuth
import DeweeCore
import DeweeNetworking
import Foundation
import Observation

/// One connector, and the way to sign it in again on a page of the console.
@MainActor
@Observable
public final class ConnectorStore {
    public let connectorID: String
    public let read: LiveRead<Connector>
    public private(set) var isStarting = false
    public private(set) var problem: LoadFailure?

    private let context: WorkspaceContext
    private let consoleOrigin: URL?
    private let makeKey: @Sendable () -> String
    /// Kept while the outcome of a request is unknown, so asking again repeats it.
    @ObservationIgnored private var unsettledKey: String?

    public init(
        _ context: WorkspaceContext, connectorID: String, consoleOrigin: URL?,
        makeKey: @escaping @Sendable () -> String = { IdempotencyKey.make() }
    ) {
        self.context = context
        self.connectorID = connectorID
        self.consoleOrigin = consoleOrigin
        self.makeKey = makeKey
        read = LiveRead(context) {
            try await $0.relay.connector(workspaceID: $0.workspaceID, connectorID: connectorID, tokens: $0.tokens)
        }
    }

    /// Whether to offer signing in again. The server checks again.
    public func mayReconnect(_ connector: Connector) -> Bool {
        connector.needsReconnect && context.role.mayManageWorkspace && consoleOrigin != nil
    }

    /// The console page to open, or nil with `problem` set.
    public func reconnect() async -> URL? {
        guard !isStarting, let connector = read.value, mayReconnect(connector) else { return nil }
        isStarting = true
        problem = nil
        defer { isStarting = false }
        let key = unsettledKey ?? makeKey()
        let id = connectorID
        do {
            let answer = try await context.whileCurrent {
                try await $0.relay.reconnectConnector(
                    workspaceID: $0.workspaceID, connectorID: id, idempotencyKey: key, tokens: $0.tokens)
            }
            unsettledKey = nil
            guard let answer else { return nil }
            guard let url = HandoffLink.console(answer.handoffURL, pinnedTo: consoleOrigin) else {
                problem = LoadFailure(kind: .unknown)
                return nil
            }
            return url
        } catch {
            let refused = error is AuthError || (error as? RelayFailure)?.relayError.writeCertainlyRefused == true
            unsettledKey = refused ? nil : key
            problem = LoadFailure(error)
            return nil
        }
    }
}
