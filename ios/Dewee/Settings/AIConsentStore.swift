import Foundation
import Observation

/// The person's answer to "may Super Agent read what I type?", asked once before the first
/// message in a workspace leaves the device.
///
/// This is a prompt, not a policy: the Gateway still decides whether a message may reach a model
/// and checks every call again. The answer is kept per workspace of the signed-in account on this
/// server, and is removed when that sign-in ends, so the next account on this device is asked
/// again and never inherits it. The relay exposes no account id to the app, so the signed-in
/// session (not a stored account id) is what binds the answer to one person.
@MainActor
@Observable
final class AIConsentStore {
    private(set) var allowedWorkspaces: Set<String>

    private let server: String
    private let defaults: UserDefaults

    static let defaultsKey = "dewee.aiConsent.allowedWorkspaces"

    /// - Parameter server: the relay host, so a workspace id on another server never matches.
    init(server: String, defaults: UserDefaults = .standard) {
        self.server = server
        self.defaults = defaults
        let stored = defaults.stringArray(forKey: Self.defaultsKey) ?? []
        let prefix = Self.prefix(server)
        allowedWorkspaces = Set(stored.filter { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) })
    }

    func isAllowed(workspaceID: String) -> Bool {
        allowedWorkspaces.contains(workspaceID)
    }

    func setAllowed(_ allowed: Bool, workspaceID: String) {
        if allowed {
            allowedWorkspaces.insert(workspaceID)
        } else {
            allowedWorkspaces.remove(workspaceID)
        }
        persist()
    }

    /// Forgets every answer (the sign-in ended).
    func removeAll() {
        allowedWorkspaces.removeAll()
        defaults.removeObject(forKey: Self.defaultsKey)
    }

    private func persist() {
        let prefix = Self.prefix(server)
        let others = (defaults.stringArray(forKey: Self.defaultsKey) ?? []).filter { !$0.hasPrefix(prefix) }
        defaults.set(others + allowedWorkspaces.sorted().map { prefix + $0 }, forKey: Self.defaultsKey)
    }

    private static func prefix(_ server: String) -> String { "\(server)\u{1F}" }
}
