import DeweeCore
import DeweeFeatures
import SwiftUI

/// How one run went, step by step.
struct TraceScreen: View {
    let id: String
    let open: OpenWorkspace

    var body: some View {
        let id = id
        LiveReadView(open: open, read: LiveRead<RunTrace>(open.context) {
            try await $0.relay.trace(workspaceID: $0.workspaceID, traceID: id, tokens: $0.tokens)
        }) { trace in
            summary(trace)
            Section {
                if trace.spans.isEmpty { NoteRow(title: activityText("No steps were recorded")) }
                let indents = depths(trace.spans)
                ForEach(trace.spans) { span in
                    NoteRow(title: title(span), message: detail(span))
                        .padding(.leading, CGFloat(min(indents[span.id] ?? 0, 3)) * 12)
                }
            } header: {
                Text(verbatim: activityText("Steps"))
            } footer: {
                if trace.spanCount > trace.spans.count {
                    Text(verbatim: activityText("Not every step is shown here.")).footerNote()
                }
            }
            Section {
                TechnicalDetails(rows: [("Trace ID", trace.id)])
            }
        }
        .navigationTitle(activityText("Run details"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func summary(_ trace: RunTrace) -> some View {
        Section {
            let name = trace.name.plainLine
            Text(verbatim: name.isEmpty ? activityText("Run") : name).font(.headline)
            value(activityText("Status"), trace.status.plainLine)
            value(activityText("Why it stopped"), trace.stopReason?.plainLine ?? "")
            value(activityText("Started"), trace.startedAt.map(MoreFormat.dateTime) ?? "")
            value(activityText("Took"), trace.durationMS.map(seconds) ?? "")
            value(activityText("Words in"), trace.inputTokens.map { activityText("\(MoreFormat.count($0)) tokens") } ?? "")
            value(activityText("Words out"), trace.outputTokens.map { activityText("\(MoreFormat.count($0)) tokens") } ?? "")
            value(activityText("Cost"), trace.cost.map { MoreFormat.money($0, "USD") } ?? "")
        }
    }

    @ViewBuilder private func value(_ name: String, _ text: String) -> some View {
        if !text.isEmpty { LabeledContent(name, value: text) }
    }

    private func title(_ span: RunTrace.Span) -> String {
        let name = (span.toolName ?? span.name).plainLine
        return name.isEmpty ? activityText("Step") : name
    }

    private func detail(_ span: RunTrace.Span) -> String {
        [span.model?.plainLine, span.status.plainLine, span.durationMS.map(seconds), span.hookDecision?.plainLine]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func seconds(_ milliseconds: Double) -> String {
        activityText("\((milliseconds / 1000).formatted(.number.precision(.fractionLength(0...1)))) seconds")
    }

    private func depths(_ spans: [RunTrace.Span]) -> [String: Int] {
        let parents = Dictionary(spans.compactMap { span in span.parentID.map { (span.id, $0) } }, uniquingKeysWith: { first, _ in first })
        var result: [String: Int] = [:]
        for span in spans {
            var depth = 0
            var current = span.id
            var seen: Set<String> = [current]
            while let parent = parents[current], seen.insert(parent).inserted {
                depth += 1
                current = parent
            }
            result[span.id] = depth
        }
        return result
    }
}
