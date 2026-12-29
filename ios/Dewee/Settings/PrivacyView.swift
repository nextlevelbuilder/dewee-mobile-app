import DeweeCore
import SwiftUI

/// What leaves the device when the person chats, and their AI choice per workspace. The Gateway
/// still decides what a model may receive; this screen only records the person's own answer.
struct PrivacyView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScreenList {
            Section {
                Text(AIConsentView.explanation)
                    .fixedSize(horizontal: false, vertical: true)
                if let open = model.shell?.open, let processor = open.context.capabilities.aiProcessor {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: open.workspace.displayName).font(.subheadline.weight(.semibold))
                        AIProcessorNames(processor: processor)
                    }
                }
            }
            if let shell = model.shell, !shell.workspaces.isEmpty {
                Section {
                    ForEach(shell.workspaces) { workspace in
                        Toggle(isOn: binding(for: workspace.id)) {
                            Text(workspace.displayName)
                        }
                        .frame(minHeight: 44)
                    }
                } header: {
                    Text("Let Super Agent read my messages")
                } footer: {
                    Text("When this is off, nothing you type is sent; Dewee asks again before your next message.").footerNote()
                }
            }
            if let privacy = model.links.privacy {
                Section {
                    Link("Privacy policy", destination: privacy)
                        .frame(minHeight: 44)
                }
            }
        }
        .navigationTitle("Privacy and AI")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func binding(for workspaceID: String) -> Binding<Bool> {
        Binding(
            get: { model.consent.isAllowed(workspaceID: workspaceID) },
            set: { model.consent.setAllowed($0, workspaceID: workspaceID) }
        )
    }
}
