import DeweeCore
import DeweeFeatures
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Runs an answer to a card, after asking for the AI consent when it is still missing.
typealias SetupAnswerRunner = @MainActor (@escaping @MainActor () async -> Void) -> Void

/// A setup card the agent showed. An open card of a kind this app can answer has its fields; any
/// other card says where it is answered.
struct SetupCardView: View {
    let card: SetupAction
    let setup: ChatSetupCards
    let answer: SetupAnswerRunner

    @Environment(\.theme) private var theme

    var body: some View {
        // The card turns to expired on its own: nothing from the server says so.
        TimelineView(.explicit([card.expiresAt.date ?? .distantFuture])) { _ in content }
    }

    private var status: SetupActionStatus { card.shownStatus(at: setup.now) }
    private var state: SetupAnswerState? { setup.answers[card.id] }
    private var isOpen: Bool { card.isOpen(at: setup.now) }
    private var asks: SetupAsk? { setup.offersAnswer(card) ? card.ask : nil }

    private var content: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            Text(verbatim: card.title)
                .font(.headline)
                .foregroundStyle(theme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if !card.body.isEmpty {
                Text(verbatim: card.body)
                    .foregroundStyle(theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let ask = asks {
                SetupCardForm(card: card, ask: ask, setup: setup, answer: answer)
            }
            if let words = card.answer {
                Text("Answer: \((words.picked + [words.text]).filter { !$0.isEmpty }.joined(separator: ", "))", tableName: "SetupCards")
                    .font(.callout)
                    .foregroundStyle(theme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if isOpen || state != nil { SetupAnswerNote(card: card, setup: setup) }
            if let handOver = setup.handOver(of: card) { handOverNote(handOver) }
            if isOpen, asks == nil { readOnlyNote }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .boxed()
        .accessibilityElement(children: .contain)
    }

    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { kindLabel; statusLabel }
            VStack(alignment: .leading, spacing: 2) { kindLabel; statusLabel }
        }
        .font(.footnote)
        .foregroundStyle(theme.inkSecondary)
        .accessibilityElement(children: .combine)
    }

    private var kindLabel: some View { Text(Self.kind(card.kind), tableName: "SetupCards") }

    private var statusLabel: some View {
        Label {
            Text(statusWord, tableName: "SetupCards")
        } icon: {
            Image(systemName: statusImage).accessibilityHidden(true)
        }
    }

    private var statusWord: LocalizedStringKey {
        if isOpen, card.kind.isInformation { return "In progress" }
        switch status {
        case .pending: return "Waiting for you"
        case .resolved: return "Done"
        case .cancelled: return "Cancelled"
        case .expired: return "Expired"
        case .failed: return "Didn't succeed"
        case .unknown: return "Status unknown"
        }
    }

    private var statusImage: String {
        switch status {
        case .pending: return card.kind.isInformation ? "clock" : "questionmark.circle"
        case .resolved: return "checkmark.circle"
        case .cancelled, .expired: return "minus.circle"
        case .failed: return "exclamationmark.triangle"
        case .unknown: return "questionmark.circle"
        }
    }

    /// Why this card has no fields here, and the way to it.
    @ViewBuilder private var readOnlyNote: some View {
        if case .console? = state {
            EmptyView()
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text(readOnlyReason, tableName: "SetupCards")
                    .font(.callout)
                    .foregroundStyle(theme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if !card.kind.isInformation, let url = setup.consoleURL { SetupConsoleLink(url: url) }
            }
        }
    }

    private var readOnlyReason: LocalizedStringKey {
        if card.kind.isInformation { return "Nothing here waits for you." }
        if setup.isForOwnerOnly(card) { return "Only a workspace owner or admin can answer this." }
        if card.kind == .secretRequest {
            return "This asks for a password or key. Dewee apps never take one: enter it in Dewee on the web."
        }
        return "Finish this one in Dewee on the web."
    }

    private func handOverNote(_ handOver: SetupHandOver) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                if handOver == .sending { ProgressView() }
                Text(Self.handOverWords(handOver), tableName: "SetupCards")
                    .font(.callout)
                    .foregroundStyle(theme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if handOver == .offered {
                Button {
                    answer { setup.tellAgent(card.id) }
                } label: {
                    Text("Tell the agent", tableName: "SetupCards").frame(minHeight: theme.minimumTouchTarget)
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private static func handOverWords(_ handOver: SetupHandOver) -> LocalizedStringKey {
        switch handOver {
        case .queued: "The agent gets your answer once it is free."
        case .sending: "Giving your answer to the agent…"
        case .offered: "The agent may not have your answer yet."
        case .unanswered: "The agent has your answer, but its reply didn't finish."
        }
    }

    private static func kind(_ kind: SetupActionKind) -> LocalizedStringKey {
        switch kind {
        case .choiceRequest: "Question"
        case .secretRequest: "Secure form"
        case .oauthRequest: "Sign-in"
        case .permissionRequest: "Permission request"
        case .installRequest: "Install request"
        case .uploadRequest: "File request"
        case .planReview: "Setup plan"
        case .connectionTest: "Connection test"
        case .commandPreview: "Command preview"
        case .setupProgress: "Setup progress"
        case .handoff: "Next step"
        case .supportTicketReview: "Support report"
        case .pairingRequest: "Pairing request"
        case .channelClaim: "Channel pairing"
        case .unknown: "Request from the agent"
        }
    }
}

struct SetupConsoleLink: View {
    let url: URL
    @Environment(\.theme) private var theme

    var body: some View {
        Link(destination: url) {
            Label {
                Text("Open in Dewee on the web", tableName: "SetupCards")
            } icon: {
                Image(systemName: "arrow.up.forward.square")
            }
            .frame(minHeight: theme.minimumTouchTarget)
        }
    }
}

/// What became of the last answer, and the one next step.
private struct SetupAnswerNote: View {
    let card: SetupAction
    let setup: ChatSetupCards
    @Environment(\.theme) private var theme

    var body: some View {
        switch setup.answers[card.id] {
        case nil:
            EmptyView()
        case .sending:
            progress("Sending your answer…")
        case .checking:
            progress("Checking whether your answer arrived…")
        case .unconfirmed:
            note("Dewee didn't confirm your answer, and the card is still open. You can send it again.")
        case .unverified:
            VStack(alignment: .leading, spacing: 4) {
                note("Dewee didn't confirm your answer, and the card couldn't be read again. Check before you answer.")
                Button {
                    Task { await setup.check(card.id) }
                } label: {
                    Text("Check again", tableName: "SetupCards").frame(minHeight: theme.minimumTouchTarget)
                }
                .buttonStyle(.bordered)
            }
        case .problem(let problem, let requestID, let retryAt):
            VStack(alignment: .leading, spacing: 4) {
                if case .file(let file) = problem {
                    note(verbatim: file.sentence)
                } else {
                    note(Self.words(problem))
                }
                if let retryAt, retryAt > setup.now { countdown(to: retryAt) }
                if let requestID { TechnicalDetails(requestID: requestID) }
            }
        case .console(let url):
            VStack(alignment: .leading, spacing: 8) {
                note("This one is finished in Dewee on the web.")
                if let url { SetupConsoleLink(url: url) }
            }
        }
    }

    /// Counts down the wait the server asked for.
    private func countdown(to end: Date) -> some View {
        HStack(spacing: 4) {
            Text("You can send it again in", tableName: "SetupCards")
            Text(timerInterval: min(setup.now, end)...end, countsDown: true).monospacedDigit()
        }
        .font(.footnote)
        .foregroundStyle(theme.inkSecondary)
        .accessibilityElement(children: .combine)
    }

    private func progress(_ key: LocalizedStringKey) -> some View {
        HStack(spacing: 8) {
            ProgressView()
            note(key)
        }
    }

    private func note(_ key: LocalizedStringKey) -> some View { styled(Text(key, tableName: "SetupCards")) }

    private func note(verbatim: String) -> some View { styled(Text(verbatim: verbatim)) }

    private func styled(_ text: Text) -> some View {
        text.font(.callout).foregroundStyle(theme.ink).fixedSize(horizontal: false, vertical: true)
    }

    private static func words(_ problem: SetupAnswerProblem) -> LocalizedStringKey {
        switch problem {
        case .changed: "This card changed or was answered elsewhere. Look at it again."
        case .forbidden: "The server doesn't allow you to answer this."
        case .signInAgain: "Sign out and sign in again to answer this in the app."
        case .gone: "This card is no longer available."
        case .off: "This workspace doesn't take answers in the app right now."
        case .offline: "You're offline. Nothing was sent."
        case .signedOut: "Your sign-in has ended. Sign in again to answer."
        case .rateLimited: "Too many requests. Wait a moment, then send your answer again."
        case .tooLong: "Your answer is too long. Shorten it and send it again."
        case .refused, .file: "Dewee couldn't take this answer. Check it, and leave out passwords and keys."
        }
    }
}

/// The fields a card asks for. What is typed or picked lives here, in memory only.
private struct SetupCardForm: View {
    let card: SetupAction
    let ask: SetupAsk
    let setup: ChatSetupCards
    let answer: SetupAnswerRunner

    private var isBusy: Bool {
        switch setup.answers[card.id] {
        case .sending, .checking, .unverified: return true
        default: return setup.handOver(of: card) != nil
        }
    }

    var body: some View {
        switch ask {
        case .choice(let choice):
            SetupChoiceForm(choice: choice, isBusy: isBusy) { response in send(response) }
        case .command(let command):
            SetupCommandForm(command: command, isBusy: isBusy) { response in send(response) }
        case .connectionTest(let target):
            SetupTestForm(target: target, failure: card.testFailure, isBusy: isBusy) { send(.connectionTest) }
        case .upload(let upload):
            SetupUploadForm(upload: upload, isBusy: isBusy) { files in
                let id = card.id
                answer { await setup.answer(id, files: files) }
            }
        }
    }

    private func send(_ response: SetupResponse) {
        let id = card.id
        answer { await setup.answer(id, with: response) }
    }
}

private struct SetupChoiceForm: View {
    let choice: SetupChoice
    let isBusy: Bool
    let send: (SetupResponse) -> Void

    /// Nil until the person picks, so what the card suggested shows picked.
    @State private var picked: Set<String>?
    @State private var typed = ""
    @Environment(\.theme) private var theme

    /// An option that is no longer offered is never sent.
    private var selected: [String] {
        let chosen = picked ?? Set(choice.suggested)
        return choice.options.map(\.id).filter(chosen.contains)
    }

    private var words: String { typed.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var isReady: Bool {
        (!selected.isEmpty || !words.isEmpty) && words.unicodeScalars.count <= SetupAction.maxFreeTextLength
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(choice.options) { option in row(option) }
            if choice.allowsFreeText {
                TextField(String(localized: "Your own answer", table: "SetupCards"), text: $typed, axis: .vertical)
                    .lineLimit(1...4)
                    .textFieldStyle(.plain)
                    .padding(10)
                    .frame(minHeight: theme.minimumTouchTarget)
                    .boxed(isControl: true)
                    .disabled(isBusy)
                Text("Don't type passwords or keys here.", tableName: "SetupCards")
                    .font(.footnote)
                    .foregroundStyle(theme.inkSecondary)
            }
            Button {
                // With one choice only, words of the person's own stand instead of a pick.
                send(.choice(selected: selected, freeText: words.isEmpty ? nil : words))
            } label: {
                Text("Send answer", tableName: "SetupCards").frame(minHeight: theme.minimumTouchTarget)
            }
            .buttonStyle(.borderedProminent)
            .disabled(isBusy || !isReady)
        }
    }

    private func row(_ option: SetupOption) -> some View {
        let isOn = selected.contains(option.id)
        return Button {
            if choice.allowsMany {
                var next = Set(selected)
                if isOn { next.remove(option.id) } else { next.insert(option.id) }
                picked = next
            } else {
                picked = isOn ? [] : [option.id]
            }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: symbol(isOn))
                    .foregroundStyle(isOn ? theme.accent : theme.inkSecondary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: option.label).foregroundStyle(theme.ink)
                    if !option.detail.isEmpty {
                        Text(verbatim: option.detail).font(.footnote).foregroundStyle(theme.inkSecondary)
                    }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .frame(minHeight: theme.minimumTouchTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isBusy)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func symbol(_ isOn: Bool) -> String {
        if choice.allowsMany { return isOn ? "checkmark.square.fill" : "square" }
        return isOn ? "largecircle.fill.circle" : "circle"
    }
}

private struct SetupCommandForm: View {
    let command: SetupCommand
    let isBusy: Bool
    let send: (SetupResponse) -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !command.detail.isEmpty {
                Text(verbatim: command.detail).foregroundStyle(theme.ink).fixedSize(horizontal: false, vertical: true)
            }
            Text(verbatim: command.line)
                .font(.footnote.monospaced())
                .foregroundStyle(theme.ink)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .boxed()
                .accessibilityLabel(Text("Command: \(command.line)", tableName: "SetupCards"))
            if !command.mayConfirm {
                Text("This command can't be confirmed here: the workspace's policy blocks it, or it can't be shown in full.", tableName: "SetupCards")
                    .font(.footnote)
                    .foregroundStyle(theme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { buttons }
                VStack(alignment: .leading, spacing: 8) { buttons }
            }
            .disabled(isBusy)
        }
    }

    @ViewBuilder private var buttons: some View {
        if command.mayConfirm {
            Button { send(.command(confirm: true)) } label: {
                Text("Confirm command", tableName: "SetupCards").frame(minHeight: theme.minimumTouchTarget)
            }
            .buttonStyle(.borderedProminent)
        }
        Button { send(.command(confirm: false)) } label: {
            Text("Don't run it", tableName: "SetupCards").frame(minHeight: theme.minimumTouchTarget)
        }
        .buttonStyle(.bordered)
    }
}

private struct SetupTestForm: View {
    let target: String
    let failure: String?
    let isBusy: Bool
    let run: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Checks the connection to \(target).", tableName: "SetupCards")
                .foregroundStyle(theme.ink)
                .fixedSize(horizontal: false, vertical: true)
            if let failure, !isBusy {
                Label {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("The connection test didn't pass.", tableName: "SetupCards")
                        Text(Self.why(failure), tableName: "SetupCards")
                    }
                    .font(.callout)
                    .foregroundStyle(theme.ink)
                } icon: {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(theme.warning)
                }
            }
            Button(action: run) {
                Text(failure == nil ? "Run test" : "Test again", tableName: "SetupCards")
                    .frame(minHeight: theme.minimumTouchTarget)
            }
            .buttonStyle(.borderedProminent)
            .disabled(isBusy)
        }
    }

    private static func why(_ code: String) -> LocalizedStringKey {
        switch code {
        case "target_not_found": "The item to check no longer exists."
        case "verification_failed": "The credential was rejected."
        case "model_unknown": "The model is not available with this provider."
        case "model_refused": "The provider refused this model."
        case "model_price_unknown": "This model has no known price, so the workspace spend limit blocks it."
        case "usage_limit_reached": "The workspace has reached its usage limit."
        case "provider_billing": "The provider reports no credit or quota left on this account."
        case "provider_not_ready": "This provider is turned off or not fully set up."
        case "connection_failed": "The service could not be reached."
        case "binary_not_installed": "The tool is not installed on the workstation."
        case "credential_missing": "No credential is saved yet."
        case "policy_denied": "A workspace policy does not allow this."
        case "probe_not_observed": "The test message has not arrived yet."
        case "channel_starting": "The channel is starting."
        case "channel_not_running": "The channel is not running."
        case "inbound_not_verified": "Incoming messages are not confirmed yet."
        case "check_unavailable": "This check cannot run right now."
        case "config_invalid": "The saved server settings are not valid."
        default: "Dewee on the web has the details."
        }
    }
}

private struct SetupUploadForm: View {
    let upload: SetupUpload
    let isBusy: Bool
    let send: ([ChatDraftAttachment]) -> Void

    @State private var files: [ChatDraftAttachment] = []
    @State private var problems: [String] = []
    @State private var photos: [PhotosPickerItem] = []
    @State private var choosingFiles = false
    @Environment(\.theme) private var theme

    private var room: Int { max(0, (upload.allowsMany ? ChatFileSafety.maxFilesPerMessage : 1) - files.count) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(limits, tableName: "SetupCards")
                .font(.footnote)
                .foregroundStyle(theme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if !upload.accept.isEmpty {
                Text("Accepted: \(upload.accept.joined(separator: ", "))", tableName: "SetupCards")
                    .font(.footnote)
                    .foregroundStyle(theme.inkSecondary)
            }
            ForEach(files) { file in chip(file) }
            ForEach(Array(problems.enumerated()), id: \.offset) { _, problem in
                Text(verbatim: problem).font(.footnote).foregroundStyle(theme.warning)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { buttons }
                VStack(alignment: .leading, spacing: 8) { buttons }
            }
        }
        .fileImporter(isPresented: $choosingFiles, allowedContentTypes: [.item], allowsMultipleSelection: upload.allowsMany) { result in
            guard case .success(let urls) = result else { return }
            Task { add(await ChatAttachmentReader.files(at: urls, limit: ChatFileSafety.maxFilesPerMessage)) }
        }
        .onChange(of: photos) { _, items in
            guard !items.isEmpty else { return }
            photos = []
            Task { add(await ChatAttachmentReader.photos(items)) }
        }
    }

    private var limits: LocalizedStringKey {
        let size = Int64(upload.byteLimit).formatted(.byteCount(style: .file))
        return upload.allowsMany ? "Up to 10 files, \(size) each." : "One file, up to \(size)."
    }

    @ViewBuilder private var buttons: some View {
        Button { choosingFiles = true } label: {
            Label {
                Text("Choose files", tableName: "SetupCards")
            } icon: {
                Image(systemName: "doc")
            }
            .frame(minHeight: theme.minimumTouchTarget)
        }
        .buttonStyle(.bordered)
        .disabled(isBusy || room == 0)
        PhotosPicker(selection: $photos, maxSelectionCount: max(1, room), matching: .images) {
            Label {
                Text("Choose photos", tableName: "SetupCards")
            } icon: {
                Image(systemName: "photo")
            }
            .frame(minHeight: theme.minimumTouchTarget)
        }
        .buttonStyle(.bordered)
        .disabled(isBusy || room == 0)
        Button { send(files) } label: {
            Text("Send files", tableName: "SetupCards").frame(minHeight: theme.minimumTouchTarget)
        }
        .buttonStyle(.borderedProminent)
        .disabled(isBusy || files.isEmpty)
    }

    private func chip(_ file: ChatDraftAttachment) -> some View {
        HStack(spacing: 8) {
            Image(systemName: file.kind.systemImage).accessibilityHidden(true)
            Text(verbatim: file.fileName).lineLimit(2)
            Spacer(minLength: 8)
            Button { files.removeAll { $0.id == file.id } } label: {
                Image(systemName: "xmark.circle")
                    .frame(minWidth: theme.minimumTouchTarget, minHeight: theme.minimumTouchTarget)
            }
            .buttonStyle(.borderless)
            .disabled(isBusy)
            .accessibilityLabel(Text("Remove \(file.fileName)", tableName: "SetupCards"))
        }
        .font(.callout)
        .foregroundStyle(theme.ink)
    }

    /// Takes what fits the card; each other file is named with why it was left out.
    private func add(_ chosen: ChatAttachmentReader.Chosen) {
        problems = chosen.problems.map(\.sentence)
        for file in chosen.files {
            var kind: ChatAttachmentProblem.Kind?
            if file.data.isEmpty {
                kind = .empty
            } else if file.data.count > upload.byteLimit {
                kind = .tooLarge
            } else if !upload.accepts(fileName: file.fileName, mimeType: file.mimeType) {
                kind = .typeRefused
            } else if room == 0 {
                kind = .tooMany
            }
            if let kind {
                problems.append(ChatAttachmentProblem(kind: kind, fileName: file.fileName).sentence)
            } else {
                files.append(file)
            }
        }
    }
}

/// What a chat says about its cards beside the cards themselves.
struct SetupCardsNotice: View {
    let setup: ChatSetupCards
    @Environment(\.theme) private var theme

    var body: some View {
        if setup.access == .answering {
            if let failure = setup.failure, failure.kind != .unsupported {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Dewee couldn't check for questions from the agent.", tableName: "SetupCards")
                        .foregroundStyle(theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Button { Task { await setup.refresh() } } label: {
                        Text("Try again").frame(minHeight: theme.minimumTouchTarget)
                    }
                    .buttonStyle(.bordered)
                    if let requestID = failure.requestID { TechnicalDetails(requestID: requestID) }
                }
                .font(.callout)
            }
        } else if setup.sawCard {
            VStack(alignment: .leading, spacing: 8) {
                Text(setup.access == .signInAgain
                    ? "The agent asked you something. Sign out and sign in again to answer it here."
                    : "The agent asked you something. Answer it in Dewee on the web.", tableName: "SetupCards")
                    .foregroundStyle(theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                if let url = setup.consoleURL { SetupConsoleLink(url: url) }
            }
            .font(.callout)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .boxed()
        }
    }
}

/// How a reply that was followed without its stream ended.
struct RunEndingNote: View {
    let ending: ChatRunEnding
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label {
                Text(Self.sentence(ending), tableName: "SetupCards").fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: image).accessibilityHidden(true)
            }
            if case .failed(let action) = ending, let next = Self.nextStep(action) {
                Text(next, tableName: "SetupCards").fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.footnote)
        .foregroundStyle(theme.inkSecondary)
        .accessibilityElement(children: .combine)
    }

    private var image: String {
        switch ending {
        case .completed: "checkmark.circle"
        case .cancelled: "stop.circle"
        case .failed: "exclamationmark.triangle"
        case .unknown: "questionmark.circle"
        }
    }

    static func sentence(_ ending: ChatRunEnding) -> LocalizedStringKey {
        switch ending {
        case .completed: "The reply finished."
        case .cancelled: "The reply was stopped."
        case .failed: "The reply didn't finish."
        case .unknown: "Dewee can't tell how this reply ended. Check the messages above before you ask again."
        }
    }

    /// The server's advice, for the advice this app knows.
    private static func nextStep(_ action: String?) -> LocalizedStringKey? {
        switch action {
        case "retry": "You can ask again."
        case "wait_and_retry": "Wait a moment, then ask again."
        case "start_new_chat": "Start a new chat to keep going."
        case "review_provider_settings", "contact_workspace_admin":
            "The workspace's AI provider needs attention in workspace settings."
        default: nil
        }
    }
}
