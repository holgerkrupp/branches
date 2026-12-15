import SwiftUI

/// The review screen of a drafted issue. Nothing reaches the server before Create.
struct IssueDraftSheet: View {
    let releases: ReleaseStore
    let repositories: [AssistantRepository]
    let description: String

    @Environment(\.dismiss) private var dismiss
    @State private var session: IssueDraftSession
    @State private var work: Task<Void, Never>?

    init(releases: ReleaseStore, repositories: [AssistantRepository], repository: AssistantRepository, description: String) {
        self.releases = releases
        self.repositories = repositories
        self.description = description
        _session = State(initialValue: IssueDraftSession(repository: repository, submitter: releases, model: releases.assistant.model))
    }

    private var isBusy: Bool { session.phase == .generating || session.phase == .submitting }

    var body: some View {
        NavigationStack {
            Form {
                if case let .created(issue) = session.phase {
                    created(issue)
                } else {
                    fields
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Review Issue")
            .toolbar {
                if case .created = session.phase {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                } else {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") {
                            work?.cancel()
                            dismiss()
                        }
                        .disabled(session.phase == .submitting)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Create Issue") { Task { await session.submit() } }
                            .disabled(!session.canSubmit || session.blocker != nil)
                    }
                }
            }
        }
        #if os(macOS)
        .frame(width: 560, height: 600)
        #endif
        .interactiveDismissDisabled(session.phase == .submitting)
        .onAppear { work = Task { await session.generate(from: description) } }
        .onDisappear { work?.cancel() }
    }

    @ViewBuilder
    private var fields: some View {
        Section {
            Picker("Repository", selection: Binding(get: { session.repository }, set: { repository in
                session.choose(repository)
                work = Task { await session.loadOptions() }
            })) {
                ForEach(repositories) { Text($0.ref.path).tag($0) }
            }
            .disabled(isBusy)
            if let blocker = session.blocker {
                Label(blocker, systemImage: "lock").foregroundStyle(.secondary)
            }
        } footer: {
            Text("Check everything before creating. The issue is sent to \(session.repository.ref.host.title) only when you press Create Issue.")
        }

        if session.phase == .generating {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Drafting on this device…").foregroundStyle(.secondary)
                Spacer()
                Button("Stop") { work?.cancel() }
            }
        }

        Section("Title") {
            TextField("Title", text: $session.draft.title, axis: .vertical)
                .labelsHidden()
        }
        .disabled(isBusy)
        Section("Description") {
            TextEditor(text: $session.draft.body)
                .frame(minHeight: 160)
                .accessibilityLabel("Description")
        }
        .disabled(isBusy)

        if let options = session.options {
            if !options.labels.isEmpty {
                Section("Labels") {
                    ForEach(options.labels) { label in
                        Toggle(label.name, isOn: Binding(
                            get: { session.draft.labels.contains(label.name) },
                            set: { isOn in
                                session.draft.labels.removeAll { $0 == label.name }
                                if isOn { session.draft.labels.append(label.name) }
                            }
                        ))
                    }
                }
                .disabled(isBusy)
            }
            if !options.assignees.isEmpty {
                Section("Assignees") {
                    ForEach(options.assignees) { person in
                        Toggle(person.login, isOn: Binding(
                            get: { session.assignees.contains(person.login) },
                            set: { if $0 { session.assignees.insert(person.login) } else { session.assignees.remove(person.login) } }
                        ))
                    }
                }
                .disabled(isBusy)
            }
            if options.target.canLabel == false {
                Text("Your account may not set labels or assignees in this repository.").foregroundStyle(.secondary)
            }
        }

        if let notice = session.notice {
            Label(notice, systemImage: "info.circle").foregroundStyle(.secondary)
        }
        if let error = session.errorMessage {
            Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
        }
        if session.phase == .submitting {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Creating…").foregroundStyle(.secondary)
            }
        }
    }

    private func created(_ issue: RemoteIssue) -> some View {
        Section {
            Label("Created issue #\(issue.number) in \(session.repository.ref.path)", systemImage: "checkmark.circle.fill")
            Text(issue.title)
            if IssueMarkdown.isSafeLink(issue.webURL) {
                Link("Open Issue #\(issue.number) on the Web", destination: issue.webURL)
            }
            if let notice = session.notice {
                Text(notice).foregroundStyle(.secondary)
            }
        }
    }
}
