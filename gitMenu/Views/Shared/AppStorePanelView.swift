import SwiftUI

/// App Store Connect release information of a linked repository.
struct AppStorePanelView: View {
    let releases: ReleaseStore
    let repository: Repository
    let mapping: AppStoreMapping
    let onEdit: () -> Void
    /// Set where the reviews have a view of their own; the rating then shows here.
    var onShowReviews: (() -> Void)?

    @Environment(\.openURL) private var openURL
    @Environment(SubscriptionManager.self) private var subscriptionManager
    @State private var showsReleaseEditor = false

    var body: some View {
        if subscriptionManager.isAppLocked(mapping.appID, linked: releases.linkedApps) {
            Section("App Store — \(mapping.appName)") {
                LockedView(
                    reason: .apps,
                    chooseTitle: subscriptionManager.freeAppID == nil ? "Keep This App Free" : nil
                ) {
                    subscriptionManager.claimApp(mapping.appID)
                }
                Button("Edit Mapping…", action: onEdit)
            }
        } else {
            details
        }
    }

    @ViewBuilder
    private var details: some View {
        let status = releases.status(for: repository)

        Section("App Store — \(mapping.appName)") {
            if let onShowReviews, releases.hasAppStoreCredentials {
                RatingLine(releases: releases, appID: mapping.appID, onShowReviews: onShowReviews)
            }
            if let error = releases.errors[repository.stableKey] {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            }
            if !releases.hasAppStoreCredentials {
                Text("Add an App Store Connect key in Settings to update this.").foregroundStyle(.secondary)
            }
            if let status, status.platforms.isEmpty {
                Text("No App Store versions or TestFlight builds yet.").foregroundStyle(.secondary)
            } else if status == nil {
                Text("Not fetched yet.").foregroundStyle(.secondary)
            }

            AdaptiveStack {
                Button("Prepare Release", systemImage: "shippingbox") { showsReleaseEditor = true }
                    .disabled(!releases.hasAppStoreCredentials)
                Button("Open App Store Connect") {
                    if let url = URL(string: "https://appstoreconnect.apple.com/apps/\(mapping.appID)/distribution") {
                        openURL(url)
                    }
                }
                Button("Edit Mapping…", action: onEdit)
                Spacer(minLength: 0)
                if let fetched = status?.fetchedAt {
                    Text("Updated \(fetched.formatted(.relative(presentation: .named)))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Button("Refresh") { Task { await releases.synchronize([repository]) } }
                    .disabled(releases.isSyncing || !releases.hasAppStoreCredentials)
            }
        }

        ForEach(status?.platforms ?? []) { platform in
            Section(platform.platform.title) {
                AppStorePlatformDetails(status: platform)
            }
        }
        .sheet(isPresented: $showsReleaseEditor) {
            ReleaseEditorView(releases: releases, appID: mapping.appID, appName: mapping.appName, initialPlatform: status?.platforms.first?.platform)
        }
    }
}

struct ReleaseEditorView: View {
    let releases: ReleaseStore
    let appID: String
    let appName: String
    let initialPlatform: AppStorePlatform?

    @Environment(\.dismiss) private var dismiss
    @State private var platform: AppStorePlatform
    @State private var versions: [AppStoreVersion] = []
    @State private var selectedVersion: AppStoreVersion?
    @State private var localizations: [AppStoreVersionLocalization] = []
    @State private var selectedLocalization: AppStoreVersionLocalization?
    @State private var whatsNew = ""
    @State private var newVersion = ""
    @State private var isLoading = true
    @State private var isWriting = false
    @State private var confirmation: PendingWrite?
    @State private var errorMessage: String?

    init(releases: ReleaseStore, appID: String, appName: String, initialPlatform: AppStorePlatform?) {
        self.releases = releases; self.appID = appID; self.appName = appName; self.initialPlatform = initialPlatform
        _platform = State(initialValue: initialPlatform ?? .iOS)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Target") {
                    Picker("Platform", selection: $platform) { ForEach(AppStorePlatform.allCases) { Text($0.title).tag($0) } }
                    if !versions.isEmpty {
                        Picker("Version", selection: Binding(get: { selectedVersion?.id ?? "" }, set: { id in selectedVersion = versions.first { $0.id == id }; Task { await loadLocalizations() } })) {
                            ForEach(versions, id: \.id) { version in Text("\(version.versionString) · \(version.stateTitle)").tag(version.id ?? "") }
                        }
                    }
                    HStack { TextField("New version", text: $newVersion); Button("Create", systemImage: "plus") { confirmation = .create }.buttonStyle(.bordered) }
                }
                if let selectedLocalization {
                    Section("What's New · \(selectedLocalization.locale)") {
                        TextEditor(text: $whatsNew).frame(minHeight: 140)
                        Text("\(whatsNew.count)/4,000").font(.caption).foregroundStyle(whatsNew.count > 4_000 ? .red : .secondary)
                        Button("Save Metadata") { confirmation = .metadata }
                    }
                }
                if let errorMessage { Text(errorMessage).foregroundStyle(.red) }
                if isLoading { ProgressView() }
            }
            .navigationTitle("Prepare \(appName)")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Refresh") { Task { await load() } }.disabled(isLoading || isWriting) }
            }
            .task { await load() }
            .confirmationDialog("Confirm App Store Connect change", isPresented: Binding(get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }), titleVisibility: .visible) {
                Button("Confirm", role: .destructive) { let action = confirmation; confirmation = nil; Task { await perform(action) } }
                Button("Cancel", role: .cancel) { confirmation = nil }
            } message: { Text(summary) }
        }
    }

    private enum PendingWrite { case create, metadata }
    private var summary: String {
        switch confirmation { case .create: return "Create version \(newVersion) for \(appName) on \(platform.title)?"; case .metadata: return "Write What's New to version \(selectedVersion?.versionString ?? "") for \(selectedLocalization?.locale ?? "")?"; case nil: return "" }
    }

    private func load() async {
        guard let client = releases.releaseClient() else { errorMessage = "Add an App Store Connect API key first."; isLoading = false; return }
        isLoading = true; defer { isLoading = false }
        do { versions = try await client.versions(appID: appID)[platform] ?? []; selectedVersion = versions.first; await loadLocalizations() }
        catch { errorMessage = error.localizedDescription }
    }

    private func loadLocalizations() async {
        guard let id = selectedVersion?.id, let client = releases.releaseClient() else { return }
        do { localizations = try await client.localizations(versionID: id); selectedLocalization = localizations.first; whatsNew = selectedLocalization?.whatsNew ?? "" }
        catch { errorMessage = error.localizedDescription }
    }

    private func perform(_ action: PendingWrite?) async {
        guard let action, let client = releases.releaseClient() else { return }
        isWriting = true; defer { isWriting = false }
        do {
            switch action {
            case .create:
                guard !newVersion.isEmpty else { throw AppStoreConnectError.server(status: 422, message: "Enter a version number.") }
                _ = try await client.createVersion(appID: appID, platform: platform, versionString: newVersion)
                newVersion = ""; await load()
            case .metadata:
                guard let versionID = selectedVersion?.id, let localization = selectedLocalization else { return }
                _ = try await client.updateLocalizationIfUnchanged(versionID: versionID, localizationID: localization.id, expected: localization, field: .whatsNew, value: whatsNew)
                await loadLocalizations()
            }
        } catch { errorMessage = error.localizedDescription }
    }
}

/// Version, state, build and history of one platform.
struct AppStorePlatformDetails: View {
    let status: AppStorePlatformStatus

    var body: some View {
        // Each item must be a direct child of the Form section. Wrapping all
        // items in this view makes iOS measure them as one flexible row.
        ForEach(detailRows) { row in
            switch row {
            case .version(let value):
                LabeledContent("Version", value: value)
            case .state(let value, let symbol, let tint):
                LabeledContent("State") {
                    Label(value, systemImage: symbol).foregroundStyle(tint)
                }
            case .statusSince(let value):
                LabeledContent("Status Since", value: value)
            case .build(let value):
                LabeledContent("Build", value: value)
            case .uploaded(let value):
                LabeledContent("Build Uploaded", value: value)
            case .liveVersion(let value):
                LabeledContent("Live Version", value: value)
            case .newerBuild(let value):
                LabeledContent("Newer TestFlight Build", value: value)
            case .history:
                DisclosureGroup("Observed Status Changes") {
                    ForEach(status.history.reversed(), id: \.self) { transition in
                        LabeledContent(
                            "\(transition.versionString) · \(AppStoreVersion.title(for: transition.state))",
                            value: transition.date.formatted(date: .abbreviated, time: .omitted)
                        )
                    }
                }
            case .empty:
                Text("No App Store version yet.").foregroundStyle(.secondary)
            }
        }
    }

    private var detailRows: [DetailRow] {
        guard let current = status.current else { return [.empty] }

        var rows: [DetailRow] = [
            .version(current.versionString),
            .state(current.stateTitle, current.symbolName, current.tint)
        ]
        if let changed = status.statusChangedDate {
            rows.append(.statusSince(changed.formatted(date: .abbreviated, time: .omitted)))
        }
        if let build = current.buildNumber { rows.append(.build(build)) }
        if let uploaded = current.uploadedDate {
            rows.append(.uploaded(uploaded.formatted(date: .abbreviated, time: .shortened)))
        }
        if let live = status.live, live.versionString != current.versionString {
            rows.append(.liveVersion(live.versionString))
        }
        if let build = status.newerBuild {
            rows.append(.newerBuild([build.version, "(\(build.buildNumber))", build.uploadedDate?.formatted(date: .abbreviated, time: .omitted)]
                .compactMap { $0 }.joined(separator: " ")))
        }
        if !status.history.isEmpty { rows.append(.history) }
        return rows
    }

    private enum DetailRow: Identifiable {
        case version(String)
        case state(String, String, Color)
        case statusSince(String)
        case build(String)
        case uploaded(String)
        case liveVersion(String)
        case newerBuild(String)
        case history
        case empty

        var id: String {
            switch self {
            case .version: "version"
            case .state: "state"
            case .statusSince: "statusSince"
            case .build: "build"
            case .uploaded: "uploaded"
            case .liveVersion: "liveVersion"
            case .newerBuild: "newerBuild"
            case .history: "history"
            case .empty: "empty"
            }
        }
    }
}
