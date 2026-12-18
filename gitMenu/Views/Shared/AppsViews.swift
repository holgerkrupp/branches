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

/// Release state of an app that has no repository yet.
struct AppDetailView: View {
    let releases: ReleaseStore
    let repositories: [Repository]
    let app: AppStoreApp
    var opensWith = RepositoryDetailMode.overview

    @Environment(\.openURL) private var openURL
    @Environment(SubscriptionManager.self) private var subscriptionManager
    @State private var mode = RepositoryDetailMode.overview
    @State private var showsReviews = false
    @State private var showsPlan = false
    @State private var showsAssets = false

    private var linkable: [Repository] {
        repositories
            .filter { releases.mapping(for: $0) == nil }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private var isLocked: Bool {
        subscriptionManager.isAppLocked(app.id, linked: releases.linkedApps)
    }

    var body: some View {
        Group {
            #if os(macOS)
            switch mode {
            case .reviews where !isLocked: ReviewsPage(releases: releases, app: app)
            case .plan: PlanView(releases: releases, appID: app.id)
            case .assets where !isLocked: AppStoreAssetsPage(releases: releases, appID: app.id, appName: app.name).id(app.id)
            default: overview
            }
            #else
            overview
            #endif
        }
        #if os(macOS)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("View", selection: $mode) {
                    Text(RepositoryDetailMode.overview.rawValue).tag(RepositoryDetailMode.overview)
                    if !isLocked, releases.hasAppStoreCredentials {
                        Text(RepositoryDetailMode.reviews.rawValue).tag(RepositoryDetailMode.reviews)
                    }
                    Text(RepositoryDetailMode.plan.rawValue).tag(RepositoryDetailMode.plan)
                    if !isLocked, releases.hasAppStoreCredentials {
                        Text(RepositoryDetailMode.assets.rawValue).tag(RepositoryDetailMode.assets)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
        }
        #endif
        .navigationTitle(app.name)
        .onAppear {
            mode = opensWith
            #if os(iOS)
            showsReviews = opensWith == .reviews
            showsPlan = opensWith == .plan
            #endif
        }
        .task(id: isLocked) {
            if !isLocked { await releases.loadStatus(ofApp: app) }
        }
    }

    private var overview: some View {
        let linked = releases.linkedApps
        // Free users may link their app when no other link exists.
        let canLink = subscriptionManager.isUnlimited
            || linked.isEmpty && (subscriptionManager.freeAppID ?? app.id) == app.id

        return SectionColumns {
            if !isLocked {
                AppOverviewCards(
                    releases: releases,
                    item: SidebarItem(id: .app(app.id), repository: nil, app: app),
                    appID: app.id
                ) { destination in
                    #if os(macOS)
                    mode = destination
                    #else
                    if destination == .assets { showsAssets = true } else { showsPlan = true }
                    #endif
                } showReviews: {
                    #if os(macOS)
                    mode = .reviews
                    #else
                    showsReviews = true
                    #endif
                }
            }
        } content: {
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
                    if !isLocked {
                        #if os(macOS)
                        StoreAssetsLink(releases: releases, appID: app.id, appName: app.name) { mode = .assets }
                        #else
                        StoreAssetsLink(releases: releases, appID: app.id, appName: app.name)
                        #endif
                    }
                    HideAppButton(releases: releases, appID: app.id)
                    Button("Open App Store Connect") {
                        if let url = URL(string: "https://appstoreconnect.apple.com/apps/\(app.id)/distribution") {
                            openURL(url)
                        }
                    }
                }
            }

            #if os(iOS)
            Section {
                NavigationLink("Plan") {
                    PlanView(releases: releases, appID: app.id).navigationTitle("Plan")
                }
                .badge(releases.plan(for: nil, appID: app.id).openCount)
            }
            .navigationDestination(isPresented: $showsPlan) {
                PlanView(releases: releases, appID: app.id).navigationTitle("Plan")
            }
            .navigationDestination(isPresented: $showsAssets) {
                AppStoreAssetsPage(releases: releases, appID: app.id, appName: app.name).navigationTitle("Store Assets")
            }
            #endif

            if !isLocked {
            } else if canLink {
                Text("Link this app to a repository to see its release status, sales and reviews.")
                    .foregroundStyle(.secondary)
            } else {
                LockedView(reason: .apps)
            }
        }
        #if os(iOS)
        .sheet(isPresented: $showsReviews) {
            OverviewSheet(title: "Ratings & Reviews") {
                Form { ReviewsSection(releases: releases, app: app) }
            }
        }
        #endif
    }
}
