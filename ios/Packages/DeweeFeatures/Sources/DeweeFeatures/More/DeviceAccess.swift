import DeweeCore
import Foundation

/// One access an agent was given on a paired device, read from a grant.
///
/// A grant whose kind this app knows must state everything that kind needs. One that does not is
/// not shown half-read: `init` fails and the screen says that something could not be shown.
public struct DeviceAccess: Equatable, Identifiable, Sendable {
    public struct Agent: Equatable, Sendable {
        public let id: String
        /// Nil when the server names none: the agent no longer exists.
        public let name: String?
    }

    public enum Resource: Equatable, Sendable {
        case wholeDesktop
        case app(String)
        /// A folder the person picked. The server never says which.
        case folder
        case other
    }

    public struct Desktop: Equatable, Sendable {
        public let mayControl: Bool
        public let inForeground: Bool
        public let resource: Resource
        /// As the server names them.
        public let actions: [String]
        /// Clipboard access is granted by itself and says nothing about the screen.
        public var isClipboardOnly: Bool {
            !actions.isEmpty && actions.allSatisfy { $0 == "clipboard.read" || $0 == "clipboard.write" }
        }
    }

    public enum Scope: Equatable, Sendable {
        case browser(mayAct: Bool, sites: [String], oneTabOnly: Bool)
        case desktop(Desktop)
        /// A kind new to this app, with the server's own summary when it gives one.
        case other(String?)
    }

    public let id: String
    public let deviceID: String
    public let state: DeviceGrantState
    public let expiresAt: Date?
    public let agents: [Agent]
    public let scope: Scope

    /// Only access in force, of a kind this app can describe, is offered for revoking.
    public var mayRevoke: Bool {
        if case .other = scope { return false }
        return state == .active
    }

    public init?(_ grant: DeviceGrant) {
        let fields = grant.fields
        guard let deviceID = fields["device_id"]?.nonEmptyString else { return nil }
        let expiry = fields["expires_at"]?.stringValue.flatMap(ChatTimestamp.parse)
        let agents: [Agent]
        switch fields["kind"]?.stringValue {
        case "browser":
            guard let list = Self.agents(fields["agents"]), let scope = Self.browser(fields) else { return nil }
            agents = list
            self.scope = scope
        case "desktop":
            guard let agent = fields["agent"].flatMap(Self.agent), let scope = Self.desktop(fields) else { return nil }
            agents = [agent]
            self.scope = scope
        default:
            agents = Self.agents(fields["agents"]) ?? fields["agent"].flatMap(Self.agent).map { [$0] } ?? []
            scope = .other((fields["scope_summary"]?.stringValue?.plainLine).flatMap { $0.isEmpty ? nil : $0 })
        }
        if case .other = scope {} else {
            guard grant.state != .unknown, expiry != nil else { return nil }
        }
        id = grant.id
        self.deviceID = deviceID
        state = grant.state
        expiresAt = expiry
        self.agents = agents
    }

    private static func agent(_ value: JSONValue) -> Agent? {
        guard let id = value["id"]?.nonEmptyString, let name = value["name"]?.stringValue?.plainLine else { return nil }
        return Agent(id: id, name: name.isEmpty ? nil : name)
    }

    private static func agents(_ value: JSONValue?) -> [Agent]? {
        guard let items = value?.arrayValue else { return nil }
        let agents = items.compactMap(agent)
        return agents.count == items.count ? agents : nil
    }

    private static func browser(_ fields: JSONValue) -> Scope? {
        guard let access = fields["access"]?.stringValue, access == "read" || access == "control",
              let oneTab = fields["tab_only"]?.boolValue, let items = fields["sites"]?.arrayValue else { return nil }
        let sites = items.compactMap { $0.stringValue?.lowercased() }.filter(isHost)
        // A site left out would make the access look smaller than it is.
        guard sites.count == items.count else { return nil }
        return .browser(mayAct: access == "control", sites: sites, oneTabOnly: oneTab)
    }

    private static func desktop(_ fields: JSONValue) -> Scope? {
        guard let access = fields["mode"]?["access"]?.stringValue, access == "observe" || access == "control",
              let presence = fields["mode"]?["presence"]?.stringValue,
              presence == "foreground" || presence == "background",
              let resource = fields["resource"]?.nonEmptyString,
              let items = fields["actions"]?.arrayValue else { return nil }
        let actions = items.compactMap { $0.nonEmptyString?.plainLine }
        guard actions.count == items.count else { return nil }
        return .desktop(Desktop(
            mayControl: access == "control", inForeground: presence == "foreground",
            resource: Self.resource(resource), actions: actions))
    }

    private static func resource(_ text: String) -> Resource {
        if text.hasPrefix("desktop:") { return .wholeDesktop }
        if text.hasPrefix("folder:") { return .folder }
        if text.hasPrefix("app:") {
            let name = String(text.dropFirst(4)).plainLine
            return name.isEmpty ? .other : .app(name)
        }
        return .other
    }

    /// Host names only, with a leading `*.` or a port allowed. A site is shown as sent, never as a link.
    private static func isHost(_ text: String) -> Bool {
        text.range(of: #"\A(\*\.)?[a-z0-9]([a-z0-9.-]{0,251}[a-z0-9])?(:[0-9]{1,5})?\z"#, options: .regularExpression) != nil
    }
}
