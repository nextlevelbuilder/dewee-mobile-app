import DeweeCore
import DeweeFeatures
import SwiftUI

/// What a search field asked for, and of which store, so a repeat of the same is not sent again.
struct SearchKey: Equatable {
    let store: ObjectIdentifier
    let text: String
}

/// The documents the person may read, by who they are for, and a search over all of them.
struct KnowledgeScreen: View {
    let open: OpenWorkspace
    @State private var text = ""
    @State private var searched: SearchKey?
    @State private var isAdding = false
    @Environment(AppModel.self) private var model

    var body: some View {
        let adding = open.store { KnowledgeAddStore($0) }
        Group {
            if mayAdd, !open.context.capabilities.state(of: .knowledge).isUsable {
                // Adding is open to someone who may not read the documents.
                ScreenList {
                    Section {
                        EmptyNote(
                            title: "You can add documents here",
                            message: "Reading the documents needs access that you don't have in this workspace."
                        )
                        addButton
                    }
                }
            } else if open.context.capabilities.documentCreate == .scopeRequired,
                      open.context.capabilities.state(of: .knowledge) == .forbidden {
                ScreenList {
                    Section {
                        ExplanationRow(
                            text: model.asksAtSignIn(.knowledgeWrite)
                                ? "Sign out and sign in again to add documents."
                                : "This isn't included in this sign-in. You can use it in Dewee on the web.")
                    }
                }
            } else {
                browser(adding)
            }
        }
        .toolbar {
            if mayAdd {
                ToolbarItem(placement: .primaryAction) {
                    Button { isAdding = true } label: { Label("Add document", systemImage: "plus") }
                }
            }
        }
        .sheet(isPresented: $isAdding) { KnowledgeAddSheet(store: adding, open: open) }
    }

    private var mayAdd: Bool { open.context.capabilities.documentCreate.isUsable }

    private var addButton: some View {
        Button { isAdding = true } label: {
            Label("Add document", systemImage: "plus").frame(minHeight: 44)
        }
    }

    private func browser(_ adding: KnowledgeAddStore) -> some View {
        let store = open.store { KnowledgeStore($0) }
        let key = SearchKey(store: ObjectIdentifier(store), text: text)
        return ScreenList {
            if open.context.capabilities.documentCreate == .scopeRequired, model.asksAtSignIn(.knowledgeWrite) {
                Section { ExplanationRow(text: "Sign out and sign in again to add documents.") }
            }
            if case .idle = store.search {
                KnowledgeList(store: store, add: mayAdd ? { isAdding = true } : nil)
            } else {
                KnowledgeMatches(store: store)
            }
        }
        .searchable(text: $text, prompt: Text("Search documents"))
        .refreshable { await readAgain(store) }
        .task(id: ObjectIdentifier(store)) {
            if store.phase == .loading { await store.refresh() }
        }
        .task(id: key) { await find(key, store) }
        .onChange(of: adding.addedCount) { _, _ in Task { await store.refresh() } }
    }

    private func readAgain(_ store: KnowledgeStore) async {
        if case .idle = store.search { await store.refresh() } else { await store.findAgain() }
    }

    private func find(_ key: SearchKey, _ store: KnowledgeStore) async {
        if key == searched, store.search != .searching { return }
        if !key.text.isEmpty { try? await Task.sleep(for: .milliseconds(350)) }
        guard !Task.isCancelled else { return }
        await store.find(key.text)
        if !Task.isCancelled { searched = key }
    }
}

private struct KnowledgeList: View {
    let store: KnowledgeStore
    /// Nil when the person may not add a document.
    let add: (() -> Void)?

    var body: some View {
        Section {
            Picker("Show", selection: filter) {
                Text("All documents").tag(KnowledgeFilter?.none)
                ForEach(KnowledgeFilter.allCases, id: \.self) { filter in
                    Text(filter.label).tag(KnowledgeFilter?.some(filter))
                }
            }
            .frame(minHeight: 44)
        }
        if let failure = store.staleFailure {
            Section { StaleNotice(failure: failure, retry: refresh) }
        }
        Section {
            NavigationLink(value: ShellStep.more(.activity(.entities))) {
                Label { Text(verbatim: activityText("People, places and things")) } icon: { Image(systemName: "person.3") }
                    .frame(minHeight: 44)
            }
        }
        Section {
            documents
        } footer: {
            if store.hasUnreadable {
                Text("Some documents can't be shown in this version of the app.").footerNote()
            }
        }
    }

    @ViewBuilder private var documents: some View {
        switch store.phase {
        case .loading:
            ProgressView("Loading…").frame(maxWidth: .infinity, minHeight: 44)
        case .failed(let failure):
            SectionFailure(failure: failure, retry: refresh)
        case .loaded:
            if store.documents.isEmpty, !store.hasMore, !store.hasUnreadable {
                empty
            }
            ForEach(store.documents) { DocumentLink(document: $0) }
            if store.hasMore {
                ShowMoreButton(isLoading: store.isLoadingMore) { Task { await store.loadMore() } }
            }
        }
    }

    @ViewBuilder private var empty: some View {
        if store.filter == nil {
            EmptyNote(
                title: "No documents yet",
                message: "Documents your workspace adds to Knowledge appear here once you may read them."
            )
            if let add {
                Button(action: add) {
                    Label("Add document", systemImage: "plus").frame(minHeight: 44)
                }
            }
        } else {
            EmptyNote(title: "No documents for this filter.")
        }
    }

    private var filter: Binding<KnowledgeFilter?> {
        Binding(get: { store.filter }, set: { filter in Task { await store.show(filter) } })
    }

    private func refresh() {
        Task { await store.refresh() }
    }
}

private struct KnowledgeMatches: View {
    let store: KnowledgeStore

    var body: some View {
        switch store.search {
        case .idle:
            EmptyView()
        case .tooLong:
            EmptyNote(
                title: "This search is too long",
                message: "Search for at most \(KnowledgeStore.longestQuery) characters."
            )
        case .searching:
            ProgressView("Searching…").frame(maxWidth: .infinity, minHeight: 44)
        case .failed(let failure):
            SectionFailure(failure: failure) { Task { await store.findAgain() } }
        case .found(let documents, let hasUnreadable):
            Section {
                if documents.isEmpty, !hasUnreadable {
                    EmptyNote(
                        title: "No matching documents",
                        message: "Try other words. Search looks through every document you may read."
                    )
                }
                ForEach(documents) { DocumentLink(document: $0) }
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    if store.mayHaveMoreMatches {
                        Text("These are the best matches. There may be more; use more words to narrow them down.").footerNote()
                    }
                    if hasUnreadable {
                        Text("Some documents can't be shown in this version of the app.").footerNote()
                    }
                }
            }
        }
    }
}

private struct DocumentLink: View {
    let document: KnowledgeDocument
    @Environment(\.theme) private var theme

    var body: some View {
        NavigationLink(value: ShellStep.more(.document(id: document.id))) {
            VStack(alignment: .leading, spacing: 4) {
                Text(document.displayTitle)
                    .font(.body.weight(.medium))
                    .foregroundStyle(theme.ink)
                    .lineLimit(3)
                if let summary = document.summary?.plainLine, !summary.isEmpty {
                    Text(verbatim: summary)
                        .font(.callout)
                        .foregroundStyle(theme.inkSecondary)
                        .lineLimit(2)
                }
                if let scope = document.scopeLabel {
                    Text(scope)
                        .font(.footnote)
                        .foregroundStyle(theme.inkSecondary)
                }
            }
            .frame(minHeight: theme.minimumTouchTarget, alignment: .leading)
            .accessibilityElement(children: .combine)
        }
    }
}

/// One document as the person may read it now.
struct DocumentScreen: View {
    let id: String
    let open: OpenWorkspace

    var body: some View {
        StillOpen(open: open) {
            LiveReadView(open: open, read: LiveRead<KnowledgeDocument>.document(id, in: open.context)) { document in
                DocumentSections(document: document)
            }
        }
        .navigationTitle("Document")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct DocumentSections: View {
    let document: KnowledgeDocument
    @Environment(\.theme) private var theme

    var body: some View {
        Section {
            Text(document.displayTitle)
                .font(.headline)
                .textSelection(.enabled)
            if let scope = document.scopeLabel {
                LabeledContent("For") { Text(scope) }
            }
            if let date = document.createdAt {
                LabeledContent("Added", value: MoreFormat.dateTime(date))
            }
            if let date = document.updatedAt {
                LabeledContent("Updated", value: MoreFormat.dateTime(date))
            }
        }
        if let summary = document.summary, !summary.isEmpty {
            Section("Summary") {
                Text(verbatim: summary).textSelection(.enabled)
            }
        }
        Section {
            content
        } header: {
            Text("Content")
        } footer: {
            Text("Anything that looks like a secret is hidden by your server.").footerNote()
        }
        Section {
            TechnicalDetails(rows: [
                ("Document ID", document.id),
                ("Path", document.path?.plainLine ?? ""),
                ("Type", document.docType?.plainLine ?? ""),
            ])
        }
    }

    @ViewBuilder private var content: some View {
        if let content = document.content {
            if content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("This document has no text.").foregroundStyle(theme.inkSecondary)
            } else {
                MarkdownText(text: content)
            }
        } else {
            Text("Your server didn't send this document's text.").foregroundStyle(theme.inkSecondary)
        }
    }
}

extension KnowledgeFilter {
    var label: LocalizedStringKey {
        switch self {
        case .shared: "Shared with everyone"
        case .team: "Team"
        case .personal: "Personal"
        }
    }
}

extension KnowledgeDocument {
    var displayTitle: String {
        let title = title.plainLine
        return title.isEmpty ? String(localized: "Untitled document") : title
    }

    /// Who the document is for, in words. Nil when the server does not say.
    var scopeLabel: LocalizedStringKey? {
        switch scope {
        case nil: nil
        case "shared", "workspace": "Whole workspace"
        case "team": "A team"
        case "personal": "One agent"
        default: "Other"
        }
    }
}
