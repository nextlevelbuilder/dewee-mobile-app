import DeweeCore
import Foundation

/// The server's preset sets of tools.
public enum ToolProfile: String, CaseIterable, Sendable {
    case full, messaging, coding, minimal
}

/// Kinds of tools a person can block as a whole, by the server's group names.
public enum ToolArea: String, CaseIterable, Sendable {
    case web, fs, runtime, ui, memory, vault, messaging, automation

    public var entry: String { "group:\(rawValue)" }
}

extension ToolPolicy {
    public func blocks(_ area: ToolArea) -> Bool { deny.contains(area.entry) }

    /// The edit that leaves this policy with `profile` and `blocked` areas. Blocks this app has no
    /// switch for stay as they are.
    public func edit(profile: ToolProfile?, blocked: Set<ToolArea>) -> ToolPolicyEdit {
        ToolPolicyEdit(
            profile: profile.flatMap { $0.rawValue == self.profile ? nil : $0.rawValue },
            denyAdd: ToolArea.allCases.filter { blocked.contains($0) && !blocks($0) }.map(\.entry),
            denyRemove: ToolArea.allCases.filter { !blocked.contains($0) && blocks($0) }.map(\.entry))
    }
}
