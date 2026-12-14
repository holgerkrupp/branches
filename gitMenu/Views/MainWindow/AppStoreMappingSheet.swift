import SwiftUI

/// Chooses the app, platform and release tag format for a repository.
struct AppStoreMappingSheet: View {
    let store: GitMenuStore
    let repository: Repository

    @Environment(\.dismiss) private var dismiss
    @State private var appID = ""
    @State private var platform = AppStorePlatform.iOS
    @State private var tagFormat = "v{version}"
    @State private var branch = ""
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("Link \(repository.name)") {
                    Picker("App", selection: $appID) {
                        Text("None").tag("")
                        // Keeps the saved choice visible while the list loads.
                        if let saved = store.releases.mapping(for: repository), !store.releases.apps.contains(where: { $0.id == saved.appID }) {
                            Text(saved.appName).tag(saved.appID)
                        }
                        ForEach(store.releases.apps) { app in
                            Text("\(app.name) — \(app.bundleID)").tag(app.id)
                        }
                    }
                    Picker("Platform", selection: $platform) {
                        ForEach(AppStorePlatform.allCases) { Text($0.title).tag($0) }
                    }
                    TextField("Release Tag Format", text: $tagFormat, prompt: Text("v{version}"))
                    Picker("Tracked Branch", selection: $branch) {
                        Text("Default (\(repository.defaultBranchName ?? "none"))").tag("")
                        ForEach(repository.branches) { Text($0.name).tag($0.name) }
                    }
                    Text("Use {version} and optionally {build}, matching the tags you create for releases.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if isLoading {
                    ProgressView("Loading apps…")
                }
                if let errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                }
            }
            .formStyle(.grouped)

            HStack {
                if store.releases.mapping(for: repository) != nil {
                    Button("Remove Link", role: .destructive) { save(nil) }
                }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    let existing = store.releases.mapping(for: repository)
                    let name = store.releases.apps.first { $0.id == appID }?.name ?? existing?.appName ?? appID
                    var mapping = AppStoreMapping(
                        appID: appID,
                        appName: name,
                        platform: platform,
                        tagFormat: tagFormat.trimmingCharacters(in: .whitespaces),
                        branch: branch.isEmpty ? nil : branch
                    )
                    if let sku = store.releases.apps.first(where: { $0.id == appID })?.sku {
                        mapping.sku = sku
                        mapping.skuIssuer = store.releases.appStoreKey?.issuerID
                    } else if existing?.appID == appID {
                        mapping.sku = existing?.sku
                        mapping.skuIssuer = existing?.skuIssuer
                    }
                    save(mapping)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(appID.isEmpty || !tagFormat.contains("{version}"))
            }
            .padding()
        }
        .frame(width: 480, height: 420)
        .task {
            if let mapping = store.releases.mapping(for: repository) {
                appID = mapping.appID
                platform = mapping.platform
                tagFormat = mapping.tagFormat
                branch = mapping.branch ?? ""
            }
            guard store.releases.apps.isEmpty else { return }
            isLoading = true
            do {
                try await store.releases.loadApps()
            } catch {
                errorMessage = error.localizedDescription
            }
            isLoading = false
        }
    }

    private func save(_ mapping: AppStoreMapping?) {
        let releases = store.releases, repository = repository
        Task { await releases.setMapping(mapping, for: repository) }
        dismiss()
    }
}
