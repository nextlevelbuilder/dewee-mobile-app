import DeweeCore
import DeweeFeatures
import SwiftUI

/// A new text document for Knowledge: a name, the text, and who it is for.
struct KnowledgeAddSheet: View {
    let store: KnowledgeAddStore
    let open: OpenWorkspace
    @State private var asksAIConsent = false
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme

    var body: some View {
        NavigationStack {
            Form {
                if case .added(let title) = store.phase {
                    Section {
                        Label("Added “\(title)” to Knowledge.", systemImage: "checkmark.circle")
                        Button("Add another") { store.edit() }.frame(minHeight: theme.minimumTouchTarget)
                    }
                } else {
                    fields
                }
            }
            .navigationTitle("Add document")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
        }
        .interactiveDismissDisabled(store.phase == .sending)
        .task {
            store.edit()
            if store.agents.value == nil { await store.agents.refresh() }
        }
        .sheet(isPresented: $asksAIConsent) {
            AIConsentView(
                workspaceName: open.workspace.displayName,
                processor: open.context.capabilities.aiProcessor,
                allow: {
                    asksAIConsent = false
                    model.consent.setAllowed(true, workspaceID: open.context.workspaceID)
                    Task { await store.add() }
                },
                decline: { asksAIConsent = false }
            )
            .presentationDetents([.large])
        }
    }

    @ViewBuilder private var fields: some View {
        @Bindable var store = store
        Group {
            Section("Name") {
                TextField("What is this document called?", text: $store.title)
            }
            Section {
                TextField("Write or paste the text", text: $store.content, axis: .vertical)
                    .lineLimit(6...20)
            } header: {
                Text("Text")
            } footer: {
                if store.draft.isTitleTooLong {
                    Text("Keep the name under \(KnowledgeDocumentDraft.maxTitleLength) characters.").footerNote()
                } else if store.draft.isContentTooLong {
                    Text("Keep the text under \(KnowledgeDocumentDraft.maxContentLength) characters.").footerNote()
                }
            }
            whoItIsFor
        }
        .disabled(store.phase == .sending)
        notice
    }

    @ViewBuilder private var whoItIsFor: some View {
        @Bindable var store = store
        Section {
            if store.mayShare {
                Picker("For", selection: $store.scope) {
                    Text("One agent").tag(KnowledgeCreateScope.personal)
                    Text("Whole workspace").tag(KnowledgeCreateScope.shared)
                }
                .pickerStyle(.segmented)
            }
            if store.draft.scope == .personal || store.agentID.isEmpty { agent }
        } footer: {
            if store.draft.scope == .shared {
                Text("Every agent in this workspace can read it.").footerNote()
            } else {
                Text("Whoever may use this agent's knowledge can read it.").footerNote()
            }
        }
    }

    @ViewBuilder private var agent: some View {
        LiveReadRows(read: store.agents) { list in
            if list.agents.items.isEmpty {
                EmptyNote(title: "No agent can hold a document yet.", message: "Ask Super Agent to set one up.")
            } else {
                Picker("Agent", selection: pickedAgent) {
                    if store.agentID.isEmpty { Text("Choose an agent").tag("") }
                    ForEach(list.agents.items) { agent in
                        Text(verbatim: agent.name.plainLine.isEmpty ? String(localized: "Unnamed agent") : agent.name.plainLine)
                            .tag(agent.id)
                    }
                }
            }
        }
    }

    /// A shared document belongs to no one agent, but the server still wants to know through which one it came.
    private var pickedAgent: Binding<String> {
        Binding(get: { store.agentID }, set: { store.pickedAgentID = $0 })
    }

    @ViewBuilder private var notice: some View {
        switch store.phase {
        case .editing, .added:
            EmptyView()
        case .sending:
            Section {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Adding…")
                }
                .accessibilityElement(children: .combine)
            }
        case .unclear(let requestID):
            Section {
                ExplanationRow(text: "Couldn't confirm the document was added. Try again: the same text is never added twice. If you change it, it is added as a new document.")
                if let requestID { TechnicalDetails(requestID: requestID) }
            }
        case .refused(let refusal, let requestID):
            Section {
                ExplanationRow(text: refusal.sentence)
                if let requestID { TechnicalDetails(requestID: requestID) }
            }
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if case .added = store.phase {
            ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
        } else {
            ToolbarItem(placement: .cancellationAction) {
                Button("Close") { dismiss() }.disabled(store.phase == .sending)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(isUnclear ? LocalizedStringKey("Try again") : "Add") { add() }.disabled(!store.canAdd)
            }
        }
    }

    private var isUnclear: Bool {
        if case .unclear = store.phase { return true }
        return false
    }

    private func add() {
        if model.consent.isAllowed(workspaceID: open.context.workspaceID) {
            Task { await store.add() }
        } else {
            asksAIConsent = true
        }
    }
}

extension KnowledgeAddStore.Refusal {
    var sentence: LocalizedStringResource {
        switch self {
        case .sharedNeedsAdmin: "Only a workspace owner or admin can add a document for the whole workspace."
        case .denied: "You can't add a document for this agent."
        case .agentGone: "This agent isn't available any more. Choose another one."
        case .unavailable: "Adding documents isn't available on this server right now."
        case .signInAgain: "Sign out and sign in again to add documents."
        case .invalid: "The server didn't accept this document."
        case .rateLimited: "Too many documents at once. Wait a minute, then try again."
        case .other: "The document wasn't added. Try again in a moment."
        }
    }
}
