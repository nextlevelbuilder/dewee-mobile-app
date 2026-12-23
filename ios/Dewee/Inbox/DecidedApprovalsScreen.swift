import DeweeCore
import DeweeFeatures
import SwiftUI

/// What became of the person's own requests: decided, run, or out of time.
struct DecidedApprovalsScreen: View {
    let store: DecidedApprovalsStore

    var body: some View {
        state
            .navigationTitle("Recently decided")
            .navigationBarTitleDisplayMode(.inline)
            .task(id: ObjectIdentifier(store)) { await store.refresh() }
    }

    @ViewBuilder private var state: some View {
        switch store.phase {
        case .loading:
            ProgressView("Loading…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let failure):
            LoadFailureView(failure: failure, retry: refresh)
        case .loaded:
            if store.approvals.isEmpty, !store.hasUnlisted, store.staleFailure == nil {
                StateView(
                    systemImage: "clock",
                    title: "Nothing decided yet",
                    message: "Your own requests show up here once someone approved or denied them, or they ran out of time.",
                    actionTitle: "Check again",
                    action: refresh
                )
            } else {
                list.refreshable { await store.refresh() }
            }
        }
    }

    private var list: some View {
        ScreenList {
            if let failure = store.staleFailure {
                Section { StaleNotice(failure: failure, retry: refresh) }
            }
            Section {
                ForEach(store.approvals) { approval in
                    NavigationLink(value: ShellStep.work(.approval(id: approval.id))) { DecidedRow(approval: approval) }
                }
            } footer: {
                if store.hasUnlisted {
                    Text("Older ones aren't shown here. See all of them in Dewee on the web.").footerNote()
                }
            }
        }
    }

    private func refresh() {
        Task { await store.refresh() }
    }
}

private struct DecidedRow: View {
    let approval: Approval
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.theme) private var theme

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 4) {
                title
                    .font(.body.weight(.medium))
                    .foregroundStyle(theme.ink)
                    .lineLimit(typeSize.isAccessibilitySize ? 6 : 2)
                Text(approval.progress.label)
                    .font(.callout)
                    .foregroundStyle(theme.inkSecondary)
                if !approval.decisionReason.isEmpty {
                    Text(verbatim: approval.decisionReason)
                        .font(.callout)
                        .foregroundStyle(theme.inkSecondary)
                        .lineLimit(typeSize.isAccessibilitySize ? 6 : 2)
                }
                if let date = approval.settledAt {
                    Text(date, format: .relative(presentation: .named))
                        .font(.footnote)
                        .foregroundStyle(theme.inkSecondary)
                }
            }
        } icon: {
            Image(systemName: approval.progress.systemImage).foregroundStyle(theme.inkSecondary)
        }
        .frame(minHeight: theme.minimumTouchTarget, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var title: Text {
        approval.commandSummary.isEmpty ? Text("Your request") : Text(verbatim: approval.commandSummary)
    }
}
