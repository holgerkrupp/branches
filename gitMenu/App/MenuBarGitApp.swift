import SwiftUI

@main
struct MenuBarGitApp: App {
    @State private var store: GitMenuStore
    @State private var credentialsStore: HostCredentialsStore
    @State private var subscriptionManager: SubscriptionManager

    init() {
        let persistedData = UserDefaults.standard.data(forKey: "recentRepositories")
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
                persistedRepositoriesData: persistedData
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
        .commands {
            SidebarCommands()
            BranchesCommands()
        }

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

struct BranchesWindowActions {
    let openLocal: () -> Void
    let clone: () -> Void
    let importing: Bool
    let portfolio: () -> Void
    let search: () -> Void
    let refresh: () -> Void
    let overview: (() -> Void)?
    let history: (() -> Void)?
    let repository: Repository?
}

private struct BranchesWindowKey: FocusedValueKey {
    typealias Value = BranchesWindowActions
}

extension FocusedValues {
    var branchesWindow: BranchesWindowActions? {
        get { self[BranchesWindowKey.self] }
        set { self[BranchesWindowKey.self] = newValue }
    }
}

struct BranchesCommands: Commands {
    @Environment(\.openWindow) private var openWindow
    @FocusedValue(\.branchesWindow) private var actions

    private var webURL: URL? {
        guard let url = actions?.repository?.originWebURL,
              url.scheme == "https", url.host != nil,
              url.user == nil, url.password == nil, url.query == nil else { return nil }
        return url
    }

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("Show Branches Window") {
                openWindow(id: "main")
                NSApp.activate(ignoringOtherApps: true)
            }
            Divider()
            Button("Open Local Repository…") { actions?.openLocal() }
                .keyboardShortcut("o")
                .disabled(actions?.importing != false)
            Button("Clone Repository…") { actions?.clone() }
                .disabled(actions?.importing != false)
        }
        CommandGroup(after: .sidebar) {
            Button("Show Portfolio Overview") { actions?.portfolio() }.disabled(actions == nil)
            Button("Show App Overview") { actions?.overview?() }.disabled(actions?.overview == nil)
            Button("Find Repository") { actions?.search() }.keyboardShortcut("f").disabled(actions == nil)
            Button("Refresh") { actions?.refresh() }.keyboardShortcut("r").disabled(actions == nil)
        }
        CommandMenu("Repository") {
            Button("Show in Finder") {
                if let repository = actions?.repository, !repository.source.isRemote {
                    NSWorkspace.shared.activateFileViewerSelecting([repository.url])
                }
            }.disabled(actions?.repository?.source.isRemote != false)
            Button("Copy Repository URL") {
                if let webURL {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(webURL.absoluteString, forType: .string)
                }
            }.disabled(webURL == nil)
            Button("Open Repository on the Web") {
                if let webURL { NSWorkspace.shared.open(webURL) }
            }.disabled(webURL == nil)
            Button("Show Commit History") { actions?.history?() }.disabled(actions?.history == nil)
        }
        CommandGroup(after: .help) {
            Link("Branches Help", destination: URL(string: "https://github.com/holgerkrupp/branches/blob/main/README.md")!)
        }
    }
}
