#if os(macOS)
import SwiftUI

@main
struct MenuBarGitApp: App {
    @State private var store: GitMenuStore
    @State private var credentialsStore: HostCredentialsStore
    @State private var subscriptionManager: SubscriptionManager

    init() {
        let persistedData = UserDefaults.standard.data(forKey: GitMenuStore.repositoriesKey)
            ?? UserDefaults.standard.data(forKey: "recentRepositories")
            ?? UserDefaults.standard.data(forKey: "recentRepositoryBookmarks")
            ?? Data()
        let credentialsData = UserDefaults.standard.data(forKey: "gitHostAccounts") ?? Data()
        let subscriptionManager = SubscriptionManager()
        // Moves any token of an earlier version to the Keychain before the first refresh.
        _credentialsStore = State(
            initialValue: HostCredentialsStore(persistedData: credentialsData)
        )
        _store = State(
            initialValue: GitMenuStore(
                service: GitService.mock,
                subscriptionManager: subscriptionManager,
                persistedRepositoriesData: persistedData,
                releases: ReleaseStore(library: CloudLibrary.open())
            )
        )
        _subscriptionManager = State(initialValue: subscriptionManager)
    }

    var body: some Scene {
        MenuBarExtra("gitMenu", image: "git-branch.symbols") {
            GitPopoverView(store: store, subscriptionManager: subscriptionManager)
                .persistedWindowSize(
                    widthKey: "menuPanelWidth",
                    heightKey: "menuPanelHeight",
                    defaultSize: CGSize(width: 500, height: 690),
                    minSize: CGSize(width: 440, height: 560),
                    maxSize: CGSize(width: 860, height: 1200)
                )
                .task {
                    subscriptionManager.start()
                }
        }
        .menuBarExtraStyle(.window)
        .windowResizability(.contentMinSize)

        Window("gitMenu", id: "main") {
            MainWindowView(store: store, subscriptionManager: subscriptionManager)
                .persistedWindowSize(
                    widthKey: "mainWindowWidth",
                    heightKey: "mainWindowHeight",
                    defaultSize: CGSize(width: 1180, height: 780),
                    minSize: CGSize(width: 900, height: 560),
                    maxSize: CGSize(width: 2200, height: 1600)
                )
                .managesActivationPolicy()
                .task {
                    subscriptionManager.start()
                }
        }
        .windowResizability(.contentMinSize)
        .defaultLaunchBehavior(.suppressed)

        Settings {
            SettingsView(
                store: store,
                credentialsStore: credentialsStore,
                subscriptionManager: subscriptionManager
            )
            .managesActivationPolicy()
        }
    }
}
#endif
