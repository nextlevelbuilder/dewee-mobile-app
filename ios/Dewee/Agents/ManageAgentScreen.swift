import DeweeCore
import DeweeFeatures
import SwiftUI

/// What one agent may use, and who is asked before it acts.
struct ManageAgentScreen: View {
    let key: String
    let name: String
    let open: OpenWorkspace
    @Environment(AppModel.self) private var model

    var body: some View {
        let store = open.store { AgentChangeStore($0) }
        Group {
            if store.mayChange {
                ScreenList {
                    AgentChangeRows(store: store, target: .tools(agent: key), open: open)
                    ToolPolicySection(store: store, agent: key, name: name)
                    AgentChangeRows(store: store, target: .oversight(agent: key), open: open)
                    OversightSection(store: store, agent: key, name: name)
                }
            } else {
                CapabilityUnavailableView(
                    state: open.context.role.mayManageWorkspace
                        ? open.context.capabilities.state(of: .agents) : .forbidden,
                    isAskedAtSignIn: model.asksAtSignIn(.agents))
            }
        }
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct ToolPolicySection: View {
    let store: AgentChangeStore
    let agent: String
    let name: String

    @State private var current: ToolPolicyPreview?
    @State private var failure: LoadFailure?
    @State private var profile: ToolProfile?
    @State private var blocked: Set<ToolArea> = []
    @State private var review: ToolPolicyPreview?
    @State private var isReviewing = false
    @State private var isConfirming = false
    @State private var reads = 0
    @Environment(\.theme) private var theme

    var body: some View {
        Section {
            if let current {
                editor(current)
            } else if let failure {
                SectionFailure(failure: failure) { reads += 1 }
            } else {
                ProgressView(agentText("Loading…")).frame(maxWidth: .infinity, minHeight: 44)
            }
        } header: {
            Text(verbatim: agentText("Tools"))
        } footer: {
            Text(verbatim: agentText("Blocked means the agent can't use it, whatever the set of tools says. Finer rules stay as set on the web."))
                .footerNote()
        }
        .task(id: [reads, store.doneCount]) { await read() }
    }

    @ViewBuilder private func editor(_ current: ToolPolicyPreview) -> some View {
        Picker(agentText("Set of tools"), selection: $profile) {
            if ToolProfile(rawValue: current.current.profile) == nil {
                Text(verbatim: agentText("As it is now")).tag(ToolProfile?.none)
            }
            ForEach(ToolProfile.allCases, id: \.self) { profile in
                Text(verbatim: profile.label).tag(ToolProfile?.some(profile))
            }
        }
        .frame(minHeight: 44)
        ForEach(ToolArea.allCases, id: \.self) { area in
            Toggle(isOn: blocks(area)) {
                Text(verbatim: agentText("Block \(area.label)"))
            }
            .frame(minHeight: 44)
        }
        if let review {
            summary(agentText("Now"), review.current)
            summary(agentText("After the change"), review.result)
            Button {
                isConfirming = true
            } label: {
                Text(verbatim: agentText("Apply")).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
            .disabled(!review.changed)
            .confirmationDialog(
                agentText("Change what \(name) can use?"), isPresented: $isConfirming, titleVisibility: .visible
            ) {
                Button(agentText("Apply")) { apply(current, review) }
            }
        } else {
            Button {
                Task { await preview(current) }
            } label: {
                Text(verbatim: agentText("Review changes")).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
            .disabled(isReviewing || edit(current).isEmpty)
        }
        if let failure { SectionFailure(failure: failure) { reads += 1 } }
    }

    private func summary(_ title: String, _ policy: ToolPolicy) -> some View {
        let areas = ToolArea.allCases.filter { policy.blocks($0) }.map(\.label)
        let tools = ToolProfile(rawValue: policy.profile)?.label ?? agentText("A set made on the web")
        let none = agentText("nothing as a whole kind")
        return NoteRow(
            title: title,
            message: agentText("Set: \(tools). Blocked: \(areas.isEmpty ? none : areas.formatted(.list(type: .and))).")
        )
    }

    private func edit(_ current: ToolPolicyPreview) -> ToolPolicyEdit {
        current.current.edit(profile: profile, blocked: blocked)
    }

    private func blocks(_ area: ToolArea) -> Binding<Bool> {
        Binding(
            get: { blocked.contains(area) },
            set: { isOn in
                if isOn { blocked.insert(area) } else { blocked.remove(area) }
                review = nil
            })
    }

    private func read() async {
        failure = nil
        review = nil
        do {
            guard let answer = try await store.preview(agent: agent, ToolPolicyEdit()) else { return }
            current = answer
            profile = ToolProfile(rawValue: answer.current.profile)
            blocked = Set(ToolArea.allCases.filter { answer.current.blocks($0) })
        } catch {
            if !Task.isCancelled { failure = error as? LoadFailure ?? LoadFailure(error) }
        }
    }

    private func preview(_ current: ToolPolicyPreview) async {
        isReviewing = true
        failure = nil
        defer { isReviewing = false }
        let asked = edit(current)
        do {
            let answer = try await store.preview(agent: agent, asked)
            // The choices may have moved while the server answered.
            if asked == edit(current) { review = answer }
        } catch {
            failure = error as? LoadFailure ?? LoadFailure(error)
        }
    }

    private func apply(_ current: ToolPolicyPreview, _ review: ToolPolicyPreview) {
        let change = AgentChange.tools(agent: agent, edit(current), expectedVersion: review.version)
        Task { await store.submit(change) }
    }
}

private struct OversightSection: View {
    let store: AgentChangeStore
    let agent: String
    let name: String

    private enum Question: Equatable {
        case save, replace, turnOff
    }

    @State private var reviewers = OversightReviewers.ownersAndAdmins
    @State private var askAboutEverything = false
    @State private var question: Question?

    var body: some View {
        Section {
            Picker(agentText("Who is asked"), selection: $reviewers) {
                Text(verbatim: agentText("Owners and admins")).tag(OversightReviewers.ownersAndAdmins)
                Text(verbatim: agentText("Owners only")).tag(OversightReviewers.owners)
            }
            .frame(minHeight: 44)
            Toggle(isOn: $askAboutEverything) {
                Text(verbatim: agentText("Also ask before every action in connected services"))
            }
            .frame(minHeight: 44)
            button(agentText("Save oversight"), .save)
            if wasRefusedAsChanged {
                button(agentText("Replace existing settings"), .replace)
            }
            button(agentText("Turn off oversight"), .turnOff)
        } header: {
            Text(verbatim: agentText("Human oversight"))
        } footer: {
            Text(verbatim: agentText("The app can't show the current settings. Named people chosen on the web are replaced when you replace the settings."))
                .footerNote()
        }
        .confirmationDialog(
            title(question ?? .save), isPresented: isAsking, titleVisibility: .visible, presenting: question
        ) { question in
            Button(confirmTitle(question), role: question == .save ? nil : .destructive) { send(question) }
        }
    }

    private var wasRefusedAsChanged: Bool {
        if case .refused(.conflict, _, _) = store.entry(.oversight(agent: agent))?.stage { return true }
        return false
    }

    private var isAsking: Binding<Bool> {
        Binding(get: { question != nil }, set: { if !$0 { question = nil } })
    }

    private func button(_ title: String, _ question: Question) -> some View {
        Button(role: question == .turnOff ? .destructive : nil) {
            self.question = question
        } label: {
            Text(verbatim: title).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        }
    }

    private func title(_ question: Question) -> String {
        switch question {
        case .save: agentText("Change who is asked before \(name) acts?")
        case .replace: agentText("Replace the oversight settings of \(name), including anything set on the web?")
        case .turnOff: agentText("Turn off human oversight for \(name)?")
        }
    }

    private func confirmTitle(_ question: Question) -> String {
        switch question {
        case .save: agentText("Save oversight")
        case .replace: agentText("Replace existing settings")
        case .turnOff: agentText("Turn off oversight")
        }
    }

    private func send(_ question: Question) {
        let settings = OversightChange.set(
            reviewers: reviewers, askAboutEverything: askAboutEverything,
            locale: Bundle.main.preferredLocalizations.first ?? "en")
        let known = store.oversightHashes[agent]
        let change: AgentChange
        switch question {
        // Without a hash this app saw, only an agent with no settings yet is accepted.
        case .save: change = .oversight(agent: agent, settings, expectedHash: known ?? "")
        case .replace: change = .oversight(agent: agent, settings, expectedHash: nil)
        case .turnOff: change = .oversight(agent: agent, .clear, expectedHash: known)
        }
        Task { await store.submit(change) }
    }
}

extension ToolProfile {
    var label: String {
        switch self {
        case .full: agentText("Everything")
        case .messaging: agentText("Chat and research")
        case .coding: agentText("Coding")
        case .minimal: agentText("Only the basics")
        }
    }
}

extension ToolArea {
    var label: String {
        switch self {
        case .web: agentText("the web")
        case .fs: agentText("files")
        case .runtime: agentText("running commands")
        case .ui: agentText("browser and screen")
        case .memory: agentText("memory")
        case .vault: agentText("the knowledge vault")
        case .messaging: agentText("sending messages")
        case .automation: agentText("scheduled work")
        }
    }
}
