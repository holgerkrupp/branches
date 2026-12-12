#if os(macOS)
import SwiftUI

@main
struct MenuBarGitApp: App {
    @State private var store: GitMenuStore
    @State private var subscriptionManager: SubscriptionManager
    @State private var agents: MCPController

    init() {
        let persistedData = UserDefaults.standard.data(forKey: GitMenuStore.repositoriesKey)
            ?? UserDefaults.standard.data(forKey: "recentRepositories")
            ?? UserDefaults.standard.data(forKey: "recentRepositoryBookmarks")
            ?? Data()
        let subscriptionManager = SubscriptionManager()
        let releases = ReleaseStore(library: CloudLibrary.open())
        // Tokens saved by earlier versions, before the first refresh.
        let accountsKey = "gitHostAccounts"
        if let accounts = UserDefaults.standard.data(forKey: accountsKey), releases.importLegacyAccounts(accounts) {
            UserDefaults.standard.removeObject(forKey: accountsKey)
        }
        let store = GitMenuStore(
            service: GitService.mock,
            subscriptionManager: subscriptionManager,
            persistedRepositoriesData: persistedData,
            releases: releases
        )
        let agents = MCPController(store: store, subscriptionManager: subscriptionManager)
        _store = State(initialValue: store)
        _subscriptionManager = State(initialValue: subscriptionManager)
        _agents = State(initialValue: agents)
        // Does nothing unless the user turned it on; no window has to be open.
        Task { agents.start() }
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
        .defaultLaunchBehavior(AppPreferences.macLaunchChoice == .fullApp ? .automatic : .suppressed)

        Settings {
            SettingsView(
                store: store,
                subscriptionManager: subscriptionManager,
                agents: agents
            )
            .managesActivationPolicy()
        }
    }
}
#endif
