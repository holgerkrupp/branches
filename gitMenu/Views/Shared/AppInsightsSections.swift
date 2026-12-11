import SwiftUI

/// Performance and reviews of one App Store app, for any overview form.
struct AppInsightsSections: View {
    let releases: ReleaseStore
    let appID: String

    @Environment(SubscriptionManager.self) private var subscriptionManager

    var body: some View {
        if releases.hasAppStoreCredentials, !subscriptionManager.isAppLocked(appID, linked: releases.linkedApps) {
            if let app = releases.apps.first(where: { $0.id == appID }), app.sku != nil {
                if !releases.insights.vendorNumber.isEmpty {
                    LifetimeRevenueSection(releases: releases, app: app).id("lifetime-" + app.id)
                }
                PerformanceSection(releases: releases, app: app).id(app.id)
                ReviewsSection(releases: releases, app: app).id("reviews-" + app.id)
            } else {
                // The app list carries the SKU that sales reports refer to.
                Section("Performance") {
                    Text("Loading app details…")
                        .foregroundStyle(.secondary)
                        .task(id: appID) { try? await releases.loadApps() }
                }
            }
        }
    }
}
