import DeweeCore
import DeweeFeatures
import SwiftUI
import UIKit

/// The More tab: account and workspaces, privacy, help and app settings. Shows only entries that work today.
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
        Section("Account") {
            if let account = model.shell?.account {
                VStack(alignment: .leading, spacing: 2) {
                    if let name = account.displayName, !name.isEmpty {
                        Text(verbatim: name).font(.body.weight(.medium))
                    }
                    if !account.email.isEmpty {
                        Text(verbatim: account.email).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            LabeledContent("Signed in to", value: model.serverHost ?? "Dewee")
        }
        if let shell = model.shell, !shell.workspaces.isEmpty {
            Section {
                ForEach(shell.workspaces) { workspace in
                    WorkspaceRow(workspace: workspace, isChosen: workspace.id == shell.workspace?.id) {
                        Task { await shell.select(workspace.id) }
                    }
                }
            } header: {
                Text("Workspaces")
            } footer: {
                Text("Workspaces you belong to on this server.")
            }
        }
    }
}

/// One workspace with the person's role; choosing it switches to it.
private struct WorkspaceRow: View {
    let workspace: Workspace
    let isChosen: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            LabeledContent {
                if isChosen {
                    Label("In use", systemImage: "checkmark")
                }
            } label: {
                Text(workspace.displayName).foregroundStyle(.primary)
                Text(workspace.status.isUsable ? workspace.role.label : workspace.status.label)
            }
        }
        .frame(minHeight: 44)
        .disabled(isChosen)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}
