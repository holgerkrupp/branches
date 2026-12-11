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
    }
}

/// Version, state, build and history of one platform.
struct AppStorePlatformDetails: View {
    let status: AppStorePlatformStatus

    var body: some View {
        if let current = status.current {
            LabeledContent("Version", value: current.versionString)
            LabeledContent("State") {
                Label(current.stateTitle, systemImage: current.symbolName).foregroundStyle(current.tint)
            }
            if let changed = status.statusChangedDate {
                LabeledContent("Status Since", value: changed.formatted(date: .abbreviated, time: .omitted))
            }
            if let build = current.buildNumber {
                LabeledContent("Build", value: build)
            }
            if let uploaded = current.uploadedDate {
                LabeledContent("Build Uploaded", value: uploaded.formatted(date: .abbreviated, time: .shortened))
            }
            if let live = status.live, live.versionString != current.versionString {
                LabeledContent("Live Version", value: live.versionString)
            }
        } else {
            Text("No App Store version yet.").foregroundStyle(.secondary)
        }
        if let build = status.newerBuild {
            LabeledContent("Newer TestFlight Build") {
                Text([build.version, "(\(build.buildNumber))", build.uploadedDate?.formatted(date: .abbreviated, time: .omitted)]
                    .compactMap { $0 }.joined(separator: " "))
            }
        }
        if !status.history.isEmpty {
            DisclosureGroup("Observed Status Changes") {
                ForEach(status.history.reversed(), id: \.self) { transition in
                    LabeledContent(
                        "\(transition.versionString) · \(AppStoreVersion.title(for: transition.state))",
                        value: transition.date.formatted(date: .abbreviated, time: .omitted)
                    )
                }
            }
        }
    }
}
