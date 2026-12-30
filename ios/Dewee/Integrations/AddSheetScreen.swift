import DeweeCore
import DeweeFeatures
import SwiftUI

/// Names a table and says how its columns read, then opens the chooser in the browser.
struct AddSheetScreen: View {
    let open: OpenWorkspace

    private enum SheetKind: Hashable {
        case stock, orders, columns
    }

    private struct Column: Identifiable {
        let id = UUID()
        var name = ""
        var type = SourceColumn.Kind.string
    }

    @State private var title = ""
    @State private var layout = SheetKind.stock
    @State private var columns = [Column()]
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let store = open.store { GoogleStore($0) }
        ScreenList {
            Section {
                TextField(dataText("What to call it"), text: $title).frame(minHeight: 44)
                Picker(dataText("Columns"), selection: $layout) {
                    Text(verbatim: dataText("Stock list")).tag(SheetKind.stock)
                    Text(verbatim: dataText("Orders")).tag(SheetKind.orders)
                    Text(verbatim: dataText("My own columns")).tag(SheetKind.columns)
                }
                .frame(minHeight: 44)
            }
            if layout == .columns { ownColumns }
            Section {
                Button {
                    guard let name = SourceName.from(title), let chosen = sheetLayout else { return }
                    Task {
                        if let url = await store.pickSheet(name: name, layout: chosen) { openURL(url) }
                    }
                } label: {
                    Text(verbatim: dataText("Choose spreadsheet")).frame(maxWidth: .infinity, minHeight: 44)
                }
                .disabled(SourceName.from(title) == nil || sheetLayout == nil || store.inFlight != nil)
                result(store)
                if let problem = store.problem { SectionFailure(failure: problem) { store.dismissProblem() } }
            } footer: {
                Text(verbatim: dataText("The first row of the sheet must hold the column names.")).footerNote()
            }
        }
        .navigationTitle(dataText("Add a spreadsheet"))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: ObjectIdentifier(store)) {
            if store.phase == .loading { await store.refresh() }
        }
        .onChange(of: scenePhase) {
            if scenePhase == .active { Task { await store.checkPick() } }
        }
    }

    private var ownColumns: some View {
        Section {
            ForEach($columns) { $column in
                TextField(dataText("Column name"), text: $column.name).frame(minHeight: 44)
                Picker(dataText("It holds"), selection: $column.type) {
                    Text(verbatim: dataText("Text")).tag(SourceColumn.Kind.string)
                    Text(verbatim: dataText("Numbers")).tag(SourceColumn.Kind.number)
                    Text(verbatim: dataText("Yes or no")).tag(SourceColumn.Kind.boolean)
                }
                .frame(minHeight: 44)
            }
            Button {
                columns.append(Column())
            } label: {
                Text(verbatim: dataText("Add a column")).frame(minHeight: 44)
            }
            .disabled(columns.count >= 50)
            if columns.count > 1 {
                Button(role: .destructive) {
                    columns.removeLast()
                } label: {
                    Text(verbatim: dataText("Remove the last column")).frame(minHeight: 44)
                }
            }
        }
    }

    private var sheetLayout: SheetLayout? {
        switch layout {
        case .stock: return .stock
        case .orders: return .orders
        case .columns:
            let named = columns.map {
                SourceColumn(name: $0.name.trimmingCharacters(in: .whitespacesAndNewlines), type: $0.type)
            }
            guard named.allSatisfy({ !$0.name.isEmpty }), Set(named.map(\.name)).count == named.count else { return nil }
            return .columns(named)
        }
    }

    @ViewBuilder private func result(_ store: GoogleStore) -> some View {
        switch store.pickResult {
        case nil:
            EmptyView()
        case .waiting:
            NoteRow(title: dataText("Finish choosing in your browser, then come back."), systemImage: "hourglass")
            Button {
                Task { await store.checkPick() }
            } label: {
                Text(verbatim: dataText("Check again")).frame(minHeight: 44)
            }
        case .added:
            NoteRow(title: dataText("The spreadsheet was added."), systemImage: "checkmark.circle")
        case .failed:
            NoteRow(title: dataText("The spreadsheet wasn't added."), message: dataText("Check that its first row holds these column names, then try again."), systemImage: "xmark.circle")
        case .expired:
            NoteRow(title: dataText("Choosing took too long. Try again."), systemImage: "clock")
        }
    }
}
