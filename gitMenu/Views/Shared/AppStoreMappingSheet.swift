import SwiftUI

struct PortfolioFocusEditor: View {
    let releases: ReleaseStore; let repository: Repository
    @Environment(\.dismiss) private var dismiss
    @State private var focus: PortfolioFocus
    init(releases: ReleaseStore, repository: Repository) { self.releases = releases; self.repository = repository; _focus = State(initialValue: releases.focus(for: repository)) }
    var body: some View {
        NavigationStack {
        Form {
            Section("Portfolio Focus") {
                Picker("Category", selection: $focus.category) { ForEach(PortfolioFocusCategory.allCases, id: \.self) { Text($0.displayName).tag($0) } }
                TextField("Rank (optional)", value: $focus.rank, format: .number)
                TextField("Current goal or reason", text: $focus.goal, axis: .vertical)
                Toggle("Set review date", isOn: Binding(get: { focus.reviewDate != nil }, set: { if !$0 { focus.reviewDate = nil } else { focus.reviewDate = .now } }))
                if focus.reviewDate != nil { DatePicker("Review", selection: Binding(get: { focus.reviewDate ?? .now }, set: { focus.reviewDate = $0 }), displayedComponents: .date) }
                Text("Focus describes deliberate attention, not app worth or task severity.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Portfolio Focus")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { releases.setFocus(focus, for: repository); dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 360)
        #endif
    }
}

/// Chooses the app and release tag format for a repository. Platforms are detected.
struct AppStoreMappingSheet: View {
    let releases: ReleaseStore
    let repository: Repository

    @Environment(\.dismiss) private var dismiss
    @Environment(SubscriptionManager.self) private var subscriptionManager
    @State private var appID = ""
    @State private var tagFormat = "v{version}"
    @State private var branch = ""
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var confirmingRemoval = false

    private var canLink: Bool {
        subscriptionManager.canLinkApp(repository.stableKey, appID: appID.isEmpty ? nil : appID, linked: releases.linkedApps)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Link \(repository.name)") {
                    Picker("App", selection: $appID) {
                        Text("None").tag("")
                        // Keeps the saved choice visible while the list loads.
                        if let saved = releases.mapping(for: repository), !releases.apps.contains(where: { $0.id == saved.appID }) {
                            Text(saved.appName).tag(saved.appID)
                        }
                        ForEach(releases.apps.filter { !releases.isAppHidden($0.id) || $0.id == appID }) { app in
                            Text("\(app.name) — \(app.bundleID)").tag(app.id)
                        }
                    }
                    TextField("Release Tag Format", text: $tagFormat, prompt: Text("v{version}"))
                    Picker("Tracked Branch", selection: $branch) {
                        Text("Default (\(repository.defaultBranchName ?? "none"))").tag("")
                        ForEach(repository.branches) { Text($0.name).tag($0.name) }
                    }
                    Text("Platforms are detected automatically. Use {version} and optionally {build}, matching the tags you create for releases.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if !canLink {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(PaywallReason.apps.summary).foregroundStyle(.secondary)
                        Button("Subscribe…", systemImage: "star", action: subscribe)
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                    }
                } else if !subscriptionManager.isUnlimited, subscriptionManager.freeAppID == nil {
                    Text("The free version stays with the first app you link. Only Pro lets you use others.")
                        .foregroundStyle(.secondary)
                }
                if isLoading {
                    ProgressView("Loading apps…")
                }
                if let errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                }
                if releases.mapping(for: repository) != nil {
                    // Separated from Save/Cancel so it is never hit by accident.
                    Section {
                        Button("Remove Link", systemImage: "link.badge.minus", role: .destructive) {
                            confirmingRemoval = true
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .accessibilityIdentifier("appStoreMapping.removeLink")
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Link App Store App")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }
                        .keyboardShortcut(.cancelAction)
                        .accessibilityIdentifier("appStoreMapping.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let existing = releases.mapping(for: repository)
                        let name = releases.apps.first { $0.id == appID }?.name ?? existing?.appName ?? appID
                        save(AppStoreMapping(
                            appID: appID,
                            appName: name,
                            tagFormat: tagFormat.trimmingCharacters(in: .whitespaces),
                            branch: branch.isEmpty ? nil : branch
                        ))
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(appID.isEmpty || !tagFormat.contains("{version}") || !canLink)
                    .accessibilityIdentifier("appStoreMapping.save")
                }
            }
            .confirmationDialog("Remove link to \(repository.name)?", isPresented: $confirmingRemoval, titleVisibility: .visible) {
                Button("Remove Link", role: .destructive) { save(nil) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("\(repository.name) will no longer be connected to its App Store app. The repository and the App Store app are not deleted.")
            }
        }
        #if os(macOS)
        .frame(width: 480, height: 430)
        #endif
        .task {
            if let mapping = releases.mapping(for: repository) {
                appID = mapping.appID
                tagFormat = mapping.tagFormat
                branch = mapping.branch ?? ""
            }
            if releases.apps.isEmpty {
                isLoading = true
                do {
                    try await releases.loadApps()
                } catch {
                    errorMessage = error.localizedDescription
                }
                isLoading = false
            }
            // Preselects the app the Xcode project belongs to.
            if releases.mapping(for: repository) == nil {
                let found = await releases.detectedApps(for: repository)
                if appID.isEmpty, let app = found.first { appID = app.id }
            }
        }
    }

    /// The paywall is presented by the window, so this sheet closes first.
    private func subscribe() {
        let subscriptionManager = subscriptionManager
        dismiss()
        Task {
            try? await Task.sleep(for: .milliseconds(600))
            subscriptionManager.presentPaywall(.apps)
        }
    }

    private func save(_ mapping: AppStoreMapping?) {
        // Saving the first link fixes the free app.
        if let mapping { subscriptionManager.claimApp(mapping.appID) }
        let releases = releases, repository = repository
        Task { await releases.setMapping(mapping, for: repository) }
        dismiss()
    }
}
