import Foundation

/// `GET /api/client/v1/meta`: the public server check shown before anyone signs in.
///
/// Hand-written until the relay publishes its schema (dewee#4257). Unknown fields are ignored; a
/// missing or non-boolean `supports` entry reads as unsupported, never as on.
public struct RelayMeta: Decodable, Equatable, Sendable {
    public struct SignIn: Decodable, Equatable, Sendable {
        public let authorizePath: String
        /// Proposed, not shipped: OAuth client ids of the native mobile apps this server accepts.
        /// Absent on every server today (dewee#4256), which means mobile sign-in is unavailable.
        public let mobileClients: [String]

        enum CodingKeys: String, CodingKey {
            case authorizePath = "authorize_path"
            case mobileClients = "mobile_clients"
        }

        public init(authorizePath: String, mobileClients: [String] = []) {
            self.authorizePath = authorizePath
            self.mobileClients = mobileClients
        }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            authorizePath = try container.decode(String.self, forKey: .authorizePath)
            mobileClients = (try? container.decodeIfPresent([String].self, forKey: .mobileClients)) ?? []
        }
    }

    public struct Supports: Decodable, Equatable, Sendable {
        public let sessionRunStatus: Bool
        public let runsContinueAfterDisconnect: Bool
        public let chatAttachments: Bool

        public static let none = Supports(sessionRunStatus: false, runsContinueAfterDisconnect: false, chatAttachments: false)

        enum CodingKeys: String, CodingKey {
            case sessionRunStatus = "session_run_status"
            case runsContinueAfterDisconnect = "runs_continue_after_disconnect"
            case chatAttachments = "chat_attachments"
        }

        public init(sessionRunStatus: Bool, runsContinueAfterDisconnect: Bool, chatAttachments: Bool) {
            self.sessionRunStatus = sessionRunStatus
            self.runsContinueAfterDisconnect = runsContinueAfterDisconnect
            self.chatAttachments = chatAttachments
        }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            // Only an explicit `true` counts; anything else is "unsupported".
            func flag(_ key: CodingKeys) -> Bool { (try? container.decodeIfPresent(Bool.self, forKey: key)) == true }
            sessionRunStatus = flag(.sessionRunStatus)
            runsContinueAfterDisconnect = flag(.runsContinueAfterDisconnect)
            chatAttachments = flag(.chatAttachments)
        }
    }

    public let contractVersion: String
    public let signIn: SignIn
    public let supports: Supports
    /// Origin every console link is pinned to; `nil` when unset or not https.
    public let consoleOrigin: URL?

    enum CodingKeys: String, CodingKey {
        case contractVersion = "contract_version"
        case signIn = "sign_in"
        case supports
        case consoleOrigin = "console_origin"
    }

    public init(contractVersion: String, signIn: SignIn, supports: Supports, consoleOrigin: URL?) {
        self.contractVersion = contractVersion
        self.signIn = signIn
        self.supports = supports
        self.consoleOrigin = consoleOrigin
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        contractVersion = try container.decode(String.self, forKey: .contractVersion)
        signIn = try container.decode(SignIn.self, forKey: .signIn)
        supports = (try? container.decodeIfPresent(Supports.self, forKey: .supports)) ?? .none
        let origin = try? container.decodeIfPresent(String.self, forKey: .consoleOrigin)
        consoleOrigin = origin.flatMap(URL.init(string:)).flatMap { url in
            url.scheme == "https" && url.host?.isEmpty == false ? url : nil
        }
    }

    /// True only when the server positively lists `clientID` as an accepted mobile client.
    /// An empty `clientID` (no client registered in the build) is never available.
    public func advertisesMobileSignIn(clientID: String) -> Bool {
        !clientID.isEmpty && signIn.mobileClients.contains(clientID)
    }
}
