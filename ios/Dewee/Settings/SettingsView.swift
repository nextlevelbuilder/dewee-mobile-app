import DeweeCore
import SwiftUI
import UIKit

/// Account, privacy, help and app settings. Shows only entries that work today.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var confirmingSignOut = false

    var body: some View {
        List {
            if model.isSignedIn {
                accountSection
            }
            Section {
                if model.isSignedIn {
                    NavigationLink {
                        PrivacyView()
                    } label: {
                        Label("Privacy and AI", systemImage: "hand.raised")
                    }
                    .frame(minHeight: 44)
                } else if let privacy = model.links.privacy {
                    Link(destination: privacy) {
                        Label("Privacy policy", systemImage: "hand.raised")
                    }
                    .frame(minHeight: 44)
                }
                NavigationLink {
                    SupportView()
                } label: {
                    Label("Help and support", systemImage: "questionmark.circle")
                }
                .frame(minHeight: 44)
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
                        confirmingSignOut = true
                    }
                    .frame(minHeight: 44)
                }
            }
        }
        .confirmationDialog(signOutTitle, isPresented: $confirmingSignOut, titleVisibility: .visible) {
            Button(signOutTitle, role: .destructive) {
                Task { await model.signOut() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Unsent drafts and your AI choices are removed from this device. Your chats stay in your workspace.")
        }
    }

    /// Names what the person signs out of, so the confirmation is never a bare "Are you sure?".
    private var signOutTitle: String {
        let host = model.serverHost ?? "Dewee"
        return String(localized: "Sign out of \(host)")
    }

    @ViewBuilder private var accountSection: some View {
        Section {
            LabeledContent("Signed in to", value: model.serverHost ?? "Dewee")
            if let chat = model.chat, !chat.workspaces.isEmpty {
                ForEach(chat.workspaces) { workspace in
                    LabeledContent {
                        if workspace.id == chat.workspace?.id {
                            Text("In use")
                        }
                    } label: {
                        Text(workspace.name ?? String(localized: "Unnamed workspace"))
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        } header: {
            Text("Account")
        } footer: {
            if let chat = model.chat, !chat.workspaces.isEmpty {
                Text("Workspaces you belong to on this server.")
            }
        }
    }
}
