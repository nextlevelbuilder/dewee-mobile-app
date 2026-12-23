import DeweeFeatures
import SwiftUI
import UIKit

/// Reports one answer. The app sends nothing itself: the person chooses what goes in, sees exactly
/// that text, and hands it over on the support page or in an app of their choice.
struct AnswerReportView: View {
    @State private var report: AnswerReport
    let supportPage: URL?

    @State private var wasCopied = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.theme) private var theme

    init(report: AnswerReport, supportPage: URL?) {
        _report = State(initialValue: report)
        self.supportPage = supportPage
    }

    var body: some View {
        NavigationStack {
            Form {
                reasons
                note
                contents
                preview
                handOver
            }
            .navigationTitle("Report this answer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
            .onChange(of: report) { wasCopied = false }
        }
    }

    private var reasons: some View {
        Section("What's wrong with it?") {
            ForEach(AnswerReport.Reason.allCases) { reason in
                Button { report.reason = reason } label: {
                    HStack {
                        Text(verbatim: reason.name).foregroundStyle(theme.ink)
                        Spacer()
                        if report.reason == reason { Image(systemName: "checkmark").accessibilityHidden(true) }
                    }
                    .frame(minHeight: theme.minimumTouchTarget)
                    .contentShape(Rectangle())
                }
                .accessibilityAddTraits(report.reason == reason ? .isSelected : [])
            }
        }
    }

    private var note: some View {
        Section("Anything to add? (optional)") {
            TextField("Your note", text: $report.note, axis: .vertical)
                .lineLimit(2...8)
        }
    }

    private var contents: some View {
        Section {
            if !report.answer.isEmpty { Toggle("The answer", isOn: $report.includesAnswer) }
            if report.question != nil { Toggle("The message you sent before it", isOn: $report.includesQuestion) }
            Toggle("Technical details", isOn: $report.includesDetails)
        } header: {
            Text("What to include")
        } footer: {
            Text("Nothing from this chat is included unless you turn it on. Technical details are ids that help support find this answer.").footerNote()
        }
    }

    private var preview: some View {
        Section("This is exactly what you share") {
            Text(verbatim: text)
                .font(.callout)
                .textSelection(.enabled)
        }
    }

    private var handOver: some View {
        Section {
            if let supportPage {
                Button {
                    UIPasteboard.general.string = text
                    wasCopied = true
                    openURL(supportPage)
                } label: {
                    Text("Copy report and open the support page").frame(minHeight: theme.minimumTouchTarget)
                }
            }
            ShareLink(item: text) {
                Label("Send another way", systemImage: "square.and.arrow.up")
                    .frame(minHeight: theme.minimumTouchTarget)
            }
        } footer: {
            footer.footerNote()
        }
        .disabled(!report.isReady)
    }

    @ViewBuilder private var footer: some View {
        if !report.isReady {
            Text("Choose a reason first.")
        } else if wasCopied {
            Text("Copied. Paste the report into the form on the support page.")
        } else if supportPage != nil {
            Text("Dewee sends nothing by itself. Paste the report into the form on the support page, or share it by mail.")
        } else {
            Text("Dewee sends nothing by itself. Share the report with your workspace's administrator.")
        }
    }

    private var text: String {
        report.text(
            labels: AnswerReport.Labels(
                title: String(localized: "Report about an answer in Dewee"), reason: String(localized: "Reason"),
                note: String(localized: "Note"), answer: String(localized: "The answer"),
                question: String(localized: "The message you sent before it"), details: String(localized: "Technical details")),
            reasonName: { $0.name }, appVersion: "iOS \(SupportView.appVersion)")
    }
}
