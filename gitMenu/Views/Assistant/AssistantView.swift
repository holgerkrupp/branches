import SwiftUI

/// The chat about one repository, or about several chosen on the dashboard.
struct AssistantView: View {
    let releases: ReleaseStore
    /// Everything the chat may cover.
    let available: [AssistantRepository]
    /// `"dashboard"` or a repository key.
    let id: String

    private var isDashboard: Bool { id == "dashboard" }

    @Environment(\.dismiss) private var dismiss
    @State private var conversation: AssistantConversation?
    @State private var input = ""
    @State private var draft: DraftRequest?
    @FocusState private var isInputFocused: Bool

    private struct DraftRequest: Identifiable {
        let id = UUID()
        let repository: AssistantRepository
        let description: String
    }

    private var excluded: Set<String> {
        get { isDashboard ? releases.assistant.excludedFromDashboard : [] }
        nonmutating set { releases.assistant.excludedFromDashboard = newValue }
    }
    private var scope: [AssistantRepository] { available.filter { !excluded.contains($0.key) } }
    private var availability: AssistantAvailability { releases.assistant.model.availability }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                scopeBar
                Divider()
                transcript
                Divider()
                inputBar
            }
            .navigationTitle(isDashboard ? "Ask About Your Work" : "Ask About \(available.first?.name ?? "Repository")")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button("Clear Conversation", systemImage: "trash") { conversation?.clear() }
                        .disabled(conversation?.messages.isEmpty != false)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 520, idealWidth: 640, minHeight: 480, idealHeight: 640)
        #endif
        .onAppear(perform: connect)
        .onChange(of: scope) { connect() }
        .sheet(item: $draft) { request in
            IssueDraftSheet(releases: releases, repositories: scope, repository: request.repository, description: request.description)
        }
    }

    private func connect() {
        let repositories = scope
        let source = releases.assistantSource(for: repositories)
        let found = releases.assistant.conversation(id, repositories: repositories, source: source)
        found.update(repositories: repositories, source: source)
        conversation = found
        isInputFocused = true
    }

    // MARK: - Scope

    private var scopeBar: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                if isDashboard {
                    Menu {
                        Button("All Repositories") { excluded = [] }
                        Divider()
                        ForEach(available) { repository in
                            Toggle(repository.name, isOn: Binding(
                                get: { !excluded.contains(repository.key) },
                                set: { if $0 { excluded.remove(repository.key) } else { excluded.insert(repository.key) } }
                            ))
                        }
                    } label: {
                        Label("^[\(scope.count) repository](inflect: true) of \(available.count)", systemImage: "square.stack.3d.up")
                    }
                    .fixedSize()
                } else if let repository = available.first {
                    Label(repository.ref.path + " on " + repository.ref.host.title, systemImage: "scope")
                        .lineLimit(1)
                }
                Spacer()
            }
            Text("Runs on this device. The app reads from your Git server; nothing goes to an AI service. Answers and priorities are suggestions, so check them.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(10)
    }

    // MARK: - Messages

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if let explanation = availability.explanation {
                        Label(explanation, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.secondary)
                    }
                    if conversation?.messages.isEmpty != false {
                        suggestions
                    }
                    ForEach(conversation?.messages ?? []) { message in
                        row(message)
                    }
                    if let failure = conversation?.failure {
                        VStack(alignment: .leading, spacing: 6) {
                            Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                            if conversation?.canRetry == true {
                                Button("Try Again") {
                                    connect()
                                    conversation?.retry()
                                }
                            }
                        }
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: conversation?.messages.last?.text) { proxy.scrollTo("end", anchor: .bottom) }
        }
    }

    private var suggestions: some View {
        let texts = isDashboard
            ? ["What should I work on next?", "Which repositories have urgent unresolved work?"]
            : ["What needs attention here?", "Summarize the latest release and what is still open."]
        return VStack(alignment: .leading, spacing: 8) {
            if available.isEmpty {
                Text("Sign in to your Git accounts in Settings, and add repositories, to ask about them.")
                    .foregroundStyle(.secondary)
            } else {
                Text("Ask about issues, pull requests and releases.").foregroundStyle(.secondary)
                ForEach(texts, id: \.self) { text in
                    Button(text) { ask(text) }
                        .multilineTextAlignment(.leading)
                        .disabled(availability != .available || scope.isEmpty)
                }
            }
        }
    }

    @ViewBuilder
    private func row(_ message: AssistantMessage) -> some View {
        switch message.role {
        case .user:
            Text(message.text)
                .textSelection(.enabled)
                .padding(8)
                .background(.tint.opacity(0.15), in: RoundedRectangle(cornerRadius: 10))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .accessibilityLabel("You: \(message.text)")
        case .assistant:
            VStack(alignment: .leading, spacing: 8) {
                if message.text.isEmpty {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(conversation?.phase == .reading ? "Reading from the server…" : "Thinking…")
                            .foregroundStyle(.secondary)
                    }
                } else {
                    // Plain text: what the model writes must not become links.
                    Text(verbatim: message.text).textSelection(.enabled)
                }
                if !message.citations.isEmpty {
                    DisclosureGroup("Read for this answer (\(message.citations.count))") {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(message.citations) { citation($0) }
                        }
                        .padding(.top, 4)
                    }
                    .font(.callout)
                }
                ForEach(message.gaps, id: \.self) { gap in
                    Label(gap, systemImage: "exclamationmark.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func citation(_ citation: AssistantCitation) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 1) {
                if let issue = citation.issue {
                    NavigationLink {
                        IssueDetailView(releases: releases, remote: citation.repository.ref, issue: issue)
                    } label: {
                        Text(citation.label).multilineTextAlignment(.leading)
                    }
                    .buttonStyle(.link)
                } else {
                    Text(citation.label)
                }
                Text(([citation.repository.name] + citation.reasons).joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if IssueMarkdown.isSafeLink(citation.webURL) {
                Link(destination: citation.webURL) { Image(systemName: "arrow.up.forward.square") }
                    .accessibilityLabel("Open \(citation.label) on the web")
            }
        }
    }

    // MARK: - Input

    private var inputBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Ask a question, or describe a task", text: $input, axis: .vertical)
                .lineLimit(1...5)
                .textFieldStyle(.roundedBorder)
                .focused($isInputFocused)
                .onSubmit(send)
            HStack {
                Button("Draft Issue…", systemImage: "square.and.pencil") {
                    guard let repository = draftTarget else { return }
                    draft = DraftRequest(repository: repository, description: draftDescription)
                }
                .disabled(draftTarget == nil || draftDescription.isEmpty)
                Spacer()
                if conversation?.isWorking == true {
                    Button("Stop", systemImage: "stop.fill") { conversation?.cancel() }
                        .keyboardShortcut(.cancelAction)
                } else {
                    Button("Ask", systemImage: "arrow.up.circle.fill", action: send)
                        .keyboardShortcut(.defaultAction)
                        .disabled(!canAsk)
                }
            }
        }
        .padding(10)
    }

    /// What is typed, or else the last thing asked.
    private var draftDescription: String {
        let typed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        return typed.isEmpty ? conversation?.messages.last { $0.role == .user }?.text ?? "" : typed
    }

    /// The repository the description names, or else the first in scope. The review
    /// screen offers the others.
    private var draftTarget: AssistantRepository? {
        scope.first { draftDescription.localizedCaseInsensitiveContains($0.name) } ?? scope.first
    }

    private var canAsk: Bool {
        availability == .available && !scope.isEmpty && !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func send() {
        guard canAsk, conversation?.isWorking == false else { return }
        ask(input)
        input = ""
    }

    /// Connects first, as accounts may have changed since the last question.
    private func ask(_ question: String) {
        connect()
        conversation?.ask(question)
    }
}

#if os(iOS)
private extension PrimitiveButtonStyle where Self == BorderlessButtonStyle {
    static var link: BorderlessButtonStyle { .borderless }
}
#endif

/// The button that opens the chat.
struct AssistantButton: View {
    let releases: ReleaseStore
    let repositories: [AssistantRepository]
    let id: String

    @State private var isOpen = false

    var body: some View {
        Button(id == "dashboard" ? "Ask About Your Work…" : "Ask About This Repository…", systemImage: "bubble.left.and.text.bubble.right") {
            isOpen = true
        }
        .sheet(isPresented: $isOpen) {
            AssistantView(releases: releases, available: repositories, id: id)
        }
    }
}
