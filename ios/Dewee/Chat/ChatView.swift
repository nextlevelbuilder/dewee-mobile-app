import DeweeCore
import SwiftUI

/// One chat: its messages (Markdown and code), a failure with retry and request id, and the
/// composer whose draft is kept per chat. Leaving this screen does not stop a reply.
struct ChatView: View {
    @Bindable var conversation: ChatConversation
    @Environment(\.theme) private var theme
    @FocusState private var composerFocused: Bool
    @State private var askingAIConsent = false
    /// The workspace's name, shown on the consent screen.
    var workspaceName: String?

    var body: some View {
        VStack(spacing: 0) {
            messages
            Divider()
            composer
        }
        .background(theme.paper)
        .navigationTitle(conversation.title.isEmpty ? String(localized: "New chat") : conversation.title)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if !conversation.historyLoaded { await conversation.loadHistory() }
        }
        .sheet(isPresented: $askingAIConsent) {
            AIConsentView(
                workspaceName: workspaceName,
                allow: {
                    askingAIConsent = false
                    conversation.allowAIAndSend()
                },
                decline: {
                    // The message stays in the composer; nothing was sent.
                    askingAIConsent = false
                }
            )
            .presentationDetents([.large])
        }
    }

    @ViewBuilder private var messages: some View {
        let items = conversation.transcript.messages
        if items.isEmpty && conversation.phase == .loadingHistory {
            ProgressView("Loading messages…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if items.isEmpty && conversation.failure == nil {
            StateView(
                systemImage: "sparkles",
                title: "Ask your Super Agent",
                message: "Describe what you need in your own words. Replies appear here, and you can stop one at any time."
            )
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(items) { message in
                            MessageRow(message: message)
                                .id(message.id)
                        }
                        if let failure = conversation.failure {
                            FailureBanner(failure: failure, retry: { conversation.retry() })
                                .id("failure")
                        }
                    }
                    .padding(16)
                }
                .onChange(of: items.last?.content) {
                    if let last = items.last { proxy.scrollTo(last.id, anchor: .bottom) }
                }
                .onChange(of: items.count) {
                    if let last = items.last { proxy.scrollTo(last.id, anchor: .bottom) }
                }
            }
        }
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("Ask Super Agent…", text: $conversation.draft, axis: .vertical)
                .lineLimit(1...6)
                .textFieldStyle(.plain)
                .padding(10)
                .background(theme.surface, in: RoundedRectangle(cornerRadius: 12))
                .focused($composerFocused)
                .accessibilityLabel(Text("Message"))
            if conversation.isRunning {
                Button {
                    conversation.stop()
                } label: {
                    Image(systemName: "stop.circle.fill")
                        .font(.title2)
                        .frame(minWidth: theme.minimumTouchTarget, minHeight: theme.minimumTouchTarget)
                }
                .disabled(conversation.phase == .stopping)
                .accessibilityLabel(Text("Stop reply"))
            } else {
                Button {
                    if conversation.needsAIConsent {
                        askingAIConsent = true
                    } else {
                        conversation.send()
                    }
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.title2)
                        .frame(minWidth: theme.minimumTouchTarget, minHeight: theme.minimumTouchTarget)
                }
                .disabled(!conversation.canSend)
                .keyboardShortcut(.return, modifiers: .command)
                .accessibilityLabel(Text("Send"))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(theme.paper)
    }
}

private struct MessageRow: View {
    let message: ChatMessage
    @Environment(\.theme) private var theme

    var body: some View {
        switch message.role {
        case .user:
            HStack {
                Spacer(minLength: 48)
                VStack(alignment: .trailing, spacing: 4) {
                    Text(message.content)
                        .font(.body)
                        .foregroundStyle(theme.ink)
                        .textSelection(.enabled)
                        .padding(12)
                        .background(theme.surface, in: RoundedRectangle(cornerRadius: 14))
                    deliveryNote
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text("You: \(message.content)"))
            .accessibilityValue(deliveryAccessibilityValue)
        case .assistant:
            VStack(alignment: .leading, spacing: 4) {
                if message.content.isEmpty && message.delivery == .streaming {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Working…").foregroundStyle(theme.inkSecondary)
                    }
                    .accessibilityElement(children: .combine)
                } else {
                    MarkdownText(text: message.content)
                }
                deliveryNote
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text("Super Agent"))
        }
    }

    /// The delivery note for VoiceOver: the explicit label above replaces the combined children,
    /// so the note is read as the value instead.
    private var deliveryAccessibilityValue: Text {
        switch message.delivery {
        case .stopped: Text("Stopped")
        case .notConfirmed: Text("Not confirmed")
        case .stored, .sent, .streaming: Text(verbatim: "")
        }
    }

    @ViewBuilder private var deliveryNote: some View {
        switch message.delivery {
        case .stopped:
            Text("Stopped").font(.footnote).foregroundStyle(theme.inkSecondary)
        case .notConfirmed:
            Text("Not confirmed").font(.footnote).foregroundStyle(theme.warning)
        case .stored, .sent, .streaming:
            EmptyView()
        }
    }
}
