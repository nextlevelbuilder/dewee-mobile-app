import DeweeCore
import DeweeFeatures
import SwiftUI

/// The people, places and things the workspace's knowledge names.
struct EntitiesScreen: View {
    let open: OpenWorkspace
    @State private var text = ""
    @State private var read: LiveRead<KnowledgeEntityList>?

    var body: some View {
        ScreenList {
            Section {
                if let read {
                    LiveReadRows(read: read) { list in
                        if list.entities.items.isEmpty {
                            NoteRow(title: text.isEmpty
                                ? activityText("Nothing is named yet")
                                : activityText("No matching names"))
                        }
                        ForEach(Array(list.entities.items.enumerated()), id: \.offset) { _, entity in
                            NoteRow(title: entity.name?.plainLine ?? activityText("Unnamed"), message: detail(entity))
                        }
                    }
                } else {
                    ProgressView(activityText("Loading…")).frame(maxWidth: .infinity, minHeight: 44)
                }
            }
        }
        .searchable(text: $text, prompt: Text(verbatim: activityText("Search names")))
        .refreshable { await read?.refresh() }
        .task(id: text) { await find(text) }
        .navigationTitle(activityText("People, places and things"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func find(_ query: String) async {
        if !query.isEmpty { try? await Task.sleep(for: .milliseconds(350)) }
        guard !Task.isCancelled else { return }
        let trimmed = String(query.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
        let next = LiveRead<KnowledgeEntityList>(open.context) {
            try await $0.relay.knowledgeEntities(
                workspaceID: $0.workspaceID, query: trimmed.isEmpty ? nil : trimmed, limit: 50, tokens: $0.tokens)
        }
        read = next
        await next.refresh()
    }

    private func detail(_ entity: KnowledgeEntity) -> String? {
        let parts = [entity.type?.plainLine, entity.description?.plainLine].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
