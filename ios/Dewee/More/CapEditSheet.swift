import DeweeCore
import DeweeFeatures
import SwiftUI

/// One spend cap being added or changed. Deleting asks first, naming the cap.
struct CapEditSheet: View {
    @Bindable var editor: SpendCapEditor
    /// Words for a cap.
    let describe: @MainActor (UsageCapPolicy) -> String
    @State private var isConfirmingDelete = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme

    /// The cap being changed, as last read, so the delete question names what would be deleted.
    private var name: String { editor.cap.map(describe) ?? "" }

    var body: some View {
        NavigationStack {
            Form {
                if !editor.isNew {
                    Section { Text(verbatim: name).font(.headline) }
                }
                fields.disabled(editor.isSending)
                if editor.isSending {
                    Section {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("Saving…")
                        }
                        .accessibilityElement(children: .combine)
                    }
                } else if let problem = editor.problem {
                    Section { ExplanationRow(text: problem.sentence) }
                }
                if !editor.isNew {
                    Section {
                        Button("Delete cap…", role: .destructive) { isConfirmingDelete = true }
                            .frame(minHeight: theme.minimumTouchTarget)
                            .disabled(!editor.canSend)
                    }
                }
            }
            .navigationTitle(editor.isNew ? Text("Add a cap") : Text("Change spend cap"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }.disabled(editor.isSending)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await editor.save() } }.disabled(!editor.canSend)
                }
            }
            .alert("Delete “\(name)”?", isPresented: $isConfirmingDelete) {
                Button("Delete", role: .destructive) { Task { await editor.delete() } }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Runs this cap covers are no longer stopped by it. Other caps still apply.")
            }
        }
        .interactiveDismissDisabled(editor.isSending)
        .onChange(of: editor.isDone) { _, done in
            if done { dismiss() }
        }
    }

    @ViewBuilder private var fields: some View {
        if editor.isNew {
            Section {
                Picker("Window", selection: $editor.window) {
                    ForEach(UsageCapWindowLength.allCases, id: \.self) { window in
                        Text(window.label).tag(window)
                    }
                }
            } footer: {
                Text("A new cap covers the whole workspace.").footerNote()
            }
        }
        Section {
            LabeledContent("Cost limit (USD)") {
                TextField("No limit", text: $editor.cost)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .accessibilityLabel(Text("Cost limit (USD)"))
            }
            LabeledContent("Token limit") {
                TextField("No limit", text: $editor.tokens)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .accessibilityLabel(Text("Token limit"))
            }
            Toggle("Cap is on", isOn: $editor.isOn)
        } footer: {
            Text("Set at least one limit, above 0. Leave the other empty for no limit.").footerNote()
        }
    }
}

private extension UsageCapWindowLength {
    var label: LocalizedStringKey {
        switch self {
        case .hour: "Hourly"
        case .day: "Daily"
        case .week: "Weekly"
        case .month: "Monthly"
        }
    }
}

private extension SpendCapEditor.Problem {
    var sentence: LocalizedStringResource {
        switch self {
        case .invalid: "Enter at least one limit above 0: an amount with at most 6 decimals, or whole tokens."
        case .stale: "This cap couldn't be confirmed as unchanged, so nothing was sent. Check the current values, then try again."
        case .gone: "This cap no longer exists."
        case .followsAgentBudget: "This cap follows an agent's monthly budget. Change it on the agent."
        case .forbidden: "Only a workspace owner or admin can change budgets."
        case .signInAgain: "Sign out and sign in again to change budgets."
        case .unavailable: "Changing budgets isn't available on this server right now."
        case .refused: "The server didn't accept these limits."
        case .rateLimited: "Too many changes at once. Wait a minute, then try again."
        case .unknown: "Couldn't confirm the change. Check the cap list before trying again."
        case .createUnknown: "Couldn't confirm the cap was added. Close this and check the list before adding it again."
        }
    }
}
