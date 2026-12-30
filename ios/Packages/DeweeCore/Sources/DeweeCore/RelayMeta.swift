import Foundation

/// `GET /api/client/v1/meta`: the public server check shown before anyone signs in.
///
/// Hand-written against the published `Meta` schema (contract 2026-12-16, pinned in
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
        /// Files an agent delivered can be opened.
        public let chatFiles: Bool
        public let workspaceSearch: Bool
        /// The session status answer passes on `last_run`, so a missing one is an unknown outcome.
        public let sessionLastRun: Bool
        /// Setup cards are served and the `actions` scope is known.
        public let setupActions: Bool
        /// DevBoxes can be read and the `devbox` scope is known.
        public let devbox: Bool
        /// Wake, sleep and stop are served and the `devbox_control` scope is known.
        public let devboxControl: Bool
        /// The relay knows the `collab` scope for desktop and web chat. It says nothing about this app.
        public let collab: Bool
        /// The relay accepts the `collab` scope from the mobile apps.
        public let collabMobile: Bool
        /// Pausing and resuming all background work is served.
        public let automationControls: Bool
        /// Adding a text document to Knowledge is served and the `knowledge_write` scope is known.
        public let knowledgeWrite: Bool
        /// Spend cap edits are served and the `usage_write` scope is known.
        public let usageWrite: Bool

        public static let none = Supports(sessionRunStatus: false, runsContinueAfterDisconnect: false, chatAttachments: false)

        enum CodingKeys: String, CodingKey {
            case sessionRunStatus = "session_run_status"
            case runsContinueAfterDisconnect = "runs_continue_after_disconnect"
            case chatAttachments = "chat_attachments"
            case chatFiles = "chat_files"
            case workspaceSearch = "workspace_search"
            case sessionLastRun = "session_last_run"
            case setupActions = "setup_actions"
            case devbox
            case devboxControl = "devbox_control"
            case collab
            case collabMobile = "collab_mobile"
            case automationControls = "automation_controls"
            case knowledgeWrite = "knowledge_write"
            case usageWrite = "usage_write"
        }

        public init(
            sessionRunStatus: Bool, runsContinueAfterDisconnect: Bool, chatAttachments: Bool,
            chatFiles: Bool = false, workspaceSearch: Bool = false, sessionLastRun: Bool = false,
            setupActions: Bool = false, devbox: Bool = false, devboxControl: Bool = false, collab: Bool = false,
            collabMobile: Bool = false, automationControls: Bool = false, knowledgeWrite: Bool = false,
            usageWrite: Bool = false
        ) {
            self.sessionRunStatus = sessionRunStatus
            self.runsContinueAfterDisconnect = runsContinueAfterDisconnect
            self.chatAttachments = chatAttachments
            self.chatFiles = chatFiles
            self.workspaceSearch = workspaceSearch
            self.sessionLastRun = sessionLastRun
            self.setupActions = setupActions
            self.devbox = devbox
            self.devboxControl = devboxControl
            self.collab = collab
            self.collabMobile = collabMobile
            self.automationControls = automationControls
            self.knowledgeWrite = knowledgeWrite
            self.usageWrite = usageWrite
        }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            // Only an explicit `true` counts; anything else is "unsupported".
            func flag(_ key: CodingKeys) -> Bool { (try? container.decodeIfPresent(Bool.self, forKey: key)) == true }
            sessionRunStatus = flag(.sessionRunStatus)
            runsContinueAfterDisconnect = flag(.runsContinueAfterDisconnect)
            chatAttachments = flag(.chatAttachments)
            chatFiles = flag(.chatFiles)
            workspaceSearch = flag(.workspaceSearch)
            sessionLastRun = flag(.sessionLastRun)
            setupActions = flag(.setupActions)
            devbox = flag(.devbox)
            devboxControl = flag(.devboxControl)
            collab = flag(.collab)
            collabMobile = flag(.collabMobile)
            automationControls = flag(.automationControls)
            knowledgeWrite = flag(.knowledgeWrite)
            usageWrite = flag(.usageWrite)
        }
    }

    public let contractVersion: String
    public let signIn: SignIn
    public let supports: Supports
    /// Origin every console link is pinned to; `nil` when unset or anything but a bare https origin.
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
        consoleOrigin = origin.flatMap(Self.bareHTTPSOrigin)
    }

    private static func bareHTTPSOrigin(_ text: String) -> URL? {
        guard let parts = URLComponents(string: text), parts.scheme == "https", parts.host?.isEmpty == false,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.path.isEmpty || parts.path == "/" else { return nil }
        return parts.url
    }
}
