#if os(iOS)
import SwiftUI

/// The iPhone and iPad app: the main window's content, reading history from GitHub.
@main
struct BranchesMobileApp: App {
    @State private var releases = ReleaseStore(library: CloudLibrary.open())
    @State private var subscriptionManager = SubscriptionManager()

    var body: some Scene {
        WindowGroup {
            MobileRootView(releases: releases, subscriptionManager: subscriptionManager)
                .task { subscriptionManager.start() }
        }
    }
}
#endif
