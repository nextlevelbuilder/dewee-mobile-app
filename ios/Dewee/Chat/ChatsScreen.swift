import DeweeCore
import DeweeFeatures
import SwiftUI

/// Navigation value for one open conversation.
struct ChatRoute: Hashable {
    let conversationID: String
}

/// The Chats section: the member's own chats with a new-chat action.
struct ChatsScreen: View {
    let store: ChatStore

    var body: some View {
        ChatAccessView(store: store) {
            SessionListView(store: store)
        }
    }
}

/// Reads the chats, then shows `content`; until then a designed state for every way chat can be
/// unavailable.
private struct ChatAccessView<Content: View>: View {
    let store: ChatStore
    @ViewBuilder let content: () -> Content

    var body: some View {
        state
            // The store is a new one after chat was closed and opened again.
            .task(id: ObjectIdentifier(store)) {
                if store.access == .loading { await store.load() }
            }
    }

    @ViewBuilder private var state: some View {
        switch store.access {
        case .loading:
            ProgressView("Loading chats…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .unavailable(let state):
            CapabilityUnavailableView(state: state)
        case .offline(let requestID):
            StateView(
                systemImage: "wifi.slash",
                title: "You're offline",
                message: "Check your connection, then try again. Your drafts are kept on this device.",
                requestID: requestID,
                actionTitle: "Try again",
                action: load
            )
        case .revoked(let requestID):
            StateView(
                systemImage: "lock",
                title: "Your access to this workspace ended",
                message: "Your sign-in or your role in this workspace changed. Check again, or sign out and sign in again.",
                requestID: requestID,
                actionTitle: "Check again",
                action: load
            )
        case .failed(_, let requestID):
            StateView(
                systemImage: "exclamationmark.triangle",
                title: "Chats couldn't load",
                message: "The server couldn't answer right now. Try again in a moment.",
                requestID: requestID,
                actionTitle: "Try again",
                action: load
            )
        case .ready:
            content()
        }
    }

    private func load() {
        Task { await store.load() }
    }
}

/// A chat opened from elsewhere: one of the person's chats by its key, or a new chat with an agent.
struct LinkedChatScreen: View {
    enum Target: Hashable {
        case session(key: String)
        case newChat(agentKey: String)
    }

    let store: ChatStore
    let target: Target
    let workspaceName: String
    @State private var route: ChatRoute?
    @State private var isMissing = false

    var body: some View {
        ChatAccessView(store: store) {
            if let route {
                ChatDestination(store: store, route: route, workspaceName: workspaceName)
            } else if isMissing {
                StateView(
                    systemImage: "bubble.left.and.exclamationmark.bubble.right",
                    title: "This chat can't be opened",
                    message: "The link to it isn't valid. Open your chats and start there."
                )
            } else {
                ProgressView().onAppear(perform: resolve)
            }
        }
    }

    private func resolve() {
        let conversation: ChatConversation?
        switch target {
        case .session(let key): conversation = store.conversation(sessionKey: key)
        case .newChat(let agentKey): conversation = store.newConversation(agentKey: agentKey)
        }
        route = conversation.map { ChatRoute(conversationID: $0.id) }
        isMissing = conversation == nil
    }
}

/// The screen for a route; a conversation that is gone (workspace switched) says so.
struct ChatDestination: View {
    let store: ChatStore
    let route: ChatRoute
    let workspaceName: String
    /// The new chat shown instead of the route's one after another agent was chosen.
    @State private var chosenID: String?

    var body: some View {
        if let conversation = store.conversation(id: chosenID ?? route.conversationID) {
            ChatView(
                store: store, conversation: conversation, workspaceName: workspaceName,
                chooseAgent: { chosenID = store.chooseAgent($0, for: conversation)?.id ?? chosenID }
            )
            .id(conversation.id)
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
    @Environment(ShellNavigator.self) private var navigator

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
                ScreenList {
                    if let failure = store.listFailure {
                        Section {
                            FailureBanner(failure: failure, retry: { Task { await store.refreshSessions() } })
                        }
                    }
                    Section {
                        ForEach(store.sessions) { session in
                            StepLink(step: .chat(ChatRoute(conversationID: store.conversation(for: session).id))) {
                                SessionRow(session: session, isRunning: store.isRunning(sessionKey: session.key))
                            }
                        }
                        if store.hasMoreSessions {
                            ShowMoreButton(isLoading: store.isLoadingMoreSessions) {
                                Task { await store.loadMoreSessions() }
                            }
                        }
                    }
                }
                .refreshable { await store.refreshSessions() }
            }
        }
        .toolbar {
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
        navigator.choose(.chat(ChatRoute(conversationID: conversation.id)))
    }
}

private struct SessionRow: View {
    let session: ChatSessionSummary
    let isRunning: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(session.title.isEmpty ? String(localized: "Untitled chat") : session.title)
                .font(.body.weight(.medium))
                .foregroundStyle(theme.ink)
                .lineLimit(typeSize.isAccessibilitySize ? 6 : 2)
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

/// A failure with one plain sentence, a retry when one is safe, and the request id to copy.
struct FailureBanner: View {
    let failure: ChatFailure
    /// The server asked to wait until then.
    var retryDate: Date?
    var retry: (@MainActor () -> Void)?
    /// Offered only when nothing is left to decide, so no message is lost with it.
    var dismiss: (@MainActor () -> Void)?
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
                if let retryDate {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        retryButton(wait: retryDate.timeIntervalSince(context.date), action: retry)
                    }
                } else {
                    retryButton(wait: 0, action: retry)
                }
            } else if let dismiss {
                Button(action: dismiss) {
                    Text("Dismiss").padding(.horizontal, 12).frame(minHeight: theme.minimumTouchTarget)
                }
                .buttonStyle(.bordered)
            }
            if let requestID = failure.requestID {
                TechnicalDetails(requestID: requestID)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .contain)
    }

    private func retryButton(wait: TimeInterval, action: @escaping @MainActor () -> Void) -> some View {
        Button(action: action) {
            Text(wait > 0 ? "Retry in \(Int(wait.rounded(.up))) s" : "Retry")
                .monospacedDigit()
                .padding(.horizontal, 12)
                .frame(minHeight: theme.minimumTouchTarget)
        }
        .buttonStyle(.bordered)
        .disabled(wait > 0)
    }

    static func sentence(_ kind: ChatFailure.Kind) -> LocalizedStringKey {
        switch kind {
        case .offline: "You're offline. Your message wasn't sent."
        case .accessEnded: "Your access changed, so this chat stopped."
        case .rateLimited: "Too many messages right now. Wait a moment, then retry."
        case .unknownOutcome: "The connection dropped before the reply finished. Retry to check what was saved."
        case .replyInProgress: "This chat is still answering. Your message is back in the message field; send it when the reply is done."
        case .replyFailed: "The reply couldn't be completed."
        case .startNewChat: "This chat can't continue. Start a new chat to keep going."
        case .providerSettings: "The workspace's AI provider needs attention in workspace settings."
        case .stopUnconfirmed: "The stop couldn't be confirmed. Try stopping again."
        case .historyUnavailable: "Earlier messages couldn't load."
        case .checkChats: "This chat may have started. Check your chats before sending it again."
        }
    }
}
