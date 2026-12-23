import DeweeCore
import Foundation

/// The details support asks for, as plain lines a person reads before copying them.
///
/// It is built only from the values named here, so no token, email, name, message or workspace
/// name can get into it. The lines are not translated: support reads the same text in any language.
public struct DiagnosticsText: Equatable, Sendable {
    public var appVersion: String
    public var systemVersion: String
    public var deviceClass: String
    public var language: String
    /// Host only. A path or query of the server's address is never included.
    public var serverHost: String?
    public var serverStatus: String
    public var contractVersion: String?
    public var isSignedIn: Bool
    public var role: WorkspaceRole?
    public var capabilities: WorkspaceCapabilities?
    /// The request that failed last, when the screen knows one.
    public var lastRequestID: String?

    public init(
        appVersion: String, systemVersion: String, deviceClass: String, language: String, serverHost: String?,
        serverStatus: String, contractVersion: String?, isSignedIn: Bool, role: WorkspaceRole? = nil,
        capabilities: WorkspaceCapabilities? = nil, lastRequestID: String? = nil
    ) {
        self.appVersion = appVersion
        self.systemVersion = systemVersion
        self.deviceClass = deviceClass
        self.language = language
        self.serverHost = serverHost
        self.serverStatus = serverStatus
        self.contractVersion = contractVersion
        self.isSignedIn = isSignedIn
        self.role = role
        self.capabilities = capabilities
        self.lastRequestID = lastRequestID
    }

    public var text: String {
        var lines = [
            "App: Dewee iOS \(appVersion.plainLine)",
            "System: \(systemVersion.plainLine) (\(deviceClass.plainLine))",
            "Language: \(language.plainLine)",
        ]
        if let serverHost { lines.append("Server: \(serverHost.plainLine)") }
        lines.append("Server status: \(serverStatus.plainLine)")
        if let contractVersion { lines.append("Contract: \(contractVersion.plainLine)") }
        lines.append("Signed in: \(isSignedIn ? "yes" : "no")")
        if isSignedIn {
            if let role { lines.append("Role: \(role.rawValue)") }
            if let capabilities {
                let states = CapabilityGroup.allCases.map { "\($0.rawValue)=\(Self.word(capabilities.state(of: $0)))" }
                lines.append("Features: \(states.joined(separator: ", "))")
            }
        }
        if let lastRequestID, Self.isRequestID(lastRequestID) { lines.append("Last failed request: \(lastRequestID)") }
        return lines.joined(separator: "\n")
    }

    /// Request ids are short and opaque. Anything else a server puts there stays out.
    private static func isRequestID(_ text: String) -> Bool {
        (1...80).contains(text.utf8.count) && text.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
        }
    }

    private static func word(_ state: CapabilityState) -> String {
        switch state {
        case .on: return "on"
        case .off: return "off"
        case .forbidden: return "forbidden"
        case .scopeRequired: return "scope_required"
        case .unsupported: return "unsupported"
        case .unknown: return "unknown"
        }
    }
}
