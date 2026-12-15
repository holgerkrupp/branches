#if os(macOS)
import AppKit
import AppIntents
import SwiftUI

@main
struct MenuBarGitApp: App {
    @NSApplicationDelegateAdaptor private var appDelegate: MacAppDelegate
    /// Read once: changing the startup choice applies to the next launch.
    private let opensMainWindow: Bool
    private let opensWelcomeWindow: Bool
    @State private var store: GitMenuStore
    @State private var subscriptionManager: SubscriptionManager
    @State private var agents: MCPController

    init() {
        // Before anything else writes preferences.
        let launch = MacLaunch()
        let stored = UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "")
        launch.prepare(storedKeys: Set((stored ?? [:]).keys))
        opensMainWindow = launch.opensAtLaunch(.main)
        opensWelcomeWindow = launch.opensAtLaunch(.welcome)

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
        AppDependencyManager.shared.add(dependency: store)
        _subscriptionManager = State(initialValue: subscriptionManager)
        _agents = State(initialValue: agents)
        // Does nothing unless the user turned it on; no window has to be open.
        Task { agents.start() }
    }

    var body: some Scene {
        MenuBarExtra {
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
        } label: {
            MenuBarIcon(delegate: appDelegate)
        }
        .menuBarExtraStyle(.window)
        .windowResizability(.contentMinSize)

        Window("gitMenu", id: MacWindowID.main.rawValue) {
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
        .defaultLaunchBehavior(opensMainWindow ? .presented : .suppressed)
        // The startup choice alone decides, not the windows left open at quit.
        .restorationBehavior(.disabled)

        Window("Welcome to Branches", id: MacWindowID.welcome.rawValue) {
            WelcomeWindowView(store: store, subscriptionManager: subscriptionManager)
                .managesActivationPolicy()
                .task {
                    subscriptionManager.start()
                }
        }
        .windowResizability(.contentMinSize)
        .defaultSize(width: 680, height: 640)
        .defaultLaunchBehavior(opensWelcomeWindow ? .presented : .suppressed)
        .restorationBehavior(.disabled)

        Settings {
            SettingsView(
                store: store,
                subscriptionManager: subscriptionManager,
                agents: agents
            )
            .managesActivationPolicy()
        }
        .commands {
            CommandGroup(after: .windowArrangement) {
                Button("Open Branches Window") {
                    NSApp.activate(ignoringOtherApps: true)
                    NSApp.windows.first { $0.identifier?.rawValue == MacWindowID.main.rawValue }?.makeKeyAndOrderFront(nil)
                }
                Button("Refresh") {
                    Task {
                        await CachingTransport.$asksServer.withValue(true) {
                            await store.refreshInBackground()
                        }
                    }
                }
            }
            CommandMenu("View") {
                Button("Show Portfolio Overview") { store.showsDashboard = true }
                    .keyboardShortcut("1", modifiers: [.command])
                Button("Toggle Sidebar") { NSApp.keyWindow?.firstResponder?.tryToPerform(#selector(NSSplitViewController.toggleSidebar(_:)), with: nil) }
                    .keyboardShortcut("s", modifiers: [.command, .control])
            }
            CommandMenu("Repository") {
                Button("Show in Finder") {
                    if let repository = store.selectedRepository, !repository.source.isRemote {
                        NSWorkspace.shared.activateFileViewerSelecting([repository.url])
                    }
                }
                .disabled(store.selectedRepository?.source.isRemote != false)
                Button("Copy Repository URL") {
                    guard let url = store.selectedRepository?.originWebURL else { return }
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(url.absoluteString, forType: .string)
                }
                .disabled(store.selectedRepository?.originWebURL == nil)
            }
        }
    }
}
#endif
