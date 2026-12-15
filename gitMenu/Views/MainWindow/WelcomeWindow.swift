#if os(macOS)
import AppKit
import SwiftUI

/// The welcome guide in its own window, so it never depends on the menu bar panel.
struct WelcomeWindowView: View {
    let store: GitMenuStore
    let subscriptionManager: SubscriptionManager

    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        BranchesOnboardingView(releases: store.releases, onFinished: finish, onGitConnected: {
            await store.releases.refreshHosts(store.repositories)
        }, onAppStoreConnected: {
            await store.releases.synchronize(store.visibleRepositories)
        }, onOpenBranches: {
            openWindow(id: MacWindowID.main.rawValue)
        })
        .frame(minWidth: 620, idealWidth: 680, minHeight: 520, idealHeight: 640)
        .environment(subscriptionManager)
    }

    private func finish() {
        // Open first, so the app keeps a window while this one closes.
        if let next = MacLaunch().completeSetup() {
            openWindow(id: next.rawValue)
        }
        dismissWindow(id: MacWindowID.welcome.rawValue)
    }
}

/// Reopens a window when the user activates the app from the Dock or Finder.
final class MacAppDelegate: NSObject, NSApplicationDelegate {
    var openWindow: OpenWindowAction?

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        guard let openWindow, let window = MacLaunch().windowToReopen(hasVisibleWindows: hasVisibleWindows) else {
            return true
        }
        openWindow(id: window.rawValue)
        NSApp.activate()
        return false
    }
}

/// The menu bar icon. It exists as long as the app runs, so it can hand the delegate
/// the action that opens windows.
struct MenuBarIcon: View {
    let delegate: MacAppDelegate

    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Label("gitMenu", image: "git-branch.symbols")
            .labelStyle(.iconOnly)
            .onAppear { delegate.openWindow = openWindow }
    }
}
#endif
