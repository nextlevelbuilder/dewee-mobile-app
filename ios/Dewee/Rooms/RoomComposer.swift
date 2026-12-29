import DeweeCore
import DeweeFeatures
import SwiftUI

/// What is being written in a room: to everyone or to chosen people, in answer to a message or not.
struct RoomComposer: View {
    let store: RoomsStore
    @Bindable var room: RoomConversation
    let name: String
    var focus: FocusState<Bool>.Binding

    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var choosesRecipients = false
    @State private var asksAIConsent = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            replyBanner
            if !room.isDirect { audience }
            HStack(alignment: .bottom, spacing: 4) {
                field
                sendButton
            }
            status
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: 760)
        .frame(maxWidth: .infinity)
        .background(theme.paper)
        .sheet(isPresented: $choosesRecipients) { RecipientsSheet(store: store, room: room) }
        .sheet(isPresented: $asksAIConsent) {
            AIConsentView(
                workspaceName: model.shell?.open?.workspace.displayName,
                processor: store.context.capabilities.aiProcessor,
                allow: {
                    asksAIConsent = false
                    model.consent.setAllowed(true, workspaceID: store.context.workspaceID)
                    Task { await room.send() }
                },
                decline: { asksAIConsent = false }
            )
            .presentationDetents([.large])
        }
    }

    @ViewBuilder private var replyBanner: some View {
        if let target = room.replyTarget, let feed = room.feed {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Replying to \(RoomCopy.sender(of: target, feed, store))", tableName: "Rooms")
                    .font(.footnote)
                    .foregroundStyle(theme.inkSecondary)
                    .lineLimit(2)
                Spacer(minLength: 0)
                Button { room.reply(to: nil) } label: {
                    Image(systemName: "xmark.circle.fill")
                        .frame(minWidth: theme.minimumTouchTarget, minHeight: theme.minimumTouchTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .disabled(room.isComposerLocked)
                .accessibilityLabel(Text("Cancel reply", tableName: "Rooms"))
            }
        }
    }

    private var audience: some View {
        VStack(alignment: .leading, spacing: 4) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Menu {
                        Button { room.setPrivate(false) } label: { Text("Everyone in the group", tableName: "Rooms") }
                        Button {
                            room.setPrivate(true)
                            choosesRecipients = true
                        } label: {
                            Text("Choose who can read this", tableName: "Rooms")
                        }
                    } label: {
                        chip(Label {
                            if room.isPrivate {
                                Text("Private", tableName: "Rooms")
                            } else {
                                Text("Everyone in the group", tableName: "Rooms")
                            }
                        } icon: {
                            Image(systemName: room.isPrivate ? "lock" : "person.3")
                        })
                    }
                    if room.isPrivate {
                        Button { choosesRecipients = true } label: {
                            chip(Label {
                                Text("Chosen: \(room.recipients.count)", tableName: "Rooms")
                            } icon: {
                                Image(systemName: "person.badge.plus")
                            })
                        }
                    }
                    ForEach(room.askableAgents) { agent in
                        Button {
                            room.mention(agent)
                            focus.wrappedValue = true
                        } label: {
                            chip(Text(verbatim: "@\(RoomCopy.agentName(agent))"))
                        }
                        .accessibilityLabel(Text("Ask \(RoomCopy.agentName(agent))", tableName: "Rooms"))
                    }
                }
            }
            .buttonStyle(.plain)
            .disabled(room.isComposerLocked)
            if room.isPrivate {
                Text(verbatim: privateLine)
                    .font(.footnote)
                    .foregroundStyle(theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var privateLine: String {
        let names = room.recipients.map { RoomCopy.personName($0, store) }.sorted().formatted(.list(type: .and))
        if names.isEmpty { return String(localized: "Choose at least one person. Agents won't respond.", table: "Rooms") }
        return String(localized: "Only you and \(names) can read this. Agents won't respond.", table: "Rooms")
    }

    private func chip<Content: View>(_ content: Content) -> some View {
        content
            .font(.callout)
            .foregroundStyle(theme.ink)
            .padding(.horizontal, 14)
            .frame(minHeight: theme.minimumTouchTarget)
            .boxed(Capsule(), isControl: true)
    }

    private var field: some View {
        TextField(String(localized: "Message \(name)", table: "Rooms"), text: $room.draft, axis: .vertical)
            .lineLimit(1...6)
            .textFieldStyle(.plain)
            .padding(10)
            .frame(minHeight: theme.minimumTouchTarget)
            .boxed(isControl: true)
            .focused(focus)
            .disabled(room.isComposerLocked)
            .accessibilityLabel(Text("Message", tableName: "Rooms"))
    }

    /// Redrawn every second while the server asked to wait, so it comes back by itself.
    @ViewBuilder private var sendButton: some View {
        if room.sendAllowedAt == nil {
            sendControl
        } else {
            TimelineView(.periodic(from: .now, by: 1)) { _ in sendControl }.fixedSize()
        }
    }

    private var sendControl: some View {
        Button(action: send) {
            Image(systemName: room.sendState == .unconfirmed ? "arrow.clockwise.circle.fill" : "arrow.up.circle.fill")
                .font(.title2)
                .frame(minWidth: theme.minimumTouchTarget, minHeight: theme.minimumTouchTarget)
                .contentShape(Rectangle())
        }
        .disabled(!room.canSend)
        .keyboardShortcut(.return, modifiers: .command)
        .accessibilityLabel(
            room.sendState == .unconfirmed ? Text("Check and retry", tableName: "Rooms") : Text("Send", tableName: "Rooms"))
    }

    private func send() {
        if room.sendState != .unconfirmed && room.reachesAgents
            && !model.consent.isAllowed(workspaceID: store.context.workspaceID) {
            asksAIConsent = true
        } else {
            Task { await room.send() }
        }
    }

    @ViewBuilder private var status: some View {
        if room.isTooLong {
            note(Text("This message is too long. Shorten it to send.", tableName: "Rooms"))
        }
        switch room.sendState {
        case .idle:
            EmptyView()
        case .sending:
            HStack(spacing: 8) {
                ProgressView()
                Text("Sending…", tableName: "Rooms").font(.footnote)
            }
            .accessibilityElement(children: .combine)
        case .failed(let failure):
            note(Text("Message not sent. Check the recipients and your access before sending again.", tableName: "Rooms"))
            if let requestID = failure.requestID { TechnicalDetails(requestID: requestID) }
        case .unconfirmed:
            note(Text("Delivery unconfirmed. Retry checks for it first and never sends it twice.", tableName: "Rooms"))
            discardButton
        case .conflict:
            note(Text("A different message was already sent in its place. Check the conversation and copy this text before discarding it.", tableName: "Rooms"))
            HStack {
                CopyButton(title: "Copy", text: room.draft)
                discardButton
            }
        }
    }

    private var discardButton: some View {
        Button { room.discard() } label: {
            Text("Discard message", tableName: "Rooms").frame(minHeight: theme.minimumTouchTarget)
        }
        .buttonStyle(.borderless)
    }

    private func note(_ text: Text) -> some View {
        text
            .font(.footnote)
            .foregroundStyle(theme.ink)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Who can read a private message.
private struct RecipientsSheet: View {
    let store: RoomsStore
    let room: RoomConversation
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScreenList {
                Section {
                    if room.possibleRecipients.isEmpty {
                        EmptyNote(title: "Nobody else is in this group.", table: "Rooms")
                    }
                    ForEach(room.possibleRecipients) { member in
                        PickRow(
                            name: RoomCopy.personName(member.userID, store),
                            isChosen: room.recipients.contains(member.userID)
                        ) {
                            room.toggleRecipient(member.userID)
                        }
                    }
                } footer: {
                    Text("Only chosen people can read the message. Agents won't respond.", tableName: "Rooms")
                        .footerNote()
                }
            }
            .navigationTitle(Text("Who can read this", tableName: "Rooms"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button { dismiss() } label: { Text("Done", tableName: "Rooms") }
                }
            }
        }
    }
}

/// A name that can be chosen or left out.
struct PickRow: View {
    let name: String
    let isChosen: Bool
    let toggle: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 8) {
                Text(verbatim: name).foregroundStyle(theme.ink)
                Spacer(minLength: 8)
                Image(systemName: isChosen ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isChosen ? theme.accent : theme.inkSecondary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .frame(minHeight: theme.minimumTouchTarget)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}
