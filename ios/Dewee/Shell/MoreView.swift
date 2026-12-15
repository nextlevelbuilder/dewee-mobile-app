import SwiftUI
import UIKit

/// Account, server and app settings. Shows only entries that work today.
struct MoreView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        List {
            Section("Server") {
                LabeledContent("Status") { Text(statusText) }
                if case .ready(let meta, _) = model.server {
                    LabeledContent("Contract version", value: meta.contractVersion)
                }
            }
            Section("App") {
                Button("Language and region") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
                .frame(minHeight: 44)
            }
            if model.isSignedIn {
                Section {
                    Button("Sign out", role: .destructive) {
                        Task { await model.signOut() }
                    }
                    .frame(minHeight: 44)
                }
            }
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
        case .ready(_, .systemUpdateRequired): "Needs iOS 17.4 or later"
        }
    }
}
