import DeweeCore
import DeweeFeatures
import SwiftUI

/// A calendar's next seven days, or a table a page at a time.
struct SourceScreen: View {
    let id: String
    let open: OpenWorkspace

    var body: some View {
        let store = open.store { GoogleStore($0) }
        Group {
            if let binding = store.sources?.bindings.items.first(where: { $0.id == id }) {
                content(binding)
                    .navigationTitle(binding.displayTitle)
            } else if store.phase == .loading {
                ProgressView(dataText("Loading…")).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                StateView(
                    systemImage: "questionmark.folder", title: "This isn't here any more",
                    message: "It was removed, or you can no longer see it.")
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .task(id: ObjectIdentifier(store)) {
            if store.phase == .loading { await store.refresh() }
        }
    }

    @ViewBuilder private func content(_ binding: SourceBinding) -> some View {
        switch binding.kind {
        case .calendar: CalendarEvents(id: id, open: open)
        case .table: TableRows(id: id, open: open)
        case .unknown:
            StateView(
                systemImage: "questionmark.circle", title: "Not available right now",
                message: "The server reported a state this version of the app doesn't recognize, so this stays off. Update the app to continue.")
        }
    }
}

private struct CalendarEvents: View {
    let id: String
    let open: OpenWorkspace
    @Environment(\.theme) private var theme

    var body: some View {
        let id = id
        LiveReadView(open: open, read: LiveRead<SourceEvents>(open.context) { context in
            let now = Date()
            return try await context.relay.sourceEvents(
                workspaceID: context.workspaceID, bindingID: id, from: now.ISO8601Format(),
                to: now.addingTimeInterval(7 * 86_400).ISO8601Format(), limit: 100, tokens: context.tokens)
        }) { answer in
            Section {
                if answer.events.items.isEmpty {
                    NoteRow(title: dataText("Nothing in the next 7 days"))
                }
                ForEach(Array(answer.events.items.enumerated()), id: \.offset) { _, event in
                    let title = event.title.plainLine
                    NoteRow(
                        title: title.isEmpty ? dataText("Untitled") : title,
                        message: [time(event), event.location?.plainLine].compactMap { $0 }.joined(separator: " · "))
                }
            } header: {
                Text(verbatim: dataText("Next 7 days"))
            } footer: {
                if answer.truncated { Text(verbatim: dataText("There are more events than are shown.")).footerNote() }
            }
        }
    }

    private func time(_ event: SourceEvent) -> String {
        // An all-day event keeps the day the server wrote, in every time zone.
        if event.allDay { return dataText("All day, \(String(event.startText.prefix(10)))") }
        return event.start.map(MoreFormat.dateTime) ?? event.startText.plainLine
    }
}

private struct TableRows: View {
    let id: String
    let open: OpenWorkspace
    private static let page = 25
    @State private var offset = 0

    var body: some View {
        let (id, offset, limit) = (id, offset, Self.page)
        LiveReadView(open: open, read: LiveRead<SourceRows>(open.context) { context in
            try await context.relay.sourceRows(
                workspaceID: context.workspaceID, bindingID: id, offset: offset, limit: limit, tokens: context.tokens)
        }) { answer in
            Section {
                if answer.rows.isEmpty { NoteRow(title: dataText("No rows")) }
                ForEach(answer.rows.indices, id: \.self) { index in
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(answer.columns, id: \.name) { column in
                            Text(verbatim: "\(column.name.plainLine): \(text(answer.rows[index][column.name]))")
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            } header: {
                if !answer.rows.isEmpty {
                    Text(verbatim: dataText(
                        "Rows \(String(answer.offset + 1)) to \(String(answer.offset + answer.rows.count)) of \(String(answer.totalRows))"))
                }
            }
            Section {
                if offset > 0 {
                    Button {
                        self.offset = max(0, offset - Self.page)
                    } label: {
                        Text(verbatim: dataText("Previous rows")).frame(minHeight: 44)
                    }
                }
                if answer.offset + answer.rows.count < answer.totalRows {
                    Button {
                        self.offset = offset + Self.page
                    } label: {
                        Text(verbatim: dataText("Next rows")).frame(minHeight: 44)
                    }
                }
            }
        }
        .id(offset)
    }

    private func text(_ value: JSONValue?) -> String {
        if let text = value?.stringValue { return text.plainLine }
        if let number = value?.numberValue { return number.formatted() }
        if let flag = value?.boolValue { return flag ? dataText("Yes") : dataText("No") }
        return "—"
    }
}
