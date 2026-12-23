import DeweeCore
import DeweeFeatures
import SwiftUI

extension Workspace {
    var displayName: String {
        guard let name, !name.isEmpty else { return String(localized: "Unnamed workspace") }
        return name
    }
}

extension WorkspaceRole {
    var label: LocalizedStringKey {
        switch self {
        case .owner: "Owner"
        case .admin: "Admin"
        case .operatorRole: "Operator"
        case .member: "Member"
        case .viewer: "Viewer"
        case .unknown: "Role unknown"
        }
    }
}

extension WorkspaceStatus {
    var label: LocalizedStringKey {
        switch self {
        case .active: "Active"
        case .suspended: "Suspended"
        case .notReady: "Not ready yet"
        case .unknown: "Status unknown"
        }
    }
}

/// Shows `content` with the open workspace once there is one and the tab's feature is on there.
/// Every other case (signed out, loading, no workspace, not ready, offline, refused, feature off)
/// says what it is and offers the next step, so a feature screen only handles its own content.
struct WorkspaceGate<Content: View>: View {
    let tab: ShellTab
    @ViewBuilder let content: (OpenWorkspace) -> Content
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.isSignedIn, let shell = model.shell {
            phase(shell)
        } else {
            SignInView()
        }
    }

    @ViewBuilder private func phase(_ shell: WorkspaceShell) -> some View {
        switch shell.phase {
        case .loading:
            opening
        case .noWorkspace:
            StateView(
                systemImage: "building.2",
                title: "No workspace yet",
                message: "Finish setting up your workspace on the web, then check again.",
                actionTitle: "Check again",
                action: { Task { await shell.load() } }
            )
        case .notReady(let workspace):
            NotReadyView(workspace: workspace) { Task { await shell.load() } }
        case .failed(let failure):
            LoadFailureView(failure: failure) { Task { await shell.load() } }
        case .ready:
            if let open = shell.open {
                opened(open, shell)
            } else {
                opening
            }
        }
    }

    private var opening: some View {
        ProgressView("Opening your workspace…")
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private func opened(_ open: OpenWorkspace, _ shell: WorkspaceShell) -> some View {
        if let state = tab.closedState(in: open.context.capabilities) {
            CapabilityUnavailableView(state: state)
        } else {
            content(open)
                .safeAreaInset(edge: .top, spacing: 0) {
                    if let failure = shell.staleFailure {
                        StaleNotice(failure: failure) { Task { await shell.refresh() } }
                            .padding(.horizontal)
                            .padding(.vertical, 8)
                            // Only behind the notice: the title above it stays visible.
                            .background(.bar, ignoresSafeAreaEdges: .horizontal)
                    }
                }
        }
    }
}

private struct NotReadyView: View {
    let workspace: Workspace
    let checkAgain: () -> Void

    var body: some View {
        switch workspace.status {
        case .suspended:
            StateView(
                systemImage: "pause.circle",
                title: "This workspace is suspended",
                message: "It can't be used until it is active again. You can see why in Dewee on the web.",
                actionTitle: "Check again", action: checkAgain
            )
        case .notReady:
            StateView(
                systemImage: "hourglass",
                title: "This workspace isn't ready yet",
                message: "Finish setting it up on the web, then check again.",
                actionTitle: "Check again", action: checkAgain
            )
        case .unknown, .active:
            // `.active` never reaches here; an unknown status is treated as not usable.
            StateView(
                systemImage: "questionmark.circle",
                title: "This workspace can't be opened",
                message: "The server reported a workspace status this version of the app doesn't recognize. Update the app to continue.",
                actionTitle: "Check again", action: checkAgain
            )
        }
    }
}

/// One plain sentence for a feature whose capability is anything other than `on`. Also for a
/// single feature inside a tab.
struct CapabilityUnavailableView: View {
    let state: CapabilityState
    /// Whether the app asks for this feature's permission at sign-in, so signing in again can help.
    var isAskedAtSignIn = true
    @Environment(AppModel.self) private var model

    var body: some View {
        switch state {
        case .off:
            StateView(
                systemImage: "pause.circle",
                title: "Turned off in this workspace",
                message: mayManage
                    ? "You can turn this on in workspace settings on the web."
                    : "A workspace owner or admin can turn this on in workspace settings.",
                actionTitle: "Check again", action: checkAgain
            )
        case .scopeRequired:
            StateView(
                systemImage: "key",
                title: "One more permission needed",
                message: isAskedAtSignIn
                    ? "Sign out and sign in again to allow this on your device."
                    : "This isn't included in this sign-in. You can use it in Dewee on the web.",
                actionTitle: "Check again", action: checkAgain
            )
        case .forbidden:
            StateView(
                systemImage: "person.crop.circle.badge.xmark",
                title: "Not included in your role",
                message: mayManage
                    ? "The server doesn't allow this for your account in this workspace."
                    : "Your role in this workspace doesn't include this. The workspace owner can change it.",
                actionTitle: "Check again", action: checkAgain
            )
        case .unsupported:
            StateView(
                systemImage: "iphone.slash",
                title: "Not available on this server",
                message: "This server doesn't offer this in the app yet. You can use it in Dewee on the web.",
                actionTitle: "Check again", action: checkAgain
            )
        case .unknown, .on:
            // `.on` never reaches here; an unknown state is treated as closed.
            StateView(
                systemImage: "questionmark.circle",
                title: "Not available right now",
                message: "The server reported a state this version of the app doesn't recognize, so this stays off. Update the app to continue.",
                actionTitle: "Check again", action: checkAgain
            )
        }
    }

    /// Owners and admins are never sent to "your admin". This picks a sentence; it grants nothing.
    private var mayManage: Bool {
        model.shell?.open?.context.role.mayManageWorkspace ?? false
    }

    private func checkAgain() {
        Task { await model.shell?.refresh() }
    }
}

/// A read that failed with nothing to show.
struct LoadFailureView: View {
    let failure: LoadFailure
    let retry: () -> Void

    var body: some View {
        switch failure.kind {
        case .offline:
            StateView(
                systemImage: "wifi.slash",
                title: "You're offline",
                message: "Dewee can't reach the server. Check your connection and try again.",
                requestID: failure.requestID, actionTitle: "Try again", action: retry
            )
        case .signedOut, .denied, .notMember:
            StateView(
                systemImage: "lock",
                title: "Your access to this workspace ended",
                message: "Your sign-in or your role in this workspace changed. Check again, or sign out and sign in again.",
                requestID: failure.requestID, actionTitle: "Check again", action: retry
            )
        case .notFound:
            StateView(
                systemImage: "questionmark.folder",
                title: "This isn't here any more",
                message: "It was removed, or you can no longer see it.",
                requestID: failure.requestID, actionTitle: "Check again", action: retry
            )
        case .unsupported, .invalid, .conflict, .rateLimited, .unavailable, .unknown:
            StateView(
                systemImage: "exclamationmark.triangle",
                title: "Something went wrong",
                message: "The server couldn't answer right now. Try again in a moment.",
                requestID: failure.requestID, actionTitle: "Try again", action: retry
            )
        }
    }
}

/// Says beside content that it could not be brought up to date.
struct StaleNotice: View {
    let failure: LoadFailure
    let retry: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            layout {
                Label {
                    Text(failure.kind == .offline
                        ? "You're offline. This may be out of date."
                        : "This couldn't be refreshed and may be out of date.")
                        .foregroundStyle(theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: failure.kind == .offline ? "wifi.slash" : "exclamationmark.circle")
                        .foregroundStyle(theme.warning)
                }
                .font(.callout)
                if !typeSize.isAccessibilitySize { Spacer(minLength: 8) }
                Button(action: retry) {
                    Text("Try again").frame(minHeight: theme.minimumTouchTarget).contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
            }
            if let requestID = failure.requestID { TechnicalDetails(requestID: requestID) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }

    private var layout: AnyLayout {
        typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 8))
    }
}

/// A screen for one `LiveRead`: loading, failure, stale content, pull to refresh, and a new read
/// each time the workspace was refreshed.
struct LiveReadView<Value: Sendable, Content: View>: View {
    let open: OpenWorkspace
    @State private var read: LiveRead<Value>
    private let content: (Value) -> Content

    /// - Parameter content: the sections of a `List`.
    init(open: OpenWorkspace, read: LiveRead<Value>, @ViewBuilder content: @escaping (Value) -> Content) {
        self.open = open
        _read = State(initialValue: read)
        self.content = content
    }

    var body: some View {
        state.task(id: open.refreshCount) { await read.refresh() }
    }

    @ViewBuilder private var state: some View {
        if let value = read.value {
            ScreenList {
                if let failure = read.failure {
                    Section { StaleNotice(failure: failure, retry: retry) }
                }
                content(value)
            }
            .refreshable { await read.refresh() }
        } else if let failure = read.failure, !read.isLoading {
            LoadFailureView(failure: failure, retry: retry)
        } else {
            ProgressView("Loading…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func retry() {
        Task { await read.refresh() }
    }
}
