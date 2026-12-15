import DeweeCore
import SwiftUI

/// Navigation value for one open conversation.
struct ChatRoute: Hashable {
    let conversationID: String
}

/// The signed-in Chats section: a designed state for every way chat can be unavailable, otherwise
/// the member's own chats with a new-chat action.
struct ChatsScreen: View {
    let store: ChatStore

    var body: some View {
        content
            .navigationDestination(for: ChatRoute.self) { route in
                ChatDestination(store: store, route: route)
            }
            .task {
                if store.access == .loading { await store.load() }
            }
    }

    @ViewBuilder private var content: some View {
        switch store.access {
        case .loading:
            ProgressView("Loading chats…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .noWorkspace:
            StateView(
                systemImage: "building.2",
                title: "No workspace yet",
                message: "Finish setting up your workspace on the web, then check again.",
                actionTitle: "Check again",
                action: { Task { await store.load() } }
            )
        case .unavailable(let state):
            ChatUnavailableView(state: state) { Task { await store.load() } }
        case .offline(let requestID):
            StateView(
                systemImage: "wifi.slash",
                title: "You're offline",
                message: "Check your connection, then try again. Your drafts are kept on this device.",
                requestID: requestID,
                actionTitle: "Try again",
                action: { Task { await store.load() } }
            )
        case .revoked(let requestID):
            StateView(
                systemImage: "lock",
                title: "Your access to this workspace ended",
                message: "Your sign-in or your role in this workspace changed. Check again, or sign out and sign in again.",
                requestID: requestID,
                actionTitle: "Check again",
                action: { Task { await store.load() } }
            )
        case .failed(_, let requestID):
            StateView(
                systemImage: "exclamationmark.triangle",
                title: "Chats couldn't load",
                message: "The server couldn't answer right now. Try again in a moment.",
                requestID: requestID,
                actionTitle: "Try again",
                action: { Task { await store.load() } }
            )
        case .ready:
            SessionListView(store: store)
        }
    }
}

/// One plain sentence per capability state; anything other than `on` keeps chat closed.
private struct ChatUnavailableView: View {
    let state: CapabilityState
    let checkAgain: () -> Void

    var body: some View {
        switch state {
        case .off:
            StateView(
                systemImage: "pause.circle",
                title: "Chat is turned off in this workspace",
                message: "The workspace owner can turn chat on in workspace settings.",
                actionTitle: "Check again", action: checkAgain
            )
        case .scopeRequired:
            StateView(
                systemImage: "key",
                title: "Chat needs one more permission",
                message: "Sign out and sign in again to allow chat on this device.",
                actionTitle: "Check again", action: checkAgain
            )
        case .forbidden:
            StateView(
                systemImage: "person.crop.circle.badge.xmark",
                title: "Your role doesn't include chat",
                message: "Your role in this workspace doesn't allow chat. The workspace owner can change it.",
                actionTitle: "Check again", action: checkAgain
            )
        case .unsupported:
            StateView(
                systemImage: "bubble.left.and.exclamationmark.bubble.right",
                title: "Chat isn't available on this server",
                message: "This server doesn't offer chat in the app yet. You can keep chatting on the web.",
                actionTitle: "Check again", action: checkAgain
            )
        case .unknown, .on:
            // `.on` never reaches here; an unknown state is treated as closed.
            StateView(
                systemImage: "questionmark.circle",
                title: "Chat isn't available right now",
                message: "The server reported a chat state this version of the app doesn't recognize, so chat stays off. Update the app to continue.",
                actionTitle: "Check again", action: checkAgain
            )
        }
    }
}

/// The screen for a route; a conversation that is gone (workspace switched) says so.
struct ChatDestination: View {
    let store: ChatStore
    let route: ChatRoute

    var body: some View {
        if let conversation = store.conversation(id: route.conversationID) {
            ChatView(conversation: conversation, workspaceName: store.workspace?.name)
        } else {
            StateView(
                systemImage: "bubble.left.and.exclamationmark.bubble.right",
                title: "This chat is no longer open",
                message: "Go back to your chats and open it again."
            )
        }
    }
}

private struct SessionListView: View {
    let store: ChatStore
    @State private var newChat: ChatRoute?

    var body: some View {
        Group {
            if store.sessions.isEmpty {
                StateView(
                    systemImage: "bubble.left.and.bubble.right",
                    title: "No chats yet",
                    message: "Ask your Super Agent anything to get started.",
                    actionTitle: "New chat",
                    action: openNewChat
                )
            } else {
                List {
                    if let failure = store.listFailure {
                        Section {
                            FailureBanner(failure: failure, retry: { Task { await store.refreshSessions() } })
                        }
                    }
                    Section {
                        ForEach(store.sessions) { session in
                            if let conversation = store.conversation(for: session) {
                                NavigationLink(value: ChatRoute(conversationID: conversation.id)) {
                                    SessionRow(session: session, isRunning: store.isRunning(sessionKey: session.key))
                                }
                            }
                        }
                    }
                }
                .refreshable { await store.refreshSessions() }
            }
        }
        .navigationDestination(item: $newChat) { route in
            ChatDestination(store: store, route: route)
        }
        .toolbar {
            if store.workspaces.count > 1 {
                ToolbarItem(placement: .topBarLeading) {
                    WorkspaceMenu(store: store)
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Button(action: openNewChat) {
                    Label("New chat", systemImage: "square.and.pencil")
                }
                .accessibilityLabel(Text("New chat"))
            }
        }
    }

    private func openNewChat() {
        guard let conversation = store.newConversation() else { return }
        newChat = ChatRoute(conversationID: conversation.id)
    }
}

private struct SessionRow: View {
    let session: ChatSessionSummary
    let isRunning: Bool
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(session.title.isEmpty ? String(localized: "Untitled chat") : session.title)
                .font(.body.weight(.medium))
                .foregroundStyle(theme.ink)
                .lineLimit(2)
            HStack(spacing: 6) {
                if isRunning {
                    ProgressView().controlSize(.mini)
                    Text("Working…")
                } else if let date = session.updatedDate {
                    Text(date, format: .relative(presentation: .named))
                }
            }
            .font(.footnote)
            .foregroundStyle(theme.inkSecondary)
        }
        .frame(minHeight: theme.minimumTouchTarget, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct WorkspaceMenu: View {
    let store: ChatStore

    var body: some View {
        Menu {
            ForEach(store.workspaces) { workspace in
                Button {
                    Task { await store.selectWorkspace(workspace.id) }
                } label: {
                    if workspace.id == store.workspace?.id {
                        Label(workspace.name ?? String(localized: "Workspace"), systemImage: "checkmark")
                    } else {
                        Text(workspace.name ?? String(localized: "Workspace"))
                    }
                }
            }
        } label: {
            Label(store.workspace?.name ?? String(localized: "Workspace"), systemImage: "building.2")
        }
        .accessibilityLabel(Text("Switch workspace"))
    }
}

/// A failure with one plain sentence, a retry when one is safe, and the request id to copy.
struct FailureBanner: View {
    let failure: ChatFailure
    var retry: (() -> Void)?
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text(Self.sentence(failure.kind))
                    .font(.callout)
                    .foregroundStyle(theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "exclamationmark.circle").foregroundStyle(theme.warning)
            }
            if failure.canRetry, let retry {
                Button(action: retry) {
                    Text("Retry").frame(minHeight: theme.minimumTouchTarget)
                }
                .buttonStyle(.bordered)
            }
            if let requestID = failure.requestID {
                RequestIDLabel(requestID: requestID)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .contain)
    }

    static func sentence(_ kind: ChatFailure.Kind) -> LocalizedStringKey {
        switch kind {
        case .offline: "You're offline. Your message wasn't sent."
        case .accessEnded: "Your access changed, so this chat stopped."
        case .rateLimited: "Too many messages right now. Wait a moment, then retry."
        case .unknownOutcome: "The connection dropped before the reply finished. Retry to check what was saved."
        case .replyFailed: "The reply couldn't be completed."
        case .startNewChat: "This chat can't continue. Start a new chat to keep going."
        case .providerSettings: "The workspace's AI provider needs attention in workspace settings."
        case .stopUnconfirmed: "The stop couldn't be confirmed. Try stopping again."
        case .historyUnavailable: "Earlier messages couldn't load."
        case .checkChats: "This chat may have started. Check your chats before sending it again."
        }
    }
}
