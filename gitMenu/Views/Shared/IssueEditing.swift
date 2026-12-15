import SwiftUI

/// Writes a new issue or changes the title and text of one.
struct IssueEditorSheet: View {
    let releases: ReleaseStore
    let remote: RemoteRef
    var issue: RemoteIssue?
    var onSaved: (RemoteIssue) -> Void = { _ in }

    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var text = ""
    @State private var isWorking = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                TextField("Title", text: $title)
                Section("Description") {
                    TextEditor(text: $text)
                        .frame(minHeight: 180)
                        .accessibilityLabel("Description")
                }
                if let errorMessage {
                    Text(errorMessage).foregroundStyle(.red)
                }
            }
            .formStyle(.grouped)
            .navigationTitle(issue.map { "Edit Issue #\($0.number)" } ?? "New Issue")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(issue == nil ? "Create" : "Save", action: save)
                        .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty || isWorking)
                }
            }
        }
        #if os(macOS)
        .frame(width: 520, height: 440)
        #endif
        .interactiveDismissDisabled(isWorking)
        .onAppear {
            title = issue?.title ?? ""
            text = issue?.body ?? ""
        }
    }

    private func save() {
        isWorking = true
        errorMessage = nil
        Task {
            do {
                let saved: RemoteIssue
                if let issue {
                    saved = try await releases.updateIssue(
                        remote, number: issue.number,
                        title: title == issue.title ? nil : title,
                        body: text == issue.body ? nil : text
                    )
                } else {
                    saved = try await releases.createIssue(remote, title: title, body: text)
                }
                onSaved(saved)
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
            isWorking = false
        }
    }
}
