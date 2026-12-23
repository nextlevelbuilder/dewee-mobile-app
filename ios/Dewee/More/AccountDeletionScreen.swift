import DeweeCore
import DeweeFeatures
import DeweeNetworking
import SwiftUI

/// Deleting the account from inside the app, or taking a deletion back. Signed out, it says where
/// the same can be done on the web.
struct AccountDeletionScreen: View {
    static let webPage = URL(string: "https://dewee.sh/delete-account")!

    @Environment(AppModel.self) private var model
    @State private var store: AccountDeletionStore?
    /// The sign-in `store` belongs to.
    @State private var owner: ObjectIdentifier?

    var body: some View {
        Group {
            if let store, model.isSignedIn ? owner == signInID : store.outlivesSignIn {
                AccountDeletionSteps(store: store)
            } else if model.isSignedIn {
                ProgressView("Loading…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                SignedOutDeletion()
            }
        }
        .navigationTitle("Delete account")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: signInID) { await follow() }
    }

    private var signInID: ObjectIdentifier? { model.shell.map { ObjectIdentifier($0) } }

    /// Another sign-in starts from the beginning. What was agreed to never carries over.
    private func follow() async {
        let current = signInID
        if current != owner {
            owner = current
            if current != nil { store = model.accountDeletion() }
        }
        if let store, store.phase == .loading, model.isSignedIn { await store.refresh() }
    }
}

extension AccountDeletionStore {
    /// The request itself ends the sign-in, so its answer stays on screen without one.
    fileprivate var outlivesSignIn: Bool {
        switch step {
        case .submitting, .scheduled, .unconfirmed: true
        case .reviewing, .cancelling, .cancelled: false
        }
    }
}

private struct SignedOutDeletion: View {
    var body: some View {
        ScreenList {
            Section {
                Text("Sign in to delete your account here, or do it on the web.")
                Link("Delete your account on the web", destination: AccountDeletionScreen.webPage)
                    .frame(minHeight: 44)
            }
        }
    }
}

private struct AccountDeletionSteps: View {
    let store: AccountDeletionStore

    var body: some View {
        switch store.step {
        case .submitting:
            ProgressView("Asking Dewee to delete your account…").frame(maxWidth: .infinity, maxHeight: .infinity)
        case .cancelling:
            ProgressView("Cancelling the deletion…").frame(maxWidth: .infinity, maxHeight: .infinity)
        case .scheduled(let date):
            ScheduledDeletion(date: date)
        case .unconfirmed(let signedOut, let requestID):
            UnconfirmedDeletion(store: store, signedOut: signedOut, requestID: requestID)
        case .cancelled:
            StateView(
                systemImage: "checkmark.circle",
                title: "Your account is kept",
                message: "The deletion was cancelled. Nothing was deleted."
            )
        case .reviewing:
            review
        }
    }

    @ViewBuilder private var review: some View {
        switch store.phase {
        case .loading:
            ProgressView("Loading…").frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let failure):
            ScreenList {
                SectionFailure(failure: failure) { Task { await store.refresh() } }
                WebDeletionSection()
            }
        case .loaded:
            if let plan = store.plan {
                ScreenList {
                    if let failure = store.staleFailure {
                        Section { StaleNotice(failure: failure) { Task { await store.refresh() } } }
                    }
                    if let notice = store.notice {
                        Section { DeletionNotice(notice: notice) }
                    }
                    if plan.pending != nil {
                        PendingDeletion(store: store, plan: plan)
                    } else {
                        DeletionReview(store: store, plan: plan)
                    }
                    WebDeletionSection()
                }
                .refreshable { await store.refresh() }
            }
        }
    }
}

private struct WebDeletionSection: View {
    var body: some View {
        Section {
            Link("Delete your account on the web", destination: AccountDeletionScreen.webPage)
                .frame(minHeight: 44)
        }
    }
}

// MARK: - Results

private struct ScheduledDeletion: View {
    let date: Date?

    var body: some View {
        if let date {
            StateView(
                systemImage: "calendar.badge.clock",
                title: "Your account will be deleted",
                message: "Dewee deletes your account on \(date, format: .dateTime.day().month().year()). You are signed out everywhere. To keep your account, sign in before then and cancel here."
            )
        } else {
            StateView(
                systemImage: "calendar.badge.clock",
                title: "Your account will be deleted",
                message: "You are signed out everywhere. To keep your account, sign in again soon and cancel here."
            )
        }
    }
}

private struct UnconfirmedDeletion: View {
    let store: AccountDeletionStore
    let signedOut: Bool
    let requestID: String?
    @Environment(AppModel.self) private var model

    var body: some View {
        if signedOut {
            StateView(
                systemImage: "questionmark.circle",
                title: "Not confirmed",
                message: "Dewee may have taken the request; your sign-in ended before it could be checked. Sign in again and come back here to see whether your account is being deleted.",
                requestID: requestID
            )
        } else {
            StateView(
                systemImage: "questionmark.circle",
                title: "Not confirmed",
                message: "Dewee may or may not have taken the request. Nothing is sent again; check what the server says.",
                requestID: requestID, actionTitle: "Check again", action: check
            )
        }
    }

    private func check() {
        let model = model
        Task {
            await store.checkAgain()
            await model.endSignIn(after: store)
        }
    }
}

extension AppModel {
    /// A scheduled deletion ended every sign-in, so this device forgets its own too.
    fileprivate func endSignIn(after store: AccountDeletionStore) async {
        if case .scheduled = store.step { await signOut() }
    }
}

private struct DeletionNotice: View {
    let notice: AccountDeletionStore.Notice
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label {
                Text(message).foregroundStyle(theme.ink).fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(theme.warning)
            }
            if let requestID = notice.requestID { RequestIDLabel(requestID: requestID) }
        }
        .buttonStyle(.borderless)
        .accessibilityElement(children: .contain)
    }

    private var message: LocalizedStringKey {
        switch notice.problem {
        case .wrongCode: "That code isn't right. Check the newest email, or ask for a new code."
        case .wrongPassword: "That password isn't right."
        case .codeExpired: "That code has expired. Ask for a new one."
        case .tooManyAttempts: "Too many attempts. Wait a while, then try again."
        case .emailUnavailable: "Dewee couldn't send the email. Try again later."
        case .codeUnconfirmed: "Dewee didn't confirm the email. If a code arrives, enter it here."
        case .consequencesChanged: "Something about your account changed. Read what will happen again."
        case .nothingToCancel: "There was no deletion to cancel."
        case .notScheduled: "Your account is not being deleted. The request didn't take effect; you can try again."
        case .notCancelled: "The deletion wasn't cancelled. Your account is still going to be deleted; try again."
        case .failed(let kind): Self.message(for: kind)
        }
    }

    private static func message(for kind: RelayErrorKind) -> LocalizedStringKey {
        switch kind {
        case .offline: "Dewee can't reach the server. Check your connection and try again."
        case .signedOut: "Your session has expired. Sign in again, then try once more."
        case .denied, .notMember: "The server doesn't allow this for your account."
        case .notFound, .unsupported: "This server doesn't offer this in the app. Use the web page below."
        case .rateLimited: "Too many attempts. Wait a while, then try again."
        case .invalid, .conflict, .unavailable, .unknown: "The server couldn't answer right now. Try again in a moment."
        }
    }
}

// MARK: - A deletion already waiting

private struct PendingDeletion: View {
    let store: AccountDeletionStore
    let plan: AccountDeletionPlan

    var body: some View {
        Section {
            if let date = plan.pending?.scheduledFor?.date {
                Text("Your account is due to be deleted on \(date, format: .dateTime.day().month().year()).")
            } else {
                Text("Your account is due to be deleted.")
            }
            if plan.mayCancel {
                Button("Keep my account") { Task { await store.cancelDeletion() } }
                    .frame(minHeight: 44)
            } else {
                Text("The deletion has started and can't be cancelled any more.")
            }
        } footer: {
            if plan.mayCancel { Text("This cancels the deletion.").footerNote() }
        }
    }
}

// MARK: - Before asking

private struct DeletionReview: View {
    @Bindable var store: AccountDeletionStore
    let plan: AccountDeletionPlan

    var body: some View {
        Section("What happens") {
            Text("You are signed out on every device right away.")
            if let days = plan.graceDays {
                Text("Your account is deleted for good after a waiting time. Days to change your mind: \(days). Sign in during that time and cancel here.")
            } else {
                Text("Your account is deleted for good after a waiting time. Sign in during that time and cancel here.")
            }
            Text("Audit and billing records are kept as required.")
        }
        if !plan.workspaces.isEmpty {
            Section("Your workspaces") {
                ForEach(plan.workspaces) { AffectedWorkspaceRow(store: store, workspace: $0) }
            }
        }
        if plan.isBlocked || plan.proofMethods.isEmpty {
            blocked
        } else {
            Section {
                Toggle("I understand what happens to my account and workspaces", isOn: $store.understandsConsequences)
                    .frame(minHeight: 44)
            }
            if store.mayProve { ProofSection(store: store, methods: plan.proofMethods) }
        }
    }

    private var blocked: some View {
        Section {
            Label {
                if plan.workspaces.contains(where: \.effect.isBlocker) {
                    Text("Your account can't be deleted yet. Do what each workspace above needs in Dewee on the web, then check again.")
                } else {
                    Text("Your account can't be deleted from the app right now. Use the web page below or contact support.")
                }
            } icon: {
                Image(systemName: "exclamationmark.triangle")
            }
            Button("Check again") { Task { await store.refresh() } }
                .frame(minHeight: 44)
        }
    }
}

private struct AffectedWorkspaceRow: View {
    let store: AccountDeletionStore
    let workspace: AccountDeletionPlan.AffectedWorkspace
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: name).font(.body.weight(.medium))
            Text(effect).foregroundStyle(theme.inkSecondary)
            if let count = workspace.memberCount {
                Text("People in it: \(count)").foregroundStyle(theme.inkSecondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
        if workspace.needsConfirmation, !workspace.effect.isBlocker {
            Toggle("Close \(name) for everyone", isOn: confirmed).frame(minHeight: 44)
        }
    }

    private var name: String { workspace.name ?? String(localized: "Unnamed workspace") }

    private var confirmed: Binding<Bool> {
        Binding(
            get: { store.confirmedWorkspaces.contains(workspace.id) },
            set: { store.setConfirmed($0, workspaceID: workspace.id) }
        )
    }

    private var effect: LocalizedStringKey {
        switch workspace.effect {
        case .leave: "You leave this workspace. It goes on without you."
        case .close: "This workspace closes for everyone in it."
        case .transferOwnershipFirst: "You are its only owner. Make someone else an owner first."
        case .cancelSubscriptionFirst: "It has an active subscription. End the subscription first."
        case .unknown: "This version of the app can't tell what happens to this workspace. Update the app or use the web."
        }
    }
}

/// Proof that it is the person, then the last question by name. What is typed here is cleared after
/// each attempt and goes away with this section.
private struct ProofSection: View {
    let store: AccountDeletionStore
    let methods: [AccountDeletionPlan.ProofMethod]
    @Environment(AppModel.self) private var model
    @State private var chosen: AccountDeletionPlan.ProofMethod?
    @State private var secret = ""
    @State private var isAsking = false

    var body: some View {
        Section {
            if methods.count > 1 {
                Picker("Prove it's you with", selection: method) {
                    ForEach(methods, id: \.self) { Text($0.label).tag($0) }
                }
                .frame(minHeight: 44)
            }
            switch method.wrappedValue {
            case .emailedCode: codeRows
            case .password: passwordField
            }
            Button("Delete account", role: .destructive) { isAsking = true }
                .frame(minHeight: 44)
                .disabled(!AccountDeletionStore.isComplete(proof) || store.isWorking)
                .confirmationDialog(title, isPresented: $isAsking, titleVisibility: .visible) {
                    Button("Delete account", role: .destructive, action: submit)
                    Button("Keep my account", role: .cancel) {}
                } message: {
                    Text("You are signed out everywhere right away.")
                }
        } header: {
            Text("Prove it's you")
        }
    }

    @ViewBuilder private var codeRows: some View {
        switch store.code {
        case .notSent:
            Text("Dewee emails a code to the address of your account.")
        case .sending:
            ProgressView("Sending the code…")
        case .sent(let expiresAt):
            if let expiresAt {
                Text("Enter the code from the newest email. It works until \(expiresAt, format: .dateTime.hour().minute()).")
            } else {
                Text("Enter the code from the newest email.")
            }
            TextField("Code from the email", text: $secret)
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
                .frame(minHeight: 44)
        }
        Button(store.code == .notSent ? "Email me a code" : "Email me a new code") {
            secret = ""
            Task { await store.sendCode() }
        }
        .frame(minHeight: 44)
        .disabled(store.isWorking)
    }

    private var passwordField: some View {
        SecureField("Your Dewee password", text: $secret)
            .textContentType(.password)
            .frame(minHeight: 44)
    }

    private var method: Binding<AccountDeletionPlan.ProofMethod> {
        Binding(
            get: { chosen.flatMap { methods.contains($0) ? $0 : nil } ?? methods.first ?? .emailedCode },
            set: {
                chosen = $0
                secret = ""
            }
        )
    }

    private var proof: AccountDeletionConfirmation.Proof {
        switch method.wrappedValue {
        case .emailedCode: .emailedCode(secret.trimmingCharacters(in: .whitespacesAndNewlines))
        case .password: .password(secret)
        }
    }

    private var title: String {
        guard let email = model.shell?.account?.email.plainLine, !email.isEmpty else {
            return String(localized: "Delete your account?")
        }
        return String(localized: "Delete the account \(email)?")
    }

    private func submit() {
        let proof = proof
        let model = model
        secret = ""
        Task {
            await store.submit(proof)
            await model.endSignIn(after: store)
        }
    }
}

extension AccountDeletionPlan.ProofMethod {
    fileprivate var label: LocalizedStringKey {
        switch self {
        case .emailedCode: "A code by email"
        case .password: "Your password"
        }
    }
}
