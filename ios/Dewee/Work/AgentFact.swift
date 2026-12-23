import DeweeFeatures
import SwiftUI

/// The agent something belongs to, by name once the workspace's agents were read.
struct AgentFact: View {
    let title: LocalizedStringKey
    /// The agent's id or key, whichever the server sent.
    let agent: String
    let open: OpenWorkspace

    init(_ title: LocalizedStringKey, agent: String, open: OpenWorkspace) {
        self.title = title
        self.agent = agent
        self.open = open
    }

    var body: some View {
        let names = open.store { AgentNames($0) }
        FactRow(title, Text(verbatim: names.name(of: agent) ?? agent))
            .task(id: ObjectIdentifier(names)) { await names.readIfNeeded() }
    }
}
