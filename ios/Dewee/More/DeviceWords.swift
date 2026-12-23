import DeweeCore
import DeweeFeatures
import SwiftUI

extension PairedDevice {
    var displayName: String {
        let name = name.plainLine
        return name.isEmpty ? String(localized: "Unnamed device") : name
    }

    var kindLabel: LocalizedStringKey {
        switch kind {
        case "browser": "Browser with the Dewee extension"
        case "desktop": "Dewee Desktop"
        default: "Another kind of device"
        }
    }

    var systemImage: String {
        switch kind {
        case "browser": "globe"
        case "desktop": "desktopcomputer"
        default: "questionmark.square.dashed"
        }
    }
}

extension DeviceState {
    var label: LocalizedStringKey {
        switch self {
        case .online: "Online"
        case .offline: "Offline"
        case .revoked: "Removed"
        case .unknown: "Status unknown"
        }
    }
}

extension DeviceGrantState {
    var label: LocalizedStringKey {
        switch self {
        case .active: "Access in force"
        case .expired: "Expired"
        case .revoked: "Revoked"
        case .unknown: "Status unknown"
        }
    }
}

extension DeviceAccess {
    /// Who has this access. At most three names; the rest is counted.
    var agentsText: String {
        guard !agents.isEmpty else { return String(localized: "An agent this app can't name") }
        let names = agents.map { $0.name ?? String(localized: "An agent that no longer exists") }
        guard names.count > 3 else { return names.formatted(.list(type: .and)) }
        let shown = names.prefix(3).joined(separator: ", ")
        return String(localized: "\(shown) and \(names.count - 3) more")
    }

    /// What the access allows, in one phrase.
    var scopeText: String {
        switch scope {
        case .browser(let mayAct, let sites, let oneTabOnly):
            return DeviceWords.browser(mayAct: mayAct, sites: sites, oneTabOnly: oneTabOnly)
        case .desktop(let desktop):
            return DeviceWords.desktop(desktop)
        case .other(let summary):
            return summary ?? String(localized: "This version of the app can't describe this access.")
        }
    }

    /// The single actions of desktop access, or nil when the phrase above already says it all.
    var actionsText: String? {
        guard case .desktop(let desktop) = scope, !desktop.isClipboardOnly, desktop.resource != .folder,
              !desktop.actions.isEmpty else { return nil }
        var parts = desktop.actions.compactMap(DeviceWords.action)
        let unnamed = desktop.actions.count - parts.count
        if unnamed > 0 { parts.append(String(localized: "actions this app can't name (\(unnamed))")) }
        return String(localized: "Allowed: \(parts.joined(separator: ", "))")
    }
}

private enum DeviceWords {
    static func browser(mayAct: Bool, sites: [String], oneTabOnly: Bool) -> String {
        let access = mayAct ? String(localized: "Read and act on pages") : String(localized: "Read pages")
        let pages = sites.isEmpty
            ? String(localized: "\(access), no site listed")
            : String(localized: "\(access) on \(sites.joined(separator: ", "))")
        return oneTabOnly ? String(localized: "\(pages) (one tab only)") : pages
    }

    static func desktop(_ desktop: DeviceAccess.Desktop) -> String {
        if desktop.isClipboardOnly { return clipboard(desktop.actions) }
        if desktop.resource == .folder {
            return desktop.mayControl
                ? String(localized: "Read and change files in one folder you picked")
                : String(localized: "Read files in one folder you picked")
        }
        let place = Self.place(desktop.resource)
        switch (desktop.mayControl, desktop.inForeground) {
        case (true, true): return String(localized: "Use the mouse and keyboard in \(place), in the foreground")
        case (true, false): return String(localized: "Use the mouse and keyboard in \(place), in the background")
        case (false, true): return String(localized: "Watch \(place), in the foreground")
        case (false, false): return String(localized: "Watch \(place), in the background")
        }
    }

    private static func place(_ resource: DeviceAccess.Resource) -> String {
        switch resource {
        case .wholeDesktop: String(localized: "the whole desktop")
        case .app(let name): String(localized: "the app \(name)")
        case .folder, .other: String(localized: "a part of this device this app can't name")
        }
    }

    private static func clipboard(_ actions: [String]) -> String {
        switch (actions.contains("clipboard.read"), actions.contains("clipboard.write")) {
        case (true, true): String(localized: "Read and change the clipboard")
        case (false, true): String(localized: "Change the clipboard")
        default: String(localized: "Read the clipboard")
        }
    }

    static func action(_ name: String) -> String? {
        switch name {
        case "screen.capture": String(localized: "see the screen")
        case "pointer.move": String(localized: "move the pointer")
        case "pointer.click": String(localized: "click")
        case "pointer.scroll": String(localized: "scroll")
        case "pointer.drag": String(localized: "drag")
        case "keyboard.type": String(localized: "type text")
        case "keyboard.key": String(localized: "press keys")
        case "displays.list": String(localized: "list displays")
        case "apps.list": String(localized: "list apps")
        case "windows.list": String(localized: "list windows")
        case "observe.wait": String(localized: "wait between steps")
        case "apps.open": String(localized: "open apps")
        case "apps.focus": String(localized: "switch apps")
        case "windows.focus": String(localized: "switch windows")
        case "clipboard.read": String(localized: "read the clipboard")
        case "clipboard.write": String(localized: "change the clipboard")
        case "files.list": String(localized: "list files")
        case "files.read": String(localized: "read files")
        case "files.write": String(localized: "change files")
        default: nil
        }
    }
}
