import DeweeCore
import DeweeFeatures
import SwiftUI

/// One DevBox: its state, what this person may ask of it, and its recent tasks.
struct DevBoxScreen: View {
    let id: String
    let open: OpenWorkspace

    @State private var tasks: LiveRead<[DevBoxTask]>

    init(id: String, open: OpenWorkspace) {
        self.id = id
        self.open = open
        _tasks = State(initialValue: .devboxTasks(id, in: open.context))
    }

    var body: some View {
        let store = open.store { DevBoxStore($0) }
        content(store)
            .task(id: ObjectIdentifier(store)) {
                if store.phase == .loaded { await store.reread(id) } else { await store.refresh() }
            }
            // A woken box is followed only while its screen is up.
            .task(id: store.control(of: id).isFollowed) { await store.follow() }
            // What ran on it is read again when the box changes.
            .task(id: "\(open.refreshCount) \(store.box(id)?.state.rawValue ?? "")") { await tasks.refresh() }
    }

    @ViewBuilder private func content(_ store: DevBoxStore) -> some View {
        switch store.phase {
        case .loading:
            ProgressView("Loading…").frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let failure):
            LoadFailureView(failure: failure) { Task { await store.refresh() } }
        case .loaded:
            if let box = store.box(id) {
                DevBoxSections(box: box, store: store, tasks: tasks)
            } else {
                DevBoxGone { Task { await store.refresh() } }
            }
        }
    }
}

private struct DevBoxGone: View {
    let check: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Image(systemName: "questionmark.folder")
                    .font(.largeTitle)
                    .foregroundStyle(theme.inkSecondary)
                    .accessibilityHidden(true)
                Text("This DevBox is no longer in the list", tableName: "DevBox")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(theme.ink)
                    .accessibilityAddTraits(.isHeader)
                Text("It may have been removed, or it isn't shared with you any more.", tableName: "DevBox")
                    .foregroundStyle(theme.inkSecondary)
                Button(action: check) {
                    Text("Check again").frame(minHeight: theme.minimumTouchTarget)
                }
                .filledButton()
            }
            .multilineTextAlignment(.center)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
    }
}

private struct DevBoxSections: View {
    let box: DevBox
    let store: DevBoxStore
    let tasks: LiveRead<[DevBoxTask]>
    @Environment(\.theme) private var theme

    private var control: DevBoxStore.Control { store.control(of: box.id) }

    var body: some View {
        ScreenList {
            if let failure = store.staleFailure {
                Section { StaleNotice(failure: failure) { Task { await store.refresh() } } }
            }
            Section {
                summary
            }
            DevBoxControls(box: box, store: store)
            Section {
                LiveReadRows(read: tasks) { list in
                    if list.isEmpty {
                        Text("No tasks yet. Tasks that run on this DevBox will appear here.", tableName: "DevBox")
                            .foregroundStyle(theme.inkSecondary)
                    }
                    ForEach(list) { DevBoxTaskRow(task: $0) }
                }
            } header: {
                Text("Recent tasks", tableName: "DevBox")
            } footer: {
                if (tasks.value?.count ?? 0) >= DevBoxTaskList.maxCount {
                    Text("These are the most recent tasks. Older ones aren't shown here.", tableName: "DevBox").footerNote()
                }
            }
        }
        .refreshable {
            await store.reread(box.id)
            await tasks.refresh()
        }
        .alert(
            confirmTitle, isPresented: asking, presenting: control.confirmation
        ) { confirmation in
            Button(role: .destructive) {
                Task { await store.confirmInterrupt(box.id) }
            } label: {
                Text(confirmation.action == .stop ? "Interrupt and stop" : "Interrupt and put to sleep", tableName: "DevBox")
            }
            Button(role: .cancel) {
                store.keepWork(box.id)
            } label: {
                Text("Keep it running", tableName: "DevBox")
            }
        } message: { _ in
            Text("Work is still running on this DevBox, or finished work is being checked. Going on interrupts that work.", tableName: "DevBox")
        }
    }

    /// Only a button closes the question, so the answer is never guessed.
    private var asking: Binding<Bool> {
        Binding(get: { control.confirmation != nil }, set: { _ in })
    }

    private var confirmTitle: Text {
        let name = box.name.plainLine
        let shown = name.isEmpty ? String(localized: "Unnamed DevBox", table: "DevBox") : name
        return control.confirmation?.action == .stop
            ? Text("Stop \(shown) and interrupt its work?", tableName: "DevBox")
            : Text("Put \(shown) to sleep and interrupt its work?", tableName: "DevBox")
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 6) {
            DevBoxName(box: box)
                .font(.headline)
                .foregroundStyle(theme.ink)
                .accessibilityAddTraits(.isHeader)
            Label {
                Text(box.state.label, tableName: "DevBox")
            } icon: {
                Image(systemName: box.state.systemImage).accessibilityHidden(true)
            }
            .labelStyle(InlineLabelStyle())
            .foregroundStyle(theme.ink)
            Text(box.state.about, tableName: "DevBox")
                .foregroundStyle(theme.inkSecondary)
            if let size = Self.size(box.preset) {
                Text(size, tableName: "DevBox")
                    .font(.callout)
                    .foregroundStyle(theme.inkSecondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .contain)
    }

    private static func size(_ preset: DevBoxPreset) -> LocalizedStringKey? {
        switch preset {
        case .small: "Size: small"
        case .medium: "Size: medium"
        case .large: "Size: large"
        case .xlarge: "Size: extra large"
        case .unknown: nil
        }
    }
}

private struct DevBoxTaskRow: View {
    let task: DevBoxTask
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            runtime
                .font(.body.weight(.medium))
                .foregroundStyle(theme.ink)
            Text(stateLabel, tableName: "DevBox").foregroundStyle(theme.ink)
            VStack(alignment: .leading, spacing: 2) {
                if let date = task.createdAt.date {
                    Text("Added \(date, format: .relative(presentation: .named))", tableName: "DevBox")
                }
                if let date = task.startedAt?.date {
                    Text("Started \(date, format: .relative(presentation: .named))", tableName: "DevBox")
                } else if task.finishedAt == nil {
                    Text("Not started yet", tableName: "DevBox")
                }
                if let date = task.finishedAt?.date {
                    Text("Finished \(date, format: .relative(presentation: .named))", tableName: "DevBox")
                }
            }
            .foregroundStyle(theme.inkSecondary)
        }
        .font(.callout)
        .fixedSize(horizontal: false, vertical: true)
        .frame(minHeight: theme.minimumTouchTarget, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var runtime: some View {
        switch task.runtime {
        case .claude: Text(verbatim: "Claude")
        case .codex: Text(verbatim: "Codex")
        case .pi: Text(verbatim: "Pi")
        case .unknown: Text("Another agent tool", tableName: "DevBox")
        }
    }

    private var stateLabel: LocalizedStringKey {
        switch task.state {
        case .queued: "Waiting"
        case .running: "Running"
        case .succeeded: "Done"
        case .failed: "Failed"
        case .cancelled: "Cancelled"
        case .interrupted: "Interrupted"
        case .unknown: "Unknown state"
        }
    }
}
