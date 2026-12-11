import SwiftUI

/// An app's icon from App Store Connect, or from its linked repository.
struct AppIconView: View {
    let url: URL?
    let repository: Repository?
    let size: CGFloat

    var body: some View {
        #if os(macOS)
        if let repository {
            RepositoryIconView(repository: repository, size: size) { storeIcon }
        } else {
            storeIcon.frame(width: size, height: size).accessibilityHidden(true)
        }
        #else
        storeIcon.frame(width: size, height: size).accessibilityHidden(true)
        #endif
    }

    private var storeIcon: some View {
        AsyncImage(url: url) { image in
            image.resizable()
                .scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
        } placeholder: {
            Image(systemName: "app.dashed")
                .font(.system(size: size * 0.7))
                .foregroundStyle(.secondary)
        }
    }
}

/// Every app of the App Store Connect account, linked to a repository or not.
struct AppListView: View {
    let releases: ReleaseStore
    let linkedRepository: (String) -> Repository?
    let apps: [AppStoreApp]
    var sort = AppSort.name
    var values: [String: Double] = [:]
    @Binding var selection: String?

    @AppStorage("showsHiddenApps") private var showsHidden = false

    var body: some View {
        List(selection: $selection) {
            ForEach(apps.filter { showsHidden || !releases.isAppHidden($0.id) }) { app in
                let repository = linkedRepository(app.id)
                HStack(spacing: 8) {
                    AppIconView(url: releases.appIcons[app.id], repository: repository, size: 28)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 4) {
                            Text(app.name).lineLimit(1)
                            if releases.isAppHidden(app.id) {
                                Image(systemName: "eye.slash").font(.caption).foregroundStyle(.secondary)
                                    .accessibilityLabel("Hidden")
                            }
                        }
                        Text(repository?.name ?? "Not linked")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        AppRankingCaption(sort: sort, value: values[app.id])
                        if releases.isRemovedFromSale(app.id) { RemovedFromSaleLabel() }
                        ForEach(releases.isRemovedFromSale(app.id) ? [] : releases.appStatus(app.id, repository: repository)?.platforms ?? []) { platform in
                            if let version = platform.current {
                                Text("\(platform.platform.title) \(version.versionString) · \(version.stateTitle)")
                                    .font(.caption)
                                    .foregroundStyle(version.tint)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
                .tag(app.id)
                .help(app.bundleID)
                .contextMenu { HideAppButton(releases: releases, appID: app.id) }
            }
            HiddenAppsToggle(releases: releases, apps: apps, showsHidden: $showsHidden)
        }
    }
}

struct RemovedFromSaleLabel: View {
    var body: some View {
        Label("Removed from Sale", systemImage: "cart.badge.minus")
            .font(.caption)
            .foregroundStyle(.orange)
    }
}

struct HideAppButton: View {
    let releases: ReleaseStore
    let appID: String

    var body: some View {
        let isHidden = releases.isAppHidden(appID)
        Button(isHidden ? "Unhide App" : "Hide App", systemImage: isHidden ? "eye" : "eye.slash") {
            releases.setAppHidden(!isHidden, appID: appID)
        }
    }
}

/// The way back to hidden apps, at the end of the list.
struct HiddenAppsToggle: View {
    let releases: ReleaseStore
    let apps: [AppStoreApp]
    @Binding var showsHidden: Bool

    var body: some View {
        let count = apps.filter { releases.isAppHidden($0.id) }.count
        if count > 0 {
            Button(showsHidden ? "Hide Hidden Apps" : "Show \(count) Hidden \(count == 1 ? "App" : "Apps")") {
                showsHidden.toggle()
            }
            .buttonStyle(.borderless)
            .font(.caption)
            .selectionDisabled()
        }
    }
}

/// Release state of an app that has no repository yet.
struct AppDetailView: View {
    let releases: ReleaseStore
    let repositories: [Repository]
    let app: AppStoreApp

    @Environment(\.openURL) private var openURL
    @Environment(SubscriptionManager.self) private var subscriptionManager

    private var linkable: [Repository] {
        repositories
            .filter { releases.mapping(for: $0) == nil }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        let status = releases.appStatus(app.id, repository: nil)
        let linked = releases.linkedApps
        let isLocked = subscriptionManager.isAppLocked(app.id, linked: linked)
        // Free users may link their app when no other link exists.
        let canLink = subscriptionManager.isUnlimited
            || linked.isEmpty && (subscriptionManager.freeAppID ?? app.id) == app.id

        Form {
            Section {
                HStack(spacing: 12) {
                    AppIconView(url: releases.appIcons[app.id], repository: nil, size: 56)
                    VStack(alignment: .leading) {
                        Text(app.name).font(.title2.weight(.semibold))
                        Text(app.bundleID).foregroundStyle(.secondary).textSelection(.enabled)
                        if releases.isRemovedFromSale(app.id) { RemovedFromSaleLabel() }
                    }
                }
                AdaptiveStack {
                    Menu("Link to Repository") {
                        ForEach(linkable) { repository in
                            Button(repository.name) {
                                let mapping = AppStoreMapping(appID: app.id, appName: app.name)
                                Task { await releases.setMapping(mapping, for: repository) }
                            }
                        }
                    }
                    .fixedSize()
                    .disabled(linkable.isEmpty || !canLink)
                    HideAppButton(releases: releases, appID: app.id)
                    Button("Open App Store Connect") {
                        if let url = URL(string: "https://appstoreconnect.apple.com/apps/\(app.id)/distribution") {
                            openURL(url)
                        }
                    }
                }
            }

            if !isLocked {
                AppInsightsSections(releases: releases, appID: app.id)

                if let error = releases.errors[app.id] {
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                } else if status == nil {
                    ProgressView("Loading release status…")
                } else if status?.platforms.isEmpty == true {
                    Text("No App Store versions or TestFlight builds yet.").foregroundStyle(.secondary)
                }
                ForEach(status?.platforms ?? []) { platform in
                    Section(platform.platform.title) {
                        AppStorePlatformDetails(status: platform)
                    }
                }
            } else if canLink {
                Text("Link this app to a repository to see its release status, sales and reviews.")
                    .foregroundStyle(.secondary)
            } else {
                LockedView(reason: .apps)
            }
        }
        .formStyle(.grouped)
        .navigationTitle(app.name)
        .task(id: isLocked) {
            if !isLocked { await releases.loadStatus(ofApp: app) }
        }
    }
}
