import SwiftUI

/// Names a new tag or branch for a commit on the server.
struct NewRefSheet: View {
    let commit: String
    let isTag: Bool
    /// Tag names taken from recent App Store submissions.
    var suggestions: [ReleaseTagSuggestion] = []
    let create: (String) async throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var isWorking = false
    @State private var errorMessage: String?

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isValid: Bool { !trimmed.isEmpty && !trimmed.contains(where: \.isWhitespace) }

    var body: some View {
        NavigationStack {
            Form {
                TextField(isTag ? "Tag name" : "Branch name", text: $name, prompt: Text(isTag ? "v1.0" : "feature/new-branch"))
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                if !suggestions.isEmpty {
                    Section("App Store Submissions") {
                        ForEach(suggestions, id: \.tag) { suggestion in
                            Button("\(suggestion.tag)  —  \(suggestion.detail)") { name = suggestion.tag }
                        }
                    }
                }
                if let errorMessage {
                    Text(errorMessage).foregroundStyle(.red)
                }
            }
            .formStyle(.grouped)
            .navigationTitle("\(isTag ? "Tag" : "Branch at") \(String(commit.prefix(7)))")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create", action: submit).disabled(!isValid || isWorking)
                }
            }
        }
        #if os(macOS)
        .frame(width: 420, height: suggestions.isEmpty ? 180 : 340)
        #endif
    }

    private func submit() {
        isWorking = true
        errorMessage = nil
        Task {
            do {
                try await create(trimmed)
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
            isWorking = false
        }
    }
}

/// The tags and branches of a repository, with deletion.
struct RefsSheet: View {
    struct Refs {
        var branches: [String]
        var tags: [String]
        /// Branches that stay, such as the default branch.
        var protected: Set<String>
    }

    let load: () async throws -> Refs
    /// The last argument asks to delete a local tag on the remote as well.
    let delete: (_ name: String, _ isTag: Bool, _ onRemote: Bool) async throws -> Void
    var offersRemoteDeletion = false

    @Environment(\.dismiss) private var dismiss
    @State private var refs: Refs?
    @State private var pending: (name: String, isTag: Bool)?
    @State private var errorMessage: String?
    @State private var isWorking = false

    func offeringRemoteDeletion(_ offers: Bool) -> RefsSheet {
        var copy = self
        copy.offersRemoteDeletion = offers
        return copy
    }

    var body: some View {
        NavigationStack {
            List {
                if let errorMessage {
                    Text(errorMessage).foregroundStyle(.red)
                }
                if let refs {
                    section("Branches", refs.branches, isTag: false, protected: refs.protected)
                    section("Tags", refs.tags, isTag: true, protected: [])
                } else if errorMessage == nil {
                    ProgressView().frame(maxWidth: .infinity)
                }
            }
            .navigationTitle("Tags and Branches")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .confirmationDialog(
                "Delete \(pending?.isTag == true ? "tag" : "branch") “\(pending?.name ?? "")”?",
                isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                titleVisibility: .visible
            ) {
                if let pending {
                    Button("Delete", role: .destructive) { remove(pending.name, isTag: pending.isTag, onRemote: false) }
                    if pending.isTag, offersRemoteDeletion {
                        Button("Delete Here and on the Remote", role: .destructive) {
                            remove(pending.name, isTag: true, onRemote: true)
                        }
                    }
                }
            }
        }
        #if os(macOS)
        .frame(width: 420, height: 480)
        #endif
        .task { await reload() }
    }

    private func section(_ title: String, _ names: [String], isTag: Bool, protected: Set<String>) -> some View {
        Section(title) {
            if names.isEmpty {
                Text("None").foregroundStyle(.secondary)
            }
            ForEach(names, id: \.self) { name in
                HStack {
                    Text(name).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    if !protected.contains(name) {
                        Button("Delete", systemImage: "trash", role: .destructive) { pending = (name, isTag) }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                            .touchTarget()
                            .disabled(isWorking)
                            .accessibilityLabel("Delete \(name)")
                    }
                }
            }
        }
    }

    private func reload() async {
        do {
            refs = try await load()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func remove(_ name: String, isTag: Bool, onRemote: Bool) {
        isWorking = true
        errorMessage = nil
        Task {
            do {
                try await delete(name, isTag, onRemote)
                await reload()
            } catch {
                errorMessage = error.localizedDescription
            }
            isWorking = false
        }
    }
}

extension ReleaseStore {
    /// Tags and branches as the server has them.
    func refsSheet(for ref: RemoteRef, defaultBranch: String?, onChange: @escaping () -> Void = {}) -> RefsSheet {
        RefsSheet {
            var main = defaultBranch
            if main == nil { main = try await self.remoteRepository(ref).defaultBranch }
            return RefsSheet.Refs(
                branches: try await self.remoteBranches(ref),
                tags: try await self.remoteTags(ref),
                protected: main.map { [$0] } ?? []
            )
        } delete: { name, isTag, _ in
            try await self.deleteRef(ref, name: name, isTag: isTag)
            onChange()
        }
    }

    func tagSuggestions(for repository: Repository) -> [ReleaseTagSuggestion] {
        mapping(for: repository).flatMap { status(for: repository)?.tagSuggestions(for: $0) } ?? []
    }
}
