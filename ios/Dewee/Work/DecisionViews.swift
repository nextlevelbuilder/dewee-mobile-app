import DeweeCore
import DeweeFeatures
import SwiftUI

/// One request on screen: loading, failure, stale content, what became of the answer, pull to refresh,
/// and a new read each time the workspace was refreshed. `content` gets the time, since a request can
/// run out while it is open.
struct DecisionList<Subject, Answer, Content: View>: View
where Subject: Equatable & Sendable, Answer: Equatable & Sendable & AnswerCopy {
    let open: OpenWorkspace
    let review: DecisionReview<Subject, Answer>
    @ViewBuilder let content: (Subject, Date) -> Content

    private struct Turn: Equatable {
        let refreshes: Int
        let review: ObjectIdentifier
    }

    var body: some View {
        state
            .task(id: Turn(refreshes: open.refreshCount, review: ObjectIdentifier(review))) { await review.refresh() }
            .onChange(of: review.result) { _, result in
                guard let result else { return }
                let message = result.message(for: review.answered, canSendAgain: review.canSendAgain)
                AccessibilityNotification.Announcement(String(localized: message)).post()
            }
    }

    @ViewBuilder private var state: some View {
        if let subject = review.subject {
            TimelineView(.periodic(from: .now, by: 15)) { timeline in
                ScreenList {
                    if review.sending != nil || review.result != nil {
                        Section { DecisionNotice(review: review) }
                    }
                    if let failure = review.failure {
                        Section { StaleNotice(failure: failure, retry: retry) }
                    }
                    content(subject, timeline.date)
                }
            }
            .refreshable { await review.refresh() }
        } else if let failure = review.failure, !review.isLoading {
            LoadFailureView(failure: failure, retry: retry)
        } else {
            ProgressView("Loading…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func retry() {
        Task { await review.refresh() }
    }
}

/// What became of the last answer, with the next step when there is one.
private struct DecisionNotice<Subject, Answer>: View
where Subject: Equatable & Sendable, Answer: Equatable & Sendable & AnswerCopy {
    let review: DecisionReview<Subject, Answer>
    @Environment(\.theme) private var theme

    var body: some View {
        if review.isChecking {
            waiting("Couldn't confirm what happened. Checking…")
        } else if review.sending != nil {
            waiting("Sending… Nothing counts as done until the server confirms it.")
        } else if let result = review.result {
            outcome(result)
        }
    }

    private func waiting(_ text: LocalizedStringKey) -> some View {
        HStack(spacing: 12) {
            ProgressView()
            Text(text)
                .foregroundStyle(theme.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(minHeight: theme.minimumTouchTarget)
        .accessibilityElement(children: .combine)
    }

    private func outcome(_ result: DecisionResult) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text(result.message(for: review.answered, canSendAgain: review.canSendAgain))
                    .foregroundStyle(theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: result.systemImage)
                    .foregroundStyle(result.outcome == .resolved ? theme.accent : theme.warning)
            }
            nextStep(result)
            if result.outcome != .resolved, let requestID = result.requestID {
                RequestIDLabel(requestID: requestID)
            }
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private func nextStep(_ result: DecisionResult) -> some View {
        if review.hasChanged {
            step("Review again") { review.reviewAgain() }
        } else if result.outcome == .unknown {
            if review.canSendAgain {
                step("Send again") { Task { await review.sendAgain() } }
            }
            step("Check again") { Task { await review.checkOutcome() } }
        }
    }

    private func step(_ title: LocalizedStringKey, _ action: @escaping @MainActor () -> Void) -> some View {
        Button(action: action) {
            Text(title).frame(minHeight: theme.minimumTouchTarget)
        }
        .buttonStyle(.borderless)
    }
}

/// A name and its value: side by side, and one above the other at large text sizes.
struct FactRow: View {
    let name: Text
    let value: Text
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.theme) private var theme

    init(_ name: LocalizedStringKey, _ value: Text) {
        self.name = Text(name)
        self.value = value
    }

    /// - Parameter name: a name the server sent, shown as it is.
    init(verbatim name: String, _ value: Text) {
        self.name = Text(verbatim: name)
        self.value = value
    }

    var body: some View {
        layout {
            name.foregroundStyle(theme.inkSecondary)
            if !typeSize.isAccessibilitySize { Spacer(minLength: 8) }
            value
                .foregroundStyle(theme.ink)
                .multilineTextAlignment(typeSize.isAccessibilitySize ? .leading : .trailing)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .accessibilityElement(children: .combine)
    }

    private var layout: AnyLayout {
        typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
    }
}

/// A sentence that explains why something is not offered.
struct ExplanationRow: View {
    let text: LocalizedStringResource
    var systemImage = "info.circle"
    @Environment(\.theme) private var theme

    var body: some View {
        Label {
            Text(text)
                .foregroundStyle(theme.ink)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: systemImage).foregroundStyle(theme.warning)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A full-width button of a decision, large enough to hit on purpose.
struct DecisionButton: View {
    let title: LocalizedStringKey
    let isEnabled: Bool
    var role: ButtonRole?
    let action: @MainActor () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        Button(role: role, action: action) {
            Text(title)
                .font(.body.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: theme.minimumTouchTarget)
        }
        .disabled(!isEnabled)
    }
}

/// Asks for the reason that goes with a refusal. Nothing is sent before the person taps send here.
struct ReasonSheet: View {
    let title: LocalizedStringKey
    let explanation: LocalizedStringKey
    let sendTitle: LocalizedStringKey
    let limit: Int
    let send: (String) -> Void

    @State private var text = ""
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.theme) private var theme

    private static let quickReasons: [LocalizedStringResource] = [
        "Wrong target", "Too risky", "Not needed now", "Needs more detail",
    ]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(explanation)
                }
                Section {
                    quickReasons
                    TextField("Say why, so the agent can do better", text: $text, axis: .vertical)
                        .lineLimit(3...8)
                } header: {
                    Text("Reason")
                } footer: {
                    if text.utf16.count > limit {
                        Text("Keep it under \(limit) characters.").footerNote()
                    }
                }
            }
            // Always in reach: half a sheet, or the keyboard, would leave it below the fold.
            .safeAreaInset(edge: .bottom) {
                sendButton
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .background(.bar)
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .sheetHeights()
        // Opaque, so nothing behind the question reads as part of it.
        .presentationBackground(Color(uiColor: .systemGroupedBackground))
    }

    private var quickReasons: some View {
        LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: typeSize.isAccessibilitySize ? 1 : 2),
            alignment: .leading, spacing: 8
        ) {
            ForEach(Self.quickReasons.indices, id: \.self) { index in
                Button {
                    text = String(localized: Self.quickReasons[index])
                } label: {
                    Text(Self.quickReasons[index])
                        .frame(maxWidth: .infinity, minHeight: theme.minimumTouchTarget)
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private var sendButton: some View {
        let reason = DecisionText.prepared(text, limit: limit)
        return DecisionButton(title: sendTitle, isEnabled: reason != nil, role: .destructive) {
            guard let reason else { return }
            dismiss()
            send(reason)
        }
        .filledButton(destructive: true)
    }
}
