import Foundation

/// `GET /api/client/v1/meta`: the public server check shown before anyone signs in.
///
/// Hand-written against the published `Meta` schema (contract 2026-12-15, pinned in
/// `contracts/manifest.json`). Unknown fields are ignored; a missing or non-boolean `supports` entry
/// reads as unsupported, never as on. Mobile sign-in is not advertised here: the server decides it
/// at the authorize step.
public struct RelayMeta: Decodable, Equatable, Sendable {
    public struct SignIn: Decodable, Equatable, Sendable {
        public let authorizePath: String

        enum CodingKeys: String, CodingKey {
            case authorizePath = "authorize_path"
        }

        public init(authorizePath: String) {
            self.authorizePath = authorizePath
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
}
