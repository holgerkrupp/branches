import SwiftUI

/// The repository's issues: a list and the selected issue with its comments.
struct IssuesView: View {
    let releases: ReleaseStore
    let remote: RemoteRef

    @State private var query = IssueQuery()
    @State private var selection: Int?
    /// Stays on screen when closing it moves it to the other list.
    @State private var shown: RemoteIssue?
    @State private var isCreating = false
    @State private var isLoading = false
    @State private var errorMessage: String?
    /// Issues checked for a bulk change; independent of the one open in the detail.
    @State private var isSelecting = false
    @State private var checked = IssueSelection()
    @FocusState private var isEditingSearch: Bool

    /// The lists the chosen state needs: both for All.
    private var lists: [Bool] { query.state == .all ? [true, false] : [query.state == .open] }

    /// `nil` until every needed list has loaded.
    private var loaded: [RemoteIssue]? {
        let parts = lists.map { releases.issueList(remote, open: $0) }
        guard parts.allSatisfy({ $0 != nil }) else { return nil }
        return parts.flatMap { $0 ?? [] }
    }

    private var isComplete: Bool { lists.allSatisfy { releases.isIssueListComplete(remote, open: $0) } }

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
        // Filtered and sorted once for this pass, not once per subview.
        let issues = query.apply(to: loaded ?? [])
        layout(issues)
            .sheet(isPresented: $isCreating) {
                IssueEditorSheet(releases: releases, remote: remote) { issue in
                    query.state = .open
                    shown = issue
                    selection = issue.number
                }
            }
            // A filter change must never leave hidden issues selected.
            .onChange(of: issues.map(\.number)) { checked.prune(toShown: issues) }
    }

    @ViewBuilder
    private func layout(_ issues: [RemoteIssue]) -> some View {
        if isCompact {
            VStack(spacing: 8) {
                controls(issues)
                List {
                    ForEach(issues) { issue in
                        if isSelecting {
                            row(issue)
                        } else {
                            NavigationLink {
                                IssueDetailView(releases: releases, remote: remote, issue: issue)
                            } label: {
                                row(issue)
                            }
                        }
                    }
                }
                .overlay { status(issues) }
            }
            .task(id: query.state) { await load() }
        } else {
            columns(issues)
        }
    }

    private func columns(_ issues: [RemoteIssue]) -> some View {
        HStack(spacing: 0) {
            VStack(spacing: 8) {
                controls(issues)
                List(selection: $selection) {
                    ForEach(issues) { issue in
                        row(issue).tag(issue.number)
                    }
                }
                .overlay { status(issues) }
            }
            .frame(width: 340)
            Divider()
            if let issue = shown, issue.number == selection {
                IssueDetailView(releases: releases, remote: remote, issue: issue)
                    .id(issue.number)
            } else {
                ContentUnavailableView("Select an Issue", systemImage: "smallcircle.filled.circle")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: query.state) { await load() }
        .onChange(of: selection) { _, number in
            if shown?.number != number { shown = (loaded ?? []).first { $0.number == number } }
        }
    }

    private func controls(_ issues: [RemoteIssue]) -> some View {
        VStack(spacing: 6) {
            HStack {
                Picker("State", selection: $query.state) {
                    ForEach(IssueStateFilter.allCases) { Text($0.title).tag($0) }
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
                    .touchTarget()
                    .disabled(isLoading)
                if releases.canWrite(to: remote.host) {
                    Button("New Issue", systemImage: "plus") { isCreating = true }
                        .labelStyle(.iconOnly)
                        .touchTarget()
                } else {
                    Link(destination: remote.host.newIssueURL(remote.path)) { Image(systemName: "plus") }
                        .help("New issue on \(remote.host.title)")
                        .accessibilityLabel("New issue on \(remote.host.title)")
                        .touchTarget()
                }
            }
            TextField("Filter by title", text: $query.text)
                .textFieldStyle(.roundedBorder)
                .focused($isEditingSearch)
                .accessibilityIdentifier("issues.search")
            HStack {
                labelMenu(IssueQuery.labelNames(in: loaded ?? []))
                sortMenu
                if query.isFiltering {
                    Button("Clear Filters", systemImage: "xmark.circle") { query.clearFilters() }
                        .labelStyle(.iconOnly)
                        .touchTarget()
                        .accessibilityIdentifier("issues.clearFilters")
                }
                Spacer()
                Toggle(isOn: $isSelecting.animation()) { Label("Select", systemImage: "checklist") }
                    .toggleStyle(.button)
                    .accessibilityIdentifier("issues.select")
            }
            .buttonStyle(.bordered)
            if isSelecting {
                IssueBulkBar(
                    releases: releases, remote: remote, shown: issues, loaded: loaded ?? [], isComplete: isComplete,
                    selection: $checked, isEditingText: isEditingSearch
                ) { await load(everything: true) }
            } else if !isComplete, loaded != nil {
                Text("Showing the newest \(loaded?.count ?? 0) issues.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding([.horizontal, .top], 10)
    }

    private func labelMenu(_ names: [String]) -> some View {
        Menu {
            ForEach(names, id: \.self) { name in
                Toggle(name, isOn: Binding(
                    get: { query.labels.contains { $0.caseInsensitiveCompare(name) == .orderedSame } },
                    set: { on in
                        query.labels = query.labels.filter { $0.caseInsensitiveCompare(name) != .orderedSame }
                        if on { query.labels.insert(name) }
                    }
                ))
            }
            if names.isEmpty { Text("No labels") }
        } label: {
            Label(query.labels.isEmpty ? "Labels" : "Labels (\(query.labels.count))", systemImage: "tag")
        }
        .accessibilityIdentifier("issues.labels")
    }

    private var sortMenu: some View {
        Menu {
            Picker("Sort By", selection: $query.sort) {
                ForEach(IssueSortKey.allCases) { Text($0.title).tag($0) }
            }
            Picker("Direction", selection: $query.ascending) {
                Text("Ascending").tag(true)
                Text("Descending").tag(false)
            }
        } label: {
            Label("Sort", systemImage: "arrow.up.arrow.down")
        }
        .accessibilityIdentifier("issues.sort")
    }

    private func row(_ issue: RemoteIssue) -> some View {
        let triage = releases.triage(for: RemoteIssueTriageKey(repository: remote.id, number: issue.number))
        return HStack(alignment: .top, spacing: 8) {
            if isSelecting {
                Button(checked.contains(issue.number) ? "Deselect #\(issue.number)" : "Select #\(issue.number)",
                       systemImage: checked.contains(issue.number) ? "checkmark.circle.fill" : "circle") {
                    checked.toggle(issue.number)
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .touchTarget()
                .accessibilityIdentifier("issues.check.\(issue.number)")
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    if !issue.isOpen { Image(systemName: "checkmark.circle").foregroundStyle(.purple).accessibilityLabel("Closed") }
                    Text(issue.title).lineLimit(2)
                }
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
            }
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
    private func status(_ issues: [RemoteIssue]) -> some View {
        if let errorMessage {
            Text(errorMessage).foregroundStyle(.red).multilineTextAlignment(.center).padding()
        } else if loaded != nil, issues.isEmpty {
            Text(query.isFiltering ? "No matching issues" : "No \(query.state == .all ? "" : query.state.rawValue + " ")issues").foregroundStyle(.secondary)
        }
    }

    /// `everything` reads every page; otherwise only the first few.
    private func load(everything: Bool = false) async {
        isLoading = true
        defer { isLoading = false }
        do {
            for open in lists { try await releases.loadIssues(remote, open: open, loadingEverything: everything) }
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
                if issue.isOpen {
                    // The same reasons as the bulk menu; a tap uses the server's default.
                    CloseIssueMenu(title: "Close Issue", reasons: IssueCloseReason.supported(by: remote.host.kind)) { reason in
                        perform { issue = try await releases.setIssueOpen(remote, number: issue.number, open: false, reason: reason) }
                    }
                } else {
                    Button("Reopen Issue", systemImage: "arrow.uturn.backward.circle") {
                        perform { issue = try await releases.setIssueOpen(remote, number: issue.number, open: true) }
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
