import SwiftUI

/// The repository's GitHub issues: a list and the selected issue with its comments.
struct IssuesView: View {
    let store: GitMenuStore
    let fullName: String

    @State private var state = "open"
    @State private var search = ""
    @State private var selection: Int?
    @State private var isLoading = false
    @State private var errorMessage: String?

    private var releases: ReleaseStore { store.releases }
    private var all: [GitHubIssue]? { releases.issueLists["\(fullName)|\(state)"] }

    private var issues: [GitHubIssue] {
        (all ?? []).filter { issue in
            search.isEmpty || issue.title.localizedCaseInsensitiveContains(search) || "#\(issue.number)".contains(search)
                || issue.labels.contains { $0.name.localizedCaseInsensitiveContains(search) }
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 8) {
                controls
                list
            }
            .frame(width: 320)
            Divider()
            if let issue = (all ?? []).first(where: { $0.number == selection }) {
                IssueDetailView(store: store, fullName: fullName, issue: issue)
                    .id(issue.number)
            } else {
                ContentUnavailableView("Select an Issue", systemImage: "smallcircle.filled.circle")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: state) { await load() }
    }

    private var controls: some View {
        VStack(spacing: 6) {
            HStack {
                Picker("State", selection: $state) {
                    Text("Open").tag("open")
                    Text("Closed").tag("closed")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Spacer()
                if isLoading { ProgressView().controlSize(.small) }
                Button("Refresh", systemImage: "arrow.clockwise") { Task { await load() } }
                    .labelStyle(.iconOnly)
                    .disabled(isLoading)
                if let url = URL(string: "https://github.com/\(fullName)/issues/new") {
                    Link(destination: url) { Image(systemName: "plus") }
                        .help("New issue on GitHub")
                        .accessibilityLabel("New issue on GitHub")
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
                VStack(alignment: .leading, spacing: 3) {
                    Text(issue.title).lineLimit(2)
                    HStack(spacing: 6) {
                        Text("#\(issue.number)")
                        if issue.commentCount > 0 {
                            Label("\(issue.commentCount)", systemImage: "bubble")
                                .labelStyle(.titleAndIcon)
                        }
                        ForEach(issue.labels.prefix(3), id: \.name) { IssueLabelView(label: $0) }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                .tag(issue.number)
            }
        }
        .overlay {
            if let errorMessage {
                Text(errorMessage).foregroundStyle(.red).multilineTextAlignment(.center).padding()
            } else if all != nil, issues.isEmpty {
                Text(search.isEmpty ? "No \(state) issues" : "No matching issues").foregroundStyle(.secondary)
            }
        }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            try await releases.loadIssues(fullName, state: state)
            errorMessage = nil
        } catch is CancellationError {
        } catch {
            if !Task.isCancelled { errorMessage = error.localizedDescription }
        }
    }
}

private struct IssueLabelView: View {
    let label: GitHubIssue.Label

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

private struct IssueDetailView: View {
    let store: GitMenuStore
    let fullName: String
    let issue: GitHubIssue

    @State private var comments: [GitHubComment] = []
    @State private var errorMessage: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("\(issue.title) #\(issue.number)")
                    .font(.title2.weight(.semibold))
                    .textSelection(.enabled)
                HStack(spacing: 8) {
                    Label(issue.isOpen ? "Open" : "Closed", systemImage: issue.isOpen ? "smallcircle.filled.circle" : "checkmark.circle")
                        .foregroundStyle(issue.isOpen ? .green : .purple)
                    Text("\(issue.user?.login ?? "Unknown") · \(day(issue.createdAt))")
                        .foregroundStyle(.secondary)
                    ForEach(issue.labels, id: \.name) { IssueLabelView(label: $0) }
                    Spacer()
                    Link("Open on GitHub", destination: issue.webURL)
                }
                .font(.callout)
                Divider()
                text(issue.body)

                ForEach(comments) { comment in
                    GroupBox {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("\(comment.user?.login ?? "Unknown") · \(day(comment.createdAt))")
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
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .environment(\.openURL, OpenURLAction { url in
            IssueMarkdown.isSafeLink(url) ? .systemAction : .discarded
        })
        .task {
            guard issue.commentCount > 0 else { return }
            do {
                comments = try await store.releases.comments(fullName, issue: issue.number)
            } catch {
                if !Task.isCancelled { errorMessage = error.localizedDescription }
            }
        }
    }

    private func day(_ value: String) -> String {
        (try? Date(value, strategy: .iso8601))?.formatted(date: .abbreviated, time: .omitted) ?? value
    }

    private func text(_ body: String?) -> some View {
        let source = IssueMarkdown.prepare(body ?? "")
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
