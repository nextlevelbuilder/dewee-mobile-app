import DeweeCore
import DeweeFeatures
import SwiftUI

/// One search over everything the person may read in the workspace, part by part. A part that could
/// not be searched says so and never reads as "no matches".
struct WorkspaceSearchScreen: View {
    let open: OpenWorkspace
    @State private var text = ""
    @State private var searched: SearchKey?

    var body: some View {
        let store = open.store { WorkspaceSearchStore($0) }
        let key = SearchKey(store: ObjectIdentifier(store), text: text)
        ScreenList { SearchAnswer(store: store) }
            .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("Search this workspace"))
            .refreshable { await store.refresh() }
            .task(id: key) { await find(key, store) }
    }

    private func find(_ key: SearchKey, _ store: WorkspaceSearchStore) async {
        // Coming back from a result keeps what was found.
        if key == searched, store.phase != .searching { return }
        if !key.text.isEmpty { try? await Task.sleep(for: .milliseconds(350)) }
        guard !Task.isCancelled else { return }
        await store.find(key.text)
        if !Task.isCancelled { searched = key }
    }
}

private struct SearchAnswer: View {
    let store: WorkspaceSearchStore

    var body: some View {
        switch store.phase {
        case .idle, .tooShort:
            EmptyNote(
                title: "Type at least 2 characters",
                message: "Search looks through knowledge, tasks and agents, and only shows what you can open."
            )
        case .tooLong:
            EmptyNote(
                title: "This search is too long",
                message: "Search for at most \(WorkspaceSearchRequest.queryLength.upperBound) characters."
            )
        case .searching:
            ProgressView("Searching…").frame(maxWidth: .infinity, minHeight: 44)
        case .failed(let failure):
            SectionFailure(failure: failure) { Task { await store.refresh() } }
        case .found:
            found
        }
    }

    @ViewBuilder private var found: some View {
        if let failure = store.staleFailure {
            Section { StaleNotice(failure: failure) { Task { await store.refresh() } } }
        }
        if store.foundNothing {
            EmptyNote(title: "Nothing matches your search", message: "Try fewer or other words.")
        } else {
            ForEach(store.sections) { section in
                SearchSectionView(section: section) {
                    Task { await store.loadMore(section.scope) }
                }
            }
        }
    }
}

private struct SearchSectionView: View {
    let section: WorkspaceSearchStore.Section
    let loadMore: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        Section {
            if let note = section.status.note {
                Text(note)
                    .font(.callout)
                    .foregroundStyle(theme.inkSecondary)
                    .frame(minHeight: theme.minimumTouchTarget, alignment: .leading)
            }
            if section.status == .ok, section.results.isEmpty {
                Text("No matches")
                    .foregroundStyle(theme.inkSecondary)
                    .frame(minHeight: theme.minimumTouchTarget, alignment: .leading)
            }
            ForEach(section.results) { result in
                SearchResultLink(result: result)
            }
            if let failure = section.moreFailure {
                SectionFailure(failure: failure, retry: loadMore)
            } else if section.nextCursor != nil {
                ShowMoreButton(isLoading: section.isLoadingMore, action: loadMore)
            }
        } header: {
            header
        }
    }

    private var header: some View {
        HStack {
            Text(section.scope.title)
            Spacer()
            if section.status.hasResults, section.total > 0 {
                Text(verbatim: section.total.formatted() + (section.totalCapped ? "+" : ""))
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct SearchResultLink: View {
    let result: SearchResult
    @Environment(ShellNavigator.self) private var navigator
    @Environment(\.theme) private var theme

    var body: some View {
        switch result.destination {
        case .document(let id):
            NavigationLink(value: ShellStep.more(.document(id: id))) {
                SearchResultRow(result: result)
            }
        case .teamTask(let team, let id):
            Button {
                navigator.open(.teamTask(team: team, id: id))
            } label: {
                OtherTabRow(result: result)
            }
        case .route(let route):
            Button {
                navigator.open(route)
            } label: {
                OtherTabRow(result: result)
            }
        case nil:
            VStack(alignment: .leading, spacing: 2) {
                SearchResultRow(result: result)
                Text("This can't be opened in the app.")
                    .font(.footnote)
                    .foregroundStyle(theme.inkSecondary)
            }
            .accessibilityElement(children: .combine)
        }
    }
}

/// A result that opens in another tab. It carries the same arrow as a row that opens in this one.
private struct OtherTabRow: View {
    let result: SearchResult

    var body: some View {
        HStack(spacing: 8) {
            SearchResultRow(result: result)
            Image(systemName: "chevron.forward")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color(uiColor: .tertiaryLabel))
                .accessibilityHidden(true)
        }
    }
}

private struct SearchResultRow: View {
    let result: SearchResult
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            title
                .foregroundStyle(theme.ink)
                .lineLimit(3)
            if !result.snippet.isEmpty {
                Self.text(result.snippet)
                    .font(.callout)
                    .foregroundStyle(theme.inkSecondary)
                    .lineLimit(3)
            }
        }
        .frame(maxWidth: .infinity, minHeight: theme.minimumTouchTarget, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var title: Text {
        result.titleText.plainLine.isEmpty ? Text("Untitled") : Self.text(result.title)
    }

    /// What matched is bold, which reads the same in light, dark and high contrast.
    private static func text(_ segments: [SearchSegment]) -> Text {
        segments.reduce(Text(verbatim: "")) { text, segment in
            let piece = Text(verbatim: segment.text.withoutHiddenCharacters)
            return text + (segment.isMatch ? piece.bold() : piece)
        }
    }
}

extension SearchScope {
    var title: LocalizedStringKey {
        switch self {
        case .knowledge: "Knowledge"
        case .tasks: "Your tasks"
        case .teamTasks: "Team tasks"
        case .agents: "Agents"
        case .unknown: "Other results"
        }
    }
}

extension SearchSectionStatus {
    /// Why this part has no or not all results. Nil when it was searched in full.
    var note: LocalizedStringKey? {
        switch self {
        case .ok: nil
        case .partial: "Some results couldn't be loaded."
        case .forbidden: "You don't have access to search this."
        case .off: "Search here is off on this server."
        case .timeout, .error, .unknown: "This couldn't be searched right now."
        }
    }
}
