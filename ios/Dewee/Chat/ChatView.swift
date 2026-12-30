import DeweeCore
import DeweeFeatures
import QuickLook
import SwiftUI

/// One chat: its messages, what is happening on the server, and the composer whose draft is kept
/// per chat. Leaving this screen does not stop a reply.
struct ChatView: View {
    let store: ChatStore
    let conversation: ChatConversation
    /// The workspace's name, shown on the consent screen.
    let workspaceName: String?
    /// Gives an unsent new chat another agent.
    let chooseAgent: (String?) -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @FocusState private var composerFocused: Bool
    @State private var askingAIConsent = false
    /// An answer to a setup card that waits for the AI consent; nil when the draft waits for it.
    @State private var pendingAnswer: (@MainActor () async -> Void)?
    @State private var reported: ReportedAnswer?

    private struct ReportedAnswer: Identifiable {
        let id: String
        let report: AnswerReport
    }

    var body: some View {
        VStack(spacing: 0) {
            content
            Divider()
            ChatComposer(
                conversation: conversation, takesAttachments: store.takesAttachments, placeholder: placeholder,
                focus: $composerFocused, send: send)
        }
        .background(theme.paper)
        .navigationTitle(conversation.title.isEmpty ? String(localized: "New chat") : conversation.title)
        .navigationBarTitleDisplayMode(.inline)
        // On a wide window the list beside the chat already has the button.
        .automationControls(isShown: horizontalSizeClass != .regular)
        .task {
            if !Task.isCancelled { await conversation.open() }
        }
        .onDisappear {
            conversation.leave()
            if store.files.openingPath != nil { store.files.discard() }
        }
        .onChange(of: conversation.phase) { old, new in announce(from: old, to: new) }
        .modifier(OpenedFilePresenter(files: store.files))
        .sheet(item: $reported) { AnswerReportView(report: $0.report, supportPage: model.links.support) }
        .sheet(isPresented: $askingAIConsent) { consentQuestion }
    }

    @ViewBuilder private var content: some View {
        if conversation.transcript.messages.isEmpty && conversation.failure == nil && !conversation.historyLoaded {
            ProgressView("Loading messages…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if conversation.transcript.messages.isEmpty && conversation.failure == nil && !conversation.isRunning
            && conversation.setup.cards.isEmpty {
            ChatStartView(
                store: store, conversation: conversation, agentName: agentName, choose: chooseAgent,
                picked: { composerFocused = true })
        } else {
            ChatMessages(
                store: store, conversation: conversation, agentName: agentName ?? String(localized: "Super Agent"),
                quote: { message in
                    conversation.quote(message)
                    composerFocused = true
                },
                report: { reported = ReportedAnswer(id: $0.id, report: conversation.report(on: $0)) },
                answer: answerCard)
        }
    }

    private var agentName: String? { store.agentName(of: conversation) }

    private var placeholder: String {
        agentName.map { String(localized: "Ask \($0)…") } ?? String(localized: "Ask Super Agent…")
    }

    private var consentQuestion: some View {
        AIConsentView(
            workspaceName: workspaceName,
            processor: aiProcessor,
            allow: {
                askingAIConsent = false
                if let pending = pendingAnswer {
                    pendingAnswer = nil
                    // Only the answer goes; what is in the composer stays there.
                    conversation.allowAI()
                    Task { await pending() }
                } else {
                    conversation.allowAIAndSend()
                }
            },
            // The message stays in the composer; nothing was sent.
            decline: {
                pendingAnswer = nil
                askingAIConsent = false
            }
        )
        .presentationDetents([.large])
    }

    private func answerCard(_ answer: @escaping @MainActor () async -> Void) {
        if conversation.needsAIConsent {
            pendingAnswer = answer
            askingAIConsent = true
        } else {
            Task { await answer() }
        }
    }

    /// The processor of this chat's workspace, never of another one.
    private var aiProcessor: AIProcessor? {
        guard let open = model.shell?.open, open.workspace.id == conversation.workspaceID else { return nil }
        return open.context.capabilities.aiProcessor
    }

    private func send() {
        pendingAnswer = nil
        if conversation.needsAIConsent { askingAIConsent = true } else { conversation.send() }
    }

    private static func spoken(_ ending: ChatRunEnding) -> String {
        switch ending {
        case .completed: String(localized: "Reply finished.")
        case .cancelled: String(localized: "Reply stopped.")
        case .failed: String(localized: "The reply didn't finish.")
        case .unknown: String(localized: "The reply is no longer running.", table: "SetupCards")
        }
    }

    /// Says how a turn ended, once, instead of reading out every piece of text.
    private func announce(from old: ChatConversation.Phase, to new: ChatConversation.Phase) {
        guard new == .idle else { return }
        let sentence: String
        switch old {
        case .streaming, .following, .stopping:
            if conversation.failure != nil {
                sentence = String(localized: "The reply didn't finish.")
            } else if let ending = conversation.runEnding {
                sentence = Self.spoken(ending)
            } else if conversation.transcript.messages.last?.delivery == .stopped {
                sentence = String(localized: "Reply stopped.")
            } else if old == .streaming {
                sentence = String(localized: "Reply finished.")
            } else {
                // Followed without its stream and not told how it ended: never claimed as finished.
                sentence = String(localized: "The reply is no longer running.", table: "SetupCards")
            }
        case .uploading:
            guard let problem = conversation.attachmentProblems.first else { return }
            sentence = problem.sentence
        case .idle, .loadingHistory:
            return
        }
        AccessibilityNotification.Announcement(sentence).post()
    }
}

/// Shows a delivered file once it is here: Quick Look for what it can show safely, otherwise a page
/// from where the person can hand it on. The copy is removed as soon as it is closed.
private struct OpenedFilePresenter: ViewModifier {
    @Bindable var files: ChatFileOpener

    func body(content: Content) -> some View {
        content
            .quickLookPreview($files.previewed)
            .sheet(item: $files.handedOn) { OpenedFileView(file: $0) }
    }
}

/// The messages, followed while they grow until the person scrolls up to read.
private struct ChatMessages: View {
    let store: ChatStore
    let conversation: ChatConversation
    let agentName: String
    let quote: (ChatMessage) -> Void
    let report: (ChatMessage) -> Void
    let answer: SetupAnswerRunner

    @State private var follower = ChatScrollFollower()
    @State private var touch = ScrollTouch()
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    private static let space = "chat messages"
    private static let end = "end of the chat"

    var body: some View {
        GeometryReader { visible in
            ScrollViewReader { proxy in
                ScrollView {
                    list
                        .background { position(in: visible.size.height, proxy) }
                        .background { ScrollTouchReader(touch: touch).accessibilityHidden(true) }
                }
                .coordinateSpace(.named(Self.space))
                .scrollDismissesKeyboard(.interactively)
                .onAppear { showEnd(proxy) }
                .onChange(of: conversation.transcript) { old, new in
                    // The chat was just read, or the person sent something.
                    if old.messages.isEmpty || new.local.count > old.local.count { follower.follow() }
                    keepEnd(proxy)
                }
                .onChange(of: conversation.failure) { keepEnd(proxy) }
                .onChange(of: conversation.setup.cards) { keepEnd(proxy) }
                .onChange(of: conversation.runEnding) { keepEnd(proxy) }
                .onChange(of: visible.size.height) { keepEnd(proxy) }
                .overlay(alignment: .bottom) {
                    if !follower.isFollowing { jumpButton(proxy) }
                }
            }
        }
    }

    private var list: some View {
        LazyVStack(alignment: .leading, spacing: 16) {
            ForEach(conversation.transcript.messages) { message in
                row(message)
            }
            if conversation.phase == .following { FollowingLabel() }
            if let ending = shownEnding { RunEndingNote(ending: ending) }
            ForEach(conversation.setup.cards) { card in
                SetupCardView(card: card, setup: conversation.setup, answer: answer)
            }
            SetupCardsNotice(setup: conversation.setup)
            if let failure = conversation.failure {
                FailureBanner(
                    failure: failure, retryDate: conversation.retryDate, retry: { conversation.retry() },
                    dismiss: { conversation.dismissFailure() })
            }
            Color.clear.frame(height: 1).id(Self.end)
        }
        .padding(16)
        .frame(maxWidth: 760)
        .frame(maxWidth: .infinity)
    }

    /// An unknown end matters only when no answer is there to read.
    private var shownEnding: ChatRunEnding? {
        let ending = conversation.runEnding
        let last = conversation.transcript.messages.last
        if ending == .unknown, last?.role == .assistant, last?.delivery == .stored { return nil }
        return ending
    }

    @ViewBuilder private func row(_ message: ChatMessage) -> some View {
        switch message.role {
        case .user:
            OwnMessageRow(
                message: message, isUnsent: message.id == unsentID, sessionKey: conversation.sessionKey,
                files: store.files,
                quote: { quote(message) })
        case .assistant:
            AnswerRow(
                message: message, agentName: agentName, sessionKey: conversation.sessionKey, files: store.files,
                quote: { quote(message) }, report: { report(message) })
        }
    }

    /// The offline failure is about the last thing the person sent, and says that it never left.
    private var unsentID: ChatMessage.ID? {
        guard conversation.failure?.kind == .offline,
              let last = conversation.transcript.messages.last(where: { $0.role == .user }),
              last.delivery == .notConfirmed else { return nil }
        return last.id
    }

    private func position(in height: CGFloat, _ proxy: ScrollViewProxy) -> some View {
        GeometryReader { content in
            let frame = content.frame(in: .named(Self.space))
            Color.clear.onChange(of: frame, initial: true) { _, new in
                if follower.measured(
                    top: new.minY, bottom: new.maxY, height: height, byPerson: touch.mayBePerson) {
                    // After this layout pass; scrolling inside it is ignored.
                    Task { keepEnd(proxy) }
                }
            }
        }
    }

    /// Shows the newest text while the list follows it, but never pulls the list out of a person's hand:
    /// a reply that grows every moment would otherwise undo each slow drag before it counts.
    private func keepEnd(_ proxy: ScrollViewProxy) {
        guard follower.isFollowing else { return }
        touch.whenLetGo { if follower.isFollowing { showEnd(proxy) } }
    }

    private func showEnd(_ proxy: ScrollViewProxy) {
        proxy.scrollTo(Self.end, anchor: .bottom)
    }

    private func jumpButton(_ proxy: ScrollViewProxy) -> some View {
        Button {
            follower.follow()
            withAnimation(reduceMotion ? nil : .default) { showEnd(proxy) }
        } label: {
            jumpLabel
                .font(.callout)
                .padding(.horizontal, 16)
                .frame(minHeight: theme.minimumTouchTarget)
                .background(theme.surface, in: Capsule())
                .overlay { Capsule().stroke(theme.inkSecondary, lineWidth: 1) }
        }
        .buttonStyle(.plain)
        .foregroundStyle(theme.ink)
        .padding(.bottom, 8)
    }

    /// Large text would cover the messages, so there the arrow stands alone.
    @ViewBuilder private var jumpLabel: some View {
        let label = Label("Jump to latest", systemImage: "arrow.down")
        if typeSize.isAccessibilitySize { label.labelStyle(.iconOnly) } else { label }
    }
}

/// Whether a person may be scrolling. SwiftUI only tells this from iOS 18 on, so it is read from the
/// scroll view around the messages.
@MainActor
final class ScrollTouch {
    weak var scrollView: UIScrollView?
    private var isWaiting = false

    /// VoiceOver scrolls without a touch, so with it on any move may be a person's.
    var mayBePerson: Bool { scrollView == nil || UIAccessibility.isVoiceOverRunning || isHeld }

    private var isHeld: Bool {
        guard let scrollView else { return false }
        return scrollView.isTracking || scrollView.isDragging || scrollView.isDecelerating
    }

    /// Runs the action now, or once the list has come to rest after a touch. Calls made meanwhile are one.
    func whenLetGo(_ action: @escaping @MainActor () -> Void) {
        guard isHeld else { return action() }
        guard !isWaiting else { return }
        isWaiting = true
        Task {
            while isHeld { try? await Task.sleep(for: .milliseconds(100)) }
            isWaiting = false
            action()
        }
    }
}

struct ScrollTouchReader: UIViewRepresentable {
    let touch: ScrollTouch

    func makeUIView(context: Context) -> Probe {
        let probe = Probe()
        probe.touch = touch
        probe.isUserInteractionEnabled = false
        return probe
    }

    func updateUIView(_ probe: Probe, context: Context) {}

    final class Probe: UIView {
        var touch: ScrollTouch?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            var view = superview
            while let current = view, !(current is UIScrollView) { view = current.superview }
            touch?.scrollView = view as? UIScrollView
        }
    }
}

/// A reply this device has no stream for: started elsewhere, or its connection was cut.
private struct FollowingLabel: View {
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            ProgressView()
            Text("Still answering on the server. The reply appears here when it's done.")
                .foregroundStyle(theme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}
