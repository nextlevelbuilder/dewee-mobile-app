import DeweeCore
import DeweeFeatures
import SwiftUI

/// The Chats tab: the chats with agents, and group and direct messages where the workspace offers
/// them.
struct ChatsHome: View {
    let open: OpenWorkspace

    @Environment(AppModel.self) private var model
    @Environment(ShellNavigator.self) private var navigator
    @Environment(\.theme) private var theme

    var body: some View {
        content.safeAreaInset(edge: .top, spacing: 0) { top }
    }

    private var hasChat: Bool { open.context.capabilities.state(of: .chat).isUsable }

    private var showsRooms: Bool { open.context.hasRooms && (!hasChat || navigator.showsRooms) }

    @ViewBuilder private var content: some View {
        if showsRooms {
            RoomsList(store: open.store { RoomsStore($0) })
        } else if let chat = model.chat(in: open) {
            ChatsScreen(store: chat)
        }
    }

    @ViewBuilder private var top: some View {
        if open.context.hasRooms && hasChat {
            filter
        } else if open.context.capabilities.state(of: .collab) == .scopeRequired && model.asksAtSignIn(.collab) {
            Text("Sign out and sign in again to see group and direct messages.", tableName: "Rooms")
                .font(.footnote)
                .foregroundStyle(theme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal)
                .padding(.vertical, 8)
                .background(.bar, ignoresSafeAreaEdges: .horizontal)
        }
    }

    private var filter: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(Text("Agents", tableName: "Rooms"), rooms: false)
                chip(Text("Groups and people", tableName: "Rooms"), rooms: true)
            }
            .padding(.horizontal)
            .padding(.vertical, 6)
        }
        .background(.bar, ignoresSafeAreaEdges: .horizontal)
    }

    private func chip(_ title: Text, rooms: Bool) -> some View {
        let isChosen = showsRooms == rooms
        return Button {
            navigator.showsRooms = rooms
        } label: {
            title
                .font(.callout.weight(isChosen ? .semibold : .regular))
                .foregroundStyle(theme.ink)
                .padding(.horizontal, 14)
                .frame(minHeight: theme.minimumTouchTarget)
                .background(isChosen ? theme.accentSoft : theme.surface, in: Capsule())
                .overlay { Capsule().strokeBorder(isChosen ? theme.accent : theme.ruleStrong, lineWidth: 1) }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}
