import DeweeCore
import DeweeFeatures
import SwiftUI
import UIKit

/// One message: who, when, for whom, the text, and what can be done with it.
struct RoomMessageRow: View {
    let store: RoomsStore
    let room: RoomConversation
    let feed: RoomFeed
    let message: RoomMessage
    let reply: () -> Void

    @Environment(ShellNavigator.self) private var navigator
    @Environment(\.theme) private var theme

    private var isOwn: Bool {
        message.sender == .human && message.senderUserID != nil && message.senderUserID == store.directory?.selfUserID
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            header
            if message.isRemoved {
                Text("This message was removed.", tableName: "Rooms")
                    .foregroundStyle(theme.inkSecondary)
            } else {
                if message.replyToID != nil { quoted }
                text
                actions
            }
        }
        .padding(isOwn ? 12 : 0)
        .background(isOwn ? theme.accentSoft : Color.clear, in: RoundedRectangle(cornerRadius: 14))
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: RoomCopy.sender(of: message, feed, store))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(theme.ink)
            HStack(spacing: 6) {
                if message.sender == .agent { Text("Agent", tableName: "Rooms") }
                if message.isPrivate {
                    Label { Text("Private", tableName: "Rooms") } icon: { Image(systemName: "lock") }
                        .labelStyle(InlineLabelStyle())
                }
                if message.isPrivate, let phase = message.phase, phase != "accepted" {
                    Text(verbatim: RoomCopy.phase(phase))
                }
                Text(message.createdAt, format: .dateTime.day().month().hour().minute())
            }
            .font(.footnote)
            .foregroundStyle(theme.inkSecondary)
        }
        .accessibilityElement(children: .combine)
    }

    private var quoted: some View {
        Text(verbatim: quotedLine)
            .font(.footnote)
            .foregroundStyle(theme.inkSecondary)
            .lineLimit(2)
    }

    private var quotedLine: String {
        guard let parent = feed.messages.first(where: { $0.id == message.replyToID }) else {
            return String(localized: "Reply to an earlier message", table: "Rooms")
        }
        if parent.isRemoved { return String(localized: "This message was removed.", table: "Rooms") }
        let name = RoomCopy.sender(of: parent, feed, store)
        return "\(name): \(ChatText.copied(parent.body).plainLine)"
    }

    /// An agent's public messages only say how its run goes; the answer goes privately to who asked.
    private var shownBody: String {
        if let phase = message.phase, message.sender == .agent, !message.isPrivate {
            return phase == "completed"
                ? String(localized: "Sent the result privately to the requester.", table: "Rooms")
                : RoomCopy.phase(phase)
        }
        if message.phase == "accepted" { return RoomCopy.phase("accepted") }
        return message.body
    }

    private var text: some View {
        // Untrusted text: the same rules as an agent's answer in a chat.
        MarkdownText(text: shownBody)
    }

    @ViewBuilder private var actions: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                if message.mayBeRepliedTo && room.mayPost && !room.isComposerLocked {
                    Button(action: reply) { actionLabel(Text("Reply", tableName: "Rooms")) }
                }
                Button {
                    UIPasteboard.general.string = ChatText.copied(shownBody)
                    AccessibilityNotification.Announcement(String(localized: "Copied")).post()
                } label: {
                    Image(systemName: "doc.on.doc")
                        .frame(minWidth: theme.minimumTouchTarget, minHeight: theme.minimumTouchTarget)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(Text("Copy message", tableName: "Rooms"))
            }
            if message.isPrivate && message.sender == .agent { results }
        }
        .buttonStyle(.borderless)
        .font(.callout)
    }

    @ViewBuilder private var results: some View {
        if let task = message.taskID {
            if room.mayAccept(message) {
                Button {
                    Task { await room.accept(message) }
                } label: {
                    actionLabel(Text("Accept result", tableName: "Rooms"))
                }
                .disabled(room.acceptStates[task] == .sending)
                if room.acceptStates[task] == .failed {
                    Text("Acceptance wasn't confirmed. Check for a receipt before trying again.", tableName: "Rooms")
                        .font(.footnote)
                        .foregroundStyle(theme.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else if message.phase == "completed" && room.hasAccepted(task) {
                Label { Text("Result accepted", tableName: "Rooms") } icon: { Image(systemName: "checkmark") }
                    .labelStyle(InlineLabelStyle())
                    .font(.footnote)
                    .foregroundStyle(theme.inkSecondary)
            }
            if store.context.capabilities.state(of: .work).isUsable {
                Button { navigator.open(.task(id: task)) } label: {
                    actionLabel(Text("Open task", tableName: "Rooms"))
                }
            }
        }
        if let approval = message.approvalID, store.context.capabilities.state(of: .work).isUsable {
            Button { navigator.open(.interaction(id: approval)) } label: {
                actionLabel(Text("Review in Inbox", tableName: "Rooms"))
            }
        }
    }

    private func actionLabel(_ text: Text) -> some View {
        text.frame(minHeight: theme.minimumTouchTarget).contentShape(Rectangle())
    }
}
