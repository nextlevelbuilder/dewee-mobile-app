import DeweeFeatures
import SwiftUI
import UIKit

/// Help: the server's state and the details support asks for, ready to copy, plus the support
/// page when the build has one. The details are shown before they are copied, and hold no message
/// text, token or personal data.
struct SupportView: View {
    @Environment(AppModel.self) private var model
    @State private var copied = false

    var body: some View {
        ScreenList {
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
                Text(verbatim: diagnostics.text)
                    .font(.footnote.monospaced())
                    .textSelection(.enabled)
                    .accessibilityLabel(Text("Details for support"))
                    .accessibilityValue(Text(verbatim: diagnostics.text))
                Button {
                    UIPasteboard.general.string = diagnostics.text
                    copied = true
                } label: {
                    copied ? Text("Copied") : Text("Copy details for support")
                }
                .frame(minHeight: 44)
            } footer: {
                Text("If something fails, the message on screen also has a request id you can copy and send with these details.").footerNote()
            }
            if let support = model.links.support {
                Section {
                    Link("Contact support", destination: support)
                        .frame(minHeight: 44)
                }
            }
        }
        .navigationTitle("Help and support")
        .navigationBarTitleDisplayMode(.inline)
    }

    static var appVersion: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "?"
        let build = info["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }

    private var diagnostics: DiagnosticsText {
        let context = model.shell?.open?.context
        var contractVersion: String?
        if case .ready(let meta, _) = model.server { contractVersion = meta.contractVersion }
        return DiagnosticsText(
            appVersion: Self.appVersion, systemVersion: "iOS \(UIDevice.current.systemVersion)",
            deviceClass: UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone",
            language: Bundle.main.preferredLocalizations.first ?? "en", serverHost: model.serverHost,
            serverStatus: statusWord, contractVersion: contractVersion, isSignedIn: model.isSignedIn,
            role: context?.role, capabilities: context?.capabilities, lastRequestID: lastRequestID)
    }

    /// The failed request this app knows of at the moment, if any.
    private var lastRequestID: String? {
        if case .failed(let failure) = model.shell?.phase, let id = failure.requestID { return id }
        if let id = model.shell?.staleFailure?.requestID { return id }
        switch model.server {
        case .offline(let id), .noClientAPI(let id): return id
        case .failed(_, let id): return id
        case .checking, .misconfigured, .ready: return nil
        }
    }

    /// Not translated, so support reads the same word in any language.
    private var statusWord: String {
        switch model.server {
        case .checking: "checking"
        case .misconfigured: "misconfigured"
        case .offline: "offline"
        case .noClientAPI: "no client API"
        case .failed(let code, _): "failed (\(code ?? "no code"))"
        case .ready(_, .available): "ready"
        case .ready(_, .notConfigured): "ready, sign-in not set up"
        }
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
        }
    }
}
