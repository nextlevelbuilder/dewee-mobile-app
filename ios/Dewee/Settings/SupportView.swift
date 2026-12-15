import SwiftUI
import UIKit

/// Help: the server's state and the details support asks for, ready to copy, plus the support
/// page when the build has one. The copied details hold no message text, token or personal data.
struct SupportView: View {
    @Environment(AppModel.self) private var model
    @State private var copied = false

    var body: some View {
        List {
            Section("Server") {
                LabeledContent("Status") { Text(statusText) }
                if let host = model.serverHost {
                    LabeledContent("Server", value: host)
                }
                if case .ready(let meta, _) = model.server {
                    LabeledContent("Contract version", value: meta.contractVersion)
                }
            }
            Section {
                LabeledContent("App version", value: Self.appVersion)
                Button {
                    UIPasteboard.general.string = details
                    copied = true
                } label: {
                    copied ? Text("Copied") : Text("Copy details for support")
                }
                .frame(minHeight: 44)
            } footer: {
                Text("If something fails, the message on screen also has a request id you can copy and send with these details.")
            }
            if let support = model.links.support {
                Section {
                    Link("Contact support", destination: support)
                        .frame(minHeight: 44)
                }
            }
        }
        .navigationTitle("Help and support")
    }

    static var appVersion: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "?"
        let build = info["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }

    /// Plain, non-localized lines so support reads the same text in any language.
    private var details: String {
        var lines = ["Dewee iOS \(Self.appVersion)", "iOS \(UIDevice.current.systemVersion)"]
        if let host = model.serverHost { lines.append("Server: \(host)") }
        if case .ready(let meta, _) = model.server { lines.append("Contract: \(meta.contractVersion)") }
        lines.append("Signed in: \(model.isSignedIn ? "yes" : "no")")
        return lines.joined(separator: "\n")
    }

    private var statusText: LocalizedStringKey {
        switch model.server {
        case .checking: "Checking…"
        case .misconfigured: "Not configured"
        case .offline: "Offline"
        case .noClientAPI: "Not a Dewee app server"
        case .failed: "Unavailable"
        case .ready(_, .available): "Ready"
        case .ready(_, .notConfigured): "Sign-in not set up in this build"
        case .ready(_, .systemUpdateRequired): "Needs iOS 17.4 or later"
        }
    }
}
