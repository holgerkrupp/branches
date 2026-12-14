import SwiftUI

/// The repository's issues: a list and the selected issue with its comments.
struct IssuesView: View {
    let releases: ReleaseStore
    let remote: RemoteRef

    @State private var showsOpen = true
    @State private var search = ""
    @State private var selection: Int?
    /// Stays on screen when closing it moves it to the other list.
    @State private var shown: RemoteIssue?
    @State private var isCreating = false
    @State private var isLoading = false
    @State private var errorMessage: String?

    private var all: [RemoteIssue]? { releases.issueList(remote, open: showsOpen) }

    private var issues: [RemoteIssue] {
        (all ?? []).filter { issue in
            search.isEmpty || issue.title.localizedCaseInsensitiveContains(search) || "#\(issue.number)".contains(search)
                || issue.labels.contains { $0.name.localizedCaseInsensitiveContains(search) }
        }
    }

    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif

    private var isCompact: Bool {
        #if os(iOS)
        sizeClass == .compact
        #else
        false
        #endif
    }

    var body: some View {
        layout
            .sheet(isPresented: $isCreating) {
                IssueEditorSheet(releases: releases, remote: remote) { issue in
                    showsOpen = true
                    shown = issue
                    selection = issue.number
                }
            }
    }

    @ViewBuilder
    private var layout: some View {
        if isCompact {
            VStack(spacing: 8) {
                controls
                List {
                    ForEach(issues) { issue in
                        NavigationLink {
                            IssueDetailView(releases: releases, remote: remote, issue: issue)
                        } label: {
                            row(issue)
                        }
                    }
                }
                .overlay { status }
            }
            .task(id: showsOpen) { await load() }
        } else {
            columns
        }
    }

    private var columns: some View {
        HStack(spacing: 0) {
            VStack(spacing: 8) {
                controls
                list
            }
            .frame(width: 320)
            Divider()
            if let issue = shown, issue.number == selection {
                IssueDetailView(releases: releases, remote: remote, issue: issue)
                    .id(issue.number)
            } else {
                ContentUnavailableView("Select an Issue", systemImage: "smallcircle.filled.circle")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: showsOpen) { await load() }
        .onChange(of: selection) { _, number in
            if shown?.number != number { shown = (all ?? []).first { $0.number == number } }
        }
    }

    private var controls: some View {
        VStack(spacing: 6) {
            HStack {
                Picker("State", selection: $showsOpen) {
                    Text("Open").tag(true)
                    Text("Closed").tag(false)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Spacer()
                if isLoading { ProgressView().controlSize(.small) }
                Button("Refresh", systemImage: "arrow.clockwise") {
                    Task { await CachingTransport.$asksServer.withValue(true) { await load() } }
                }
                    .labelStyle(.iconOnly)
                    .disabled(isLoading)
                if releases.canWrite(to: remote.host) {
                    Button("New Issue", systemImage: "plus") { isCreating = true }
                        .labelStyle(.iconOnly)
                } else {
                    Link(destination: remote.host.newIssueURL(remote.path)) { Image(systemName: "plus") }
                        .help("New issue on \(remote.host.title)")
                        .accessibilityLabel("New issue on \(remote.host.title)")
                }
            }
            TextField("Search issues", text: $search)
                .textFieldStyle(.roundedBorder)
        }
        .padding([.horizontal, .top], 10)
    }

    private var list: some View {
        List(selection: $selection) {
            ForEach(issues) { issue in
                row(issue).tag(issue.number)
            }
        }
        .overlay { status }
    }

    private func row(_ issue: RemoteIssue) -> some View {
        let triage = releases.triage(for: RemoteIssueTriageKey(repository: remote.id, number: issue.number))
        return VStack(alignment: .leading, spacing: 3) {
            Text(issue.title).lineLimit(2)
            HStack(spacing: 6) {
                Text("#\(issue.number)")
                if issue.commentCount > 0 {
                    Label("\(issue.commentCount)", systemImage: "bubble")
                        .labelStyle(.titleAndIcon)
                }
                ForEach(issue.labels.prefix(3), id: \.name) { IssueLabelView(label: $0) }
                Text(triage.priority.title)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }.contextMenu { triageMenu(issue: issue) }
    }

    @ViewBuilder private func triageMenu(issue: RemoteIssue) -> some View {
        let key = RemoteIssueTriageKey(repository: remote.id, number: issue.number)
        let current = releases.triage(for: key)
        Menu("Priority") { ForEach(WorkPriority.allCases, id: \.self) { value in Button(value.title) { releases.setTriage(WorkTriage(priority: value, impact: current.impact, effort: current.effort), for: key) } } }
        Menu("Impact") { ForEach(WorkImpact.allCases, id: \.self) { value in Button(value.title) { releases.setTriage(WorkTriage(priority: current.priority, impact: value, effort: current.effort), for: key) } } }
        Menu("Effort") { ForEach(WorkEffort.allCases, id: \.self) { value in Button(value.title) { releases.setTriage(WorkTriage(priority: current.priority, impact: current.impact, effort: value), for: key) } } }
        Button("Clear Triage") { releases.setTriage(WorkTriage(), for: key) }
    }

    @ViewBuilder
    private var status: some View {
        if let errorMessage {
            Text(errorMessage).foregroundStyle(.red).multilineTextAlignment(.center).padding()
        } else if all != nil, issues.isEmpty {
            Text(search.isEmpty ? (showsOpen ? "No open issues" : "No closed issues") : "No matching issues").foregroundStyle(.secondary)
        }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            try await releases.loadIssues(remote, open: showsOpen)
            errorMessage = nil
        } catch is CancellationError {
        } catch {
            if !Task.isCancelled { errorMessage = error.localizedDescription }
        }
    }
}

private struct IssueLabelView: View {
    let label: RemoteIssue.Label

    var body: some View {
        Text(label.name)
            .lineLimit(1)
            .padding(.horizontal, 5)
            .background(color.opacity(0.25), in: Capsule())
    }

    private var color: Color {
        guard let value = Int(label.color, radix: 16) else { return .secondary }
        return Color(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}

struct IssueDetailView: View {
    let releases: ReleaseStore
    let remote: RemoteRef

    @State private var issue: RemoteIssue
    @State private var comments: [RemoteComment] = []
    @State private var draft = ""
    @State private var isEditing = false
    @State private var isWorking = false
    @State private var errorMessage: String?

    init(releases: ReleaseStore, remote: RemoteRef, issue: RemoteIssue) {
        self.releases = releases
        self.remote = remote
        _issue = State(initialValue: issue)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("\(issue.title) #\(issue.number)")
                    .font(.title2.weight(.semibold))
                    .textSelection(.enabled)
                AdaptiveStack {
                    Label(issue.isOpen ? "Open" : "Closed", systemImage: issue.isOpen ? "smallcircle.filled.circle" : "checkmark.circle")
                        .foregroundStyle(issue.isOpen ? .green : .purple)
                    Text("\(issue.author) · \(day(issue.created))")
                        .foregroundStyle(.secondary)
                    ForEach(issue.labels, id: \.name) { IssueLabelView(label: $0) }
                    Spacer(minLength: 0)
                    Link("Open on \(remote.host.title)", destination: issue.webURL)
                }
                .font(.callout)
                Divider()
                text(issue.body)

                ForEach(comments) { comment in
                    GroupBox {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("\(comment.author) · \(day(comment.created))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            text(comment.body)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(4)
                    }
                }
                if let errorMessage {
                    Text(errorMessage).foregroundStyle(.red)
                }
                actions
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .environment(\.openURL, OpenURLAction { url in
            IssueMarkdown.isSafeLink(url) ? .systemAction : .discarded
        })
        .task {
            guard issue.commentCount > 0 else { return }
            await loadComments()
        }
        .sheet(isPresented: $isEditing) {
            IssueEditorSheet(releases: releases, remote: remote, issue: issue) { issue = $0 }
        }
    }

    @ViewBuilder
    private var actions: some View {
        if releases.canWrite(to: remote.host) {
            TextEditor(text: $draft)
                .frame(minHeight: 80)
                .padding(4)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
                .accessibilityLabel("New comment")
            AdaptiveStack {
                Button("Comment") {
                    perform {
                        try await releases.addComment(remote, issue: issue.number, body: draft)
                        draft = ""
                        await loadComments()
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("Edit…") { isEditing = true }
                Button(issue.isOpen ? "Close Issue" : "Reopen Issue") {
                    perform {
                        issue = try await releases.setIssueOpen(remote, number: issue.number, open: !issue.isOpen)
                    }
                }
                if isWorking { ProgressView().controlSize(.small) }
            }
            .disabled(isWorking)
        } else {
            Text("Sign in to \(remote.host.title) in Settings to comment, edit or close issues.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    private func perform(_ change: @escaping () async throws -> Void) {
        isWorking = true
        errorMessage = nil
        Task {
            do {
                try await change()
            } catch {
                errorMessage = error.localizedDescription
            }
            isWorking = false
        }
    }

    private func loadComments() async {
        do {
            comments = try await releases.comments(remote, issue: issue.number)
        } catch {
            if !Task.isCancelled { errorMessage = error.localizedDescription }
        }
    }

    private func day(_ value: Date?) -> String {
        value?.formatted(date: .abbreviated, time: .omitted) ?? ""
    }

    private func text(_ body: String) -> some View {
        let source = IssueMarkdown.prepare(body, projectURL: remote.host.kind == .gitlab ? remote.webURL : nil)
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        let formatted = (try? AttributedString(markdown: source, options: options)) ?? AttributedString(source)
        return Group {
            if source.isEmpty {
                Text("No description").foregroundStyle(.secondary)
            } else {
                Text(formatted).textSelection(.enabled)
            }
        }
    }
}
