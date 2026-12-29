import DeweeCore
import DeweeFeatures
import SwiftUI

/// What happened in the workspace, newest first.
struct ActivityScreen: View {
    let open: OpenWorkspace

    var body: some View {
        let store = open.store { ActivityStore($0) }
        ScreenList {
            Section {
                Picker(activityText("Show"), selection: outcome(store)) {
                    Text(verbatim: activityText("Everything")).tag(ActivityOutcome?.none)
                    Text(verbatim: activityText("Succeeded")).tag(ActivityOutcome?.some(.succeeded))
                    Text(verbatim: activityText("Failed")).tag(ActivityOutcome?.some(.failed))
                    Text(verbatim: activityText("Denied")).tag(ActivityOutcome?.some(.denied))
                }
                .frame(minHeight: 44)
            }
            if let failure = store.staleFailure {
                Section { StaleNotice(failure: failure) { Task { await store.refresh() } } }
            }
            Section {
                rows(store)
            } footer: {
                if store.isIncomplete {
                    Text(verbatim: activityText("Some activity couldn't be read, so this list isn't complete.")).footerNote()
                }
            }
        }
        .refreshable { await store.refresh() }
        .task(id: ObjectIdentifier(store)) {
            if store.phase == .loading { await store.refresh() }
        }
    }

    @ViewBuilder private func rows(_ store: ActivityStore) -> some View {
        switch store.phase {
        case .loading:
            ProgressView(activityText("Loading…")).frame(maxWidth: .infinity, minHeight: 44)
        case .failed(let failure):
            SectionFailure(failure: failure) { Task { await store.refresh() } }
        case .loaded:
            if store.rows.isEmpty, !store.hasMore {
                NoteRow(title: activityText("Nothing to show yet"))
            }
            ForEach(Array(store.rows.enumerated()), id: \.offset) { _, row in
                if let trace = row.traceID {
                    NavigationLink(value: ShellStep.more(.activity(.trace(id: trace)))) { ActivityRowView(row: row) }
                } else {
                    ActivityRowView(row: row)
                }
            }
            if store.hasMore {
                ShowMoreButton(isLoading: store.isLoadingMore) { Task { await store.loadMore() } }
            }
        }
    }

    private func outcome(_ store: ActivityStore) -> Binding<ActivityOutcome?> {
        Binding(get: { store.outcome }, set: { value in Task { await store.show(value) } })
    }
}

private struct ActivityRowView: View {
    let row: ActivityRow

    var body: some View {
        NoteRow(title: ActivityWords.title(row.action), message: detail, systemImage: ActivityWords.image(row.outcome))
    }

    private var detail: String {
        let actors = row.actors.map { actor in
            let name = actor.name?.plainLine ?? ""
            return name.isEmpty ? ActivityWords.actor(actor.kind) : name
        }
        let parts = [
            actors.isEmpty ? nil : actors.formatted(.list(type: .and)),
            ActivityWords.outcome(row.outcome),
            row.at.map(MoreFormat.dateTime),
        ]
        return parts.compactMap { $0 }.joined(separator: " · ")
    }
}

/// The server records short action codes; these put them in words without showing any id.
enum ActivityWords {
    static func title(_ action: String) -> String {
        let parts = action.split(whereSeparator: { $0 == "." || $0 == "_" }).map(String.init)
        guard let first = parts.first else { return activityText("Activity") }
        let area: String? = switch first {
        case "agent": activityText("Agent")
        case "connector": activityText("Connector")
        case "knowledge": activityText("Knowledge")
        case "task": activityText("Task")
        case "approval": activityText("Approval")
        case "workspace": activityText("Workspace")
        case "skill": activityText("Skill")
        case "device": activityText("Device")
        case "chat": activityText("Chat")
        default: nil
        }
        let rest = parts.dropFirst().joined(separator: " ").plainLine
        guard let area else { return parts.joined(separator: " ").plainLine }
        return rest.isEmpty ? area : "\(area): \(rest)"
    }

    static func actor(_ kind: String) -> String {
        switch kind {
        case "user": activityText("A person")
        case "agent": activityText("An agent")
        case "system": activityText("Dewee")
        default: activityText("Someone")
        }
    }

    static func outcome(_ outcome: ActivityOutcome) -> String {
        switch outcome {
        case .succeeded: activityText("Succeeded")
        case .failed: activityText("Failed")
        case .denied: activityText("Denied")
        case .unknown: activityText("Result unknown")
        }
    }

    static func image(_ outcome: ActivityOutcome) -> String {
        switch outcome {
        case .succeeded: "checkmark.circle"
        case .failed: "exclamationmark.triangle"
        case .denied: "hand.raised"
        case .unknown: "questionmark.circle"
        }
    }
}
