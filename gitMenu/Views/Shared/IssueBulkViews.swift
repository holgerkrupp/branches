import SwiftUI

/// Close with the server's default reason on tap, or pick one from the menu. Servers that
/// record no reason get a plain button. The single-issue and bulk actions both use it.
struct CloseIssueMenu: View {
    let title: LocalizedStringKey
    let reasons: [IssueCloseReason]
    let perform: (IssueCloseReason?) -> Void

    var body: some View {
        if reasons.isEmpty {
            Button(title, systemImage: "checkmark.circle") { perform(nil) }
        } else {
            Menu {
                ForEach(reasons) { reason in
                    Button(reason.title, systemImage: reason.symbol) { perform(reason) }
                }
            } label: {
                Label(title, systemImage: "checkmark.circle")
            } primaryAction: {
                perform(nil)
            }
        }
    }
}

/// Runs one bulk change at a time and keeps what the bar shows about it.
@MainActor @Observable
final class BulkIssueModel {
    private(set) var isRunning = false
    private(set) var completed = 0
    private(set) var total = 0
    private(set) var change: IssueStateChange?
    private(set) var result: BulkIssueResult?
    private var task: Task<Void, Never>?

    func start(_ change: IssueStateChange, numbers: [Int], releases: ReleaseStore, remote: RemoteRef) {
        guard !isRunning, !numbers.isEmpty else { return }
        isRunning = true; completed = 0; total = numbers.count; self.change = change; result = nil
        task = Task {
            let outcome = await BulkIssueRunner.run(numbers, progress: { count in
                Task { @MainActor in self.completed = count }
            }, perform: { number in
                _ = try await releases.setIssueState(remote, number: number, change: change)
            })
            result = outcome
            completed = total
            isRunning = false
        }
    }

    /// Stops sending new requests; changes already made stay.
    func cancel() { task?.cancel() }
    func dismissResult() { result = nil }
}

/// Selection scope, the selected count and the bulk actions above the issue list.
struct IssueBulkBar: View {
    let releases: ReleaseStore
    let remote: RemoteRef
    let shown: [RemoteIssue]
    /// Every loaded issue in the chosen states, to re-check eligibility when retrying.
    let loaded: [RemoteIssue]
    let isComplete: Bool
    @Binding var selection: IssueSelection
    let isEditingText: Bool
    let loadEverything: () async -> Void

    @State private var model = BulkIssueModel()
    @State private var pending: IssueStateChange?
    @State private var isSelectingAll = false

    private var canWrite: Bool { releases.canWrite(to: remote.host) }
    private var close: (eligible: [RemoteIssue], skipped: Int) { selection.plan(.close(nil), among: shown) }
    private var reopen: (eligible: [RemoteIssue], skipped: Int) { selection.plan(.reopen, among: shown) }
    private var selectedCount: Int { selection.chosen(from: shown).count }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(selectedCount) selected of \(shown.count) matching")
                .font(.headline)
                .accessibilityIdentifier("bulk.count")
            if !isComplete {
                Label("Only the newest \(loaded.count) issues are loaded; more exist on \(remote.host.title).", systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.secondary)
            }
            AdaptiveStack {
                Button(isComplete ? "Select All Matching" : "Load All and Select", systemImage: "checkmark.circle.fill") {
                    Task {
                        isSelectingAll = true
                        if !isComplete { await loadEverything() }
                        selection.selectAll(shown)
                        isSelectingAll = false
                    }
                }
                .keyboardShortcut("a", modifiers: .command)
                // Cmd+A belongs to the text field while it is being edited.
                .disabled(isEditingText || isSelectingAll || model.isRunning)
                .accessibilityIdentifier("bulk.selectAll")
                Button("Deselect All", systemImage: "circle") { selection.deselectAll() }
                    .disabled(selectedCount == 0 || model.isRunning)
                    .accessibilityIdentifier("bulk.deselectAll")
                if isSelectingAll { ProgressView().controlSize(.small) }
            }
            .buttonStyle(.bordered)
            if canWrite {
                AdaptiveStack {
                    CloseIssueMenu(title: "Close Selected (\(close.eligible.count))", reasons: IssueCloseReason.supported(by: remote.host.kind)) { reason in
                        pending = .close(reason)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(close.eligible.isEmpty || model.isRunning)
                    .accessibilityIdentifier("bulk.close")
                    Button("Reopen Selected (\(reopen.eligible.count))", systemImage: "arrow.uturn.backward.circle") { pending = .reopen }
                        .buttonStyle(.bordered)
                        .disabled(reopen.eligible.isEmpty || model.isRunning)
                        .accessibilityIdentifier("bulk.reopen")
                }
            } else {
                Text("Sign in to \(remote.host.title) in Settings to close or reopen issues.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            progress
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
        .confirmationDialog(confirmationTitle, isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }), titleVisibility: .visible) {
            if let change = pending {
                Button(confirmLabel(change)) { run(change, among: plan(change).eligible.map(\.number)) }
                Button("Cancel", role: .cancel) { pending = nil }
            }
        } message: {
            if let change = pending { Text(confirmationMessage(change)) }
        }
    }

    // MARK: Running

    private func plan(_ change: IssueStateChange) -> (eligible: [RemoteIssue], skipped: Int) {
        selection.plan(change, among: shown)
    }

    private func run(_ change: IssueStateChange, among numbers: [Int]) {
        pending = nil
        model.start(change, numbers: numbers, releases: releases, remote: remote)
    }

    @ViewBuilder
    private var progress: some View {
        if model.isRunning {
            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: Double(model.completed), total: Double(max(model.total, 1)))
                HStack {
                    Text("\(model.completed) of \(model.total) done").font(.caption)
                    Spacer()
                    Button("Stop", systemImage: "stop.circle") { model.cancel() }.buttonStyle(.bordered)
                }
            }
        } else if let result = model.result, let change = model.change {
            VStack(alignment: .leading, spacing: 6) {
                Label(summary(result, change), systemImage: result.failed.isEmpty && result.notAttempted.isEmpty ? "checkmark.circle" : "exclamationmark.triangle")
                    .font(.callout)
                if let reason = result.stoppedBecause { Text(reason).font(.caption).foregroundStyle(.secondary) }
                ForEach(result.failed, id: \.number) { failure in
                    Text("#\(failure.number): \(failure.message)").font(.caption).foregroundStyle(.red)
                }
                AdaptiveStack {
                    if !retryable(result, change).isEmpty {
                        Button("Retry \(retryable(result, change).count) Not Changed", systemImage: "arrow.clockwise") {
                            model.start(change, numbers: retryable(result, change), releases: releases, remote: remote)
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    Button("Dismiss") { model.dismissResult() }.buttonStyle(.bordered)
                }
            }
        }
    }

    /// Only those that are still in the list and still need the change, so nothing repeats.
    private func retryable(_ result: BulkIssueResult, _ change: IssueStateChange) -> [Int] {
        let wanted = Set(result.retryable)
        return loaded.filter { wanted.contains($0.number) && change.isEligible($0) }.map(\.number)
    }

    private func summary(_ result: BulkIssueResult, _ change: IssueStateChange) -> String {
        let verb = change.isReopen ? "Reopened" : "Closed"
        var parts = ["\(verb) \(result.succeeded.count)"]
        if !result.failed.isEmpty { parts.append("\(result.failed.count) failed") }
        if !result.notAttempted.isEmpty { parts.append("\(result.notAttempted.count) not attempted") }
        return parts.joined(separator: " · ")
    }

    // MARK: Confirmation

    private var confirmationTitle: String {
        guard let change = pending else { return "" }
        let count = plan(change).eligible.count
        return "\(change.isReopen ? "Reopen" : "Close") \(count) \(count == 1 ? "issue" : "issues") in \(remote.path)?"
    }

    private func confirmLabel(_ change: IssueStateChange) -> String {
        let count = plan(change).eligible.count
        return change.isReopen ? "Reopen \(count)" : "Close \(count)"
    }

    private func confirmationMessage(_ change: IssueStateChange) -> String {
        var text: String
        switch change {
        case .reopen: text = "They will be reopened."
        case .close(nil): text = "They will be closed with \(remote.host.title)’s default reason."
        case .close(let reason?): text = "Reason: \(reason.title)."
        }
        let skipped = plan(change).skipped
        if skipped > 0 {
            text += " \(skipped) selected \(skipped == 1 ? "issue is" : "issues are") already \(change.isReopen ? "open" : "closed") and will be left alone."
        }
        return text + " Labels, assignees and everything else stay as they are."
    }
}
