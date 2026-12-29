import DeweeCore
import Foundation
import Observation

/// The person's answer to "may Super Agent read what I type?", asked once before the first
/// message in a workspace leaves the device.
///
/// This is a prompt, not a policy: the Gateway still decides whether a message may reach a model
/// and checks every call again. The answer is kept per workspace of the signed-in account on this
/// server, and is removed when that sign-in ends, so the next account on this device is asked
/// again and never inherits it. When the server reports that a sign-in belongs to someone else than
/// the last one did, the app removes the answers too.
///
/// A yes covers the processors named when it was given. When the server later names one the person
/// has not agreed to, or starts to say there are others it cannot name, the question is asked again.
@MainActor
@Observable
final class AIConsentStore {
    private(set) var allowedWorkspaces: Set<String>
    /// What each yes covers: processor names, and `otherProvidersMark` for the unnamed ones.
    private var covered: [String: Set<String>]
    /// Who each workspace's data goes to, as last read in this process.
    private var processors: [String: AIProcessor] = [:]

    private let server: String
    private let defaults: UserDefaults

    static let defaultsKey = "dewee.aiConsent.allowedWorkspaces"

    private static let separator: Character = "\u{1E}"
    private static let otherProvidersMark = "\u{1E}"

    /// - Parameter server: the relay host, so a workspace id on another server never matches.
    init(server: String, defaults: UserDefaults = .standard) {
        self.server = server
        self.defaults = defaults
        let stored = defaults.stringArray(forKey: Self.defaultsKey) ?? []
        let prefix = Self.prefix(server)
        var allowed: Set<String> = []
        var covered: [String: Set<String>] = [:]
        for entry in stored where entry.hasPrefix(prefix) {
            let parts = entry.dropFirst(prefix.count)
                .split(separator: Self.separator, maxSplits: 1, omittingEmptySubsequences: false)
            guard let workspace = parts.first.map(String.init) else { continue }
            if parts.count == 2 {
                covered[workspace, default: []].insert(String(parts[1]))
            } else {
                allowed.insert(workspace)
            }
        }
        allowedWorkspaces = allowed
        self.covered = covered
    }

    /// What a capabilities answer said. An answer that names nobody takes nothing away from a yes.
    func note(_ processor: AIProcessor?, workspaceID: String) {
        processors[workspaceID] = processor
    }

    func isAllowed(workspaceID: String) -> Bool {
        allowedWorkspaces.contains(workspaceID) && needed(workspaceID).isSubset(of: covered[workspaceID] ?? [])
    }

    /// What a yes has to cover for the processors named now.
    private func needed(_ workspaceID: String) -> Set<String> {
        guard let processor = processors[workspaceID] else { return [] }
        var names = Set([processor.name] + processor.fallbackNames)
        if processor.otherProviders { names.insert(Self.otherProvidersMark) }
        return names
    }

    func setAllowed(_ allowed: Bool, workspaceID: String) {
        if allowed {
            allowedWorkspaces.insert(workspaceID)
            covered[workspaceID, default: []].formUnion(needed(workspaceID))
        } else {
            allowedWorkspaces.remove(workspaceID)
            covered[workspaceID] = nil
        }
        persist()
    }

    /// Forgets every answer (the sign-in ended).
    func removeAll() {
        allowedWorkspaces.removeAll()
        covered.removeAll()
        defaults.removeObject(forKey: Self.defaultsKey)
    }

    private func persist() {
        let prefix = Self.prefix(server)
        let others = (defaults.stringArray(forKey: Self.defaultsKey) ?? []).filter { !$0.hasPrefix(prefix) }
        let mine = allowedWorkspaces.sorted().flatMap { workspace in
            [prefix + workspace]
                + (covered[workspace] ?? []).sorted().map { "\(prefix)\(workspace)\(Self.separator)\($0)" }
        }
        defaults.set(others + mine, forKey: Self.defaultsKey)
    }

    private static func prefix(_ server: String) -> String { "\(server)\u{1F}" }
}
