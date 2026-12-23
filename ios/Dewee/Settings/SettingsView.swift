import DeweeCore
import DeweeFeatures
import SwiftUI
import UIKit

/// A screen under More. Opened by value, so it stays open when the window changes between the tab
/// bar and the sidebar.
enum MoreRoute: Hashable {
    case privacy, support, about, deleteAccount
    case entry(MoreEntry)
    case document(id: String)
    case feature(id: String)
}

struct MoreRouteScreen: View {
    let route: MoreRoute

    var body: some View {
        switch route {
        case .privacy: PrivacyView()
        case .support: SupportView()
        case .about: AboutScreen()
        case .deleteAccount: AccountDeletionScreen()
        case .entry(let entry): MoreEntryScreen(entry: entry)
        case .document(let id): OpenWorkspaceScreen { DocumentScreen(id: id, open: $0) }
        case .feature(let id):
            OpenWorkspaceScreen { FeatureScreen(id: id, store: $0.store { FeatureControlsStore($0) }, open: $0) }
        }
    }
}

/// A screen that belongs to the workspace it was opened in.
private struct OpenWorkspaceScreen<Content: View>: View {
    @ViewBuilder let content: (OpenWorkspace) -> Content
    @Environment(AppModel.self) private var model
    @State private var openedIn: OpenWorkspace?

    var body: some View {
        WorkspaceGate(tab: .more) { open in
            // Kept from the first time, so the screen can tell that another workspace is open now.
            content(openedIn ?? open).onAppear { openedIn = openedIn ?? open }
        }
    }
}

/// The More tab: account and workspaces, what the open workspace offers,
/// privacy, help and app settings. Shows only entries that work today.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var confirmingSignOut = false
    @Environment(\.theme) private var theme

    var body: some View {
        ScreenList {
            if model.isSignedIn {
                accountSection
                if let open = model.shell?.open {
                    WorkspaceEntries(context: open.context)
                }
            }
            Section {
                if model.isSignedIn {
                    StepLink(step: .more(.privacy)) {
                        Label("Privacy and AI", systemImage: "hand.raised")
                    }
                    .frame(minHeight: 44)
                } else if let privacy = model.links.privacy {
                    Link(destination: privacy) {
                        Label("Privacy policy", systemImage: "hand.raised")
                    }
                    .frame(minHeight: 44)
                }
                StepLink(step: .more(.support)) {
                    Label("Help and support", systemImage: "questionmark.circle")
                }
                .frame(minHeight: 44)
            }
            Section("App") {
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                } label: {
                    HStack {
                        Label("Language and region", systemImage: "globe").foregroundStyle(theme.ink)
                        Spacer(minLength: 8)
                        Image(systemName: "arrow.up.forward.app")
                            .foregroundStyle(theme.inkSecondary)
                            .accessibilityHidden(true)
                    }
                }
                .frame(minHeight: 44)
                .accessibilityHint(Text("Opens the Settings app"))
                StepLink(step: .more(.about)) {
                    Label("About Dewee", systemImage: "info.circle")
                }
                .frame(minHeight: 44)
            }
            Section {
                if model.isSignedIn {
                    Button { confirmingSignOut = true } label: {
                        Label("Sign out", systemImage: "rectangle.portrait.and.arrow.right").foregroundStyle(theme.ink)
                    }
                    .frame(minHeight: 44)
                }
                StepLink(step: .more(.deleteAccount)) {
                    Label("Delete account", systemImage: "person.crop.circle.badge.minus")
                        .foregroundStyle(theme.danger)
                        .tint(theme.danger)
                }
                .frame(minHeight: 44)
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
                        Text(verbatim: account.email).font(.subheadline).foregroundStyle(theme.inkSecondary)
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
                Text("Workspaces you belong to on this server.").footerNote()
            }
        }
    }
}

/// The screens the open workspace offers this person. What is off, refused or unknown is left out.
private struct WorkspaceEntries: View {
    let context: WorkspaceContext
    @Environment(AppModel.self) private var model

    var body: some View {
        let entries = MoreEntry.offered(in: context)
        let missing = MoreEntry.needingWiderSignIn(in: context)
        if !entries.isEmpty || !missing.isEmpty {
            Section {
                ForEach(entries) { entry in
                    StepLink(step: .more(.entry(entry))) {
                        Label(entry.title, systemImage: entry.systemImage)
                    }
                    .frame(minHeight: 44)
                }
            } header: {
                Text("In this workspace")
            } footer: {
                if missing.contains(where: { model.asksAtSignIn($0.scope) }) {
                    Text("Some features need another permission. Sign out and sign in again to allow them on your device.").footerNote()
                } else if !missing.isEmpty {
                    Text("Some features aren't included in this sign-in. You can use them in Dewee on the web.").footerNote()
                }
            }
        }
    }
}

/// One workspace with the person's role; choosing it switches to it.
private struct WorkspaceRow: View {
    let workspace: Workspace
    let isChosen: Bool
    let choose: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.theme) private var theme

    var body: some View {
        Button(action: choose) {
            layout {
                VStack(alignment: .leading, spacing: 2) {
                    Text(workspace.displayName).foregroundStyle(theme.ink)
                    Text(workspace.status.isUsable ? workspace.role.label : workspace.status.label)
                        .font(.subheadline)
                        .foregroundStyle(theme.inkSecondary)
                }
                if !typeSize.isAccessibilitySize { Spacer(minLength: 8) }
                if isChosen {
                    Label("In use", systemImage: "checkmark")
                        .labelStyle(InlineLabelStyle())
                        .font(.subheadline)
                        .foregroundStyle(theme.inkSecondary)
                }
            }
            .contentShape(Rectangle())
        }
        .frame(minHeight: 44)
        .disabled(isChosen)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private var layout: AnyLayout {
        typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 8))
    }
}
