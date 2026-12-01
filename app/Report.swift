// "Report a problem": collects the same diagnostics as scripts/collect-report.sh as
// text, removes the user name and home paths, shows it for review, then copies the full
// text and opens a prefilled GitHub issue. Nothing is sent by the app itself.
import AppKit
import SwiftUI

enum ProblemReport {
    /// Runs the bundled script off the main thread; answers on main with the cleaned text.
    static func collect(completion: @escaping (String?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/bin/bash")
            task.arguments = [Services.resources + "/collect-report.sh", "--text"]
            let pipe = Pipe(); task.standardOutput = pipe; task.standardError = FileHandle.nullDevice
            var text: String?
            if (try? task.run()) != nil {
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                task.waitUntilExit()
                if let s = String(data: data, encoding: .utf8), !s.isEmpty { text = scrub(s) }
            }
            DispatchQueue.main.async { completion(text) }
        }
    }

    /// Second pass after the script: home folder, any /Users/<name> path, the account
    /// name and the full name. The script already does the first three.
    static func scrub(_ s: String) -> String {
        var out = s.replacingOccurrences(of: NSHomeDirectory(), with: "~")
        out = out.replacingOccurrences(of: #"/Users/[^/\s"']+"#, with: "/Users/<user>", options: .regularExpression)
        for name in [NSUserName(), NSFullUserName()] where name.count >= 3 {
            let escaped = NSRegularExpression.escapedPattern(for: name)
            out = out.replacingOccurrences(of: "\\b\(escaped)\\b", with: "<user>", options: [.regularExpression, .caseInsensitive])
        }
        return out
    }

    /// GitHub issue with a short summary in the body; the full report goes to the
    /// clipboard because a URL holds only a few kilobytes.
    static func issueURL(for report: String) -> URL? {
        let summary = report.components(separatedBy: "===== ").prefix(3).joined(separator: "===== ")
        let clipped = summary.count > 2500 ? String(summary.prefix(2500)) + "\n…" : summary
        let body = """
        \(L10n.t("report.issue.what"))


        \(L10n.t("report.issue.expected"))


        <details><summary>Diagnostics summary</summary>

        ```
        \(clipped.trimmingCharacters(in: .whitespacesAndNewlines))
        ```
        </details>

        \(L10n.t("report.issue.paste"))

        """
        var c = URLComponents(string: Links.newIssue)
        c?.queryItems = [
            URLQueryItem(name: "title", value: "Problem: "),
            URLQueryItem(name: "body", value: body),
        ]
        return c?.url
    }

    static func send(_ report: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(report, forType: .string)
        if let url = issueURL(for: report) { NSWorkspace.shared.open(url) }
    }
}

final class ReportModel: ObservableObject {
    @Published var text: String?
    @Published var failed = false
    @Published var zipNote = ""
}

/// Preview window: what will be shared, and the two ways to share it.
struct ReportView: View {
    @ObservedObject var model: ReportModel
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.t("report.title")).font(.system(size: 15, weight: .semibold))
                Text(L10n.t("report.explain")).font(.system(size: 12)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Group {
                if let text = model.text {
                    ReportTextView(text: text)
                } else {
                    VStack(spacing: 8) {
                        if model.failed {
                            Image(systemName: "exclamationmark.triangle").foregroundStyle(Theme.warning)
                            Text(L10n.t("report.failed")).font(.system(size: 12))
                        } else {
                            ProgressView().controlSize(.small)
                            Text(L10n.t("report.working")).font(.system(size: 12)).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.card))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.hairline))
            if !model.zipNote.isEmpty {
                Text(model.zipNote).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                Button(L10n.t("report.zip")) {
                    model.zipNote = L10n.t("report.working")
                    Services.reportProblem { zip in model.zipNote = L10n.t(zip == nil ? "report.failed" : "report.saved") }
                }
                Spacer()
                Button(L10n.t("common.cancel"), action: close).keyboardShortcut(.cancelAction)
                Button(L10n.t("report.copy")) {
                    if let t = model.text { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(t, forType: .string) }
                }
                .disabled(model.text == nil)
                Button(L10n.t("report.open")) {
                    if let t = model.text { ProblemReport.send(t); close() }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(model.text == nil)
            }
        }
        .padding(18)
        .frame(width: 560, height: 520)
        .navigationTitle(L10n.t("report.title"))
    }
}

/// Read-only, selectable monospaced text. NSTextView handles a long log without
/// laying out one giant SwiftUI Text.
struct ReportTextView: NSViewRepresentable {
    let text: String
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        if let tv = scroll.documentView as? NSTextView {
            tv.isEditable = false
            tv.isSelectable = true
            tv.drawsBackground = false
            tv.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
            tv.textContainerInset = NSSize(width: 8, height: 8)
            tv.string = text
            tv.setAccessibilityLabel(L10n.t("report.title"))
        }
        return scroll
    }
    func updateNSView(_ v: NSScrollView, context: Context) {
        if let tv = v.documentView as? NSTextView, tv.string != text { tv.string = text }
    }
}
