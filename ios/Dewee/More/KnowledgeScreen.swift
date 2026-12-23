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

    var body: some View {
        let store = open.store { KnowledgeStore($0) }
        let key = SearchKey(store: ObjectIdentifier(store), text: text)
        List {
            if case .idle = store.search {
                KnowledgeList(store: store, open: open)
            } else {
                KnowledgeMatches(store: store, open: open)
            }
        }
        .searchable(text: $text, prompt: Text("Search documents"))
        .refreshable { await readAgain(store) }
        .task(id: ObjectIdentifier(store)) {
            if store.phase == .loading { await store.refresh() }
        }
        .task(id: key) { await find(key, store) }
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
    let open: OpenWorkspace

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
            documents
        } footer: {
            if store.hasUnreadable {
                Text("Some documents can't be shown in this version of the app.")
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
            ForEach(store.documents) { DocumentLink(document: $0, open: open) }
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
    let open: OpenWorkspace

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
                ForEach(documents) { DocumentLink(document: $0, open: open) }
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    if store.mayHaveMoreMatches {
                        Text("These are the best matches. There may be more; use more words to narrow them down.")
                    }
                    if hasUnreadable {
                        Text("Some documents can't be shown in this version of the app.")
                    }
                }
            }
        }
    }
}

private struct DocumentLink: View {
    let document: KnowledgeDocument
    let open: OpenWorkspace
    @Environment(\.theme) private var theme

    var body: some View {
        NavigationLink {
            DocumentScreen(id: document.id, open: open)
        } label: {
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

    var body: some View {
        Section {
            Text(document.displayTitle)
                .font(.headline)
                .textSelection(.enabled)
            if let scope = document.scopeLabel {
                LabeledContent("For") { Text(scope) }
            }
            if let type = document.docType?.plainLine, !type.isEmpty {
                LabeledContent("Type", value: type)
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
            Text("Anything that looks like a secret is hidden by your server.")
        }
        Section { TechnicalDetails(lines: technicalLines) }
    }

    private var technicalLines: [TechnicalDetails.Line] {
        let path = document.path.map { TechnicalDetails.Line(title: "Path", value: $0.plainLine) }
        return [TechnicalDetails.Line(title: "Document ID", value: document.id)] + (path.map { [$0] } ?? [])
    }

    @ViewBuilder private var content: some View {
        if let content = document.content {
            if content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("This document has no text.").foregroundStyle(.secondary)
            } else {
                MarkdownText(text: content)
            }
        } else {
            Text("Your server didn't send this document's text.").foregroundStyle(.secondary)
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
