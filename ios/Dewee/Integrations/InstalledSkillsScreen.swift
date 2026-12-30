import DeweeCore
import DeweeFeatures
import SwiftUI

/// The skills installed for the workspace. Read-only.
struct InstalledSkillsScreen: View {
    let open: OpenWorkspace

    var body: some View {
        LiveReadView(open: open, read: LiveRead<InstalledList>(open.context) {
            try await $0.relay.installedSkills(workspaceID: $0.workspaceID, tokens: $0.tokens)
        }) { list in
            Section {
                if list.items.items.isEmpty, list.items.unreadableCount == 0, !list.isPartial {
                    NoteRow(
                        title: dataText("No skills installed"),
                        message: dataText("Skills teach agents how to do a task. Add them in Dewee on the web."))
                }
                ForEach(Array(list.items.items.enumerated()), id: \.offset) { _, item in
                    NoteRow(title: item.name.plainLine, message: detail(item))
                }
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: dataText("Install and change skills in Dewee on the web."))
                    if list.isPartial || list.items.unreadableCount > 0 {
                        Text(verbatim: dataText("Some aren't shown here. See all of them in Dewee on the web."))
                    }
                }
                .footerNote()
            }
        }
    }

    private func detail(_ item: InstalledItem) -> String {
        let status = switch item.status {
        case "active": dataText("Ready")
        case "disabled": dataText("Turned off")
        case "missing_dependencies": dataText("Missing something it needs")
        default: dataText("Status unknown")
        }
        let version = item.version.plainLine
        return version.isEmpty ? status : dataText("\(status) · version \(version)")
    }
}
