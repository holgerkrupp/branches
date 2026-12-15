import Foundation

/// What opens when the Mac app starts. The menu bar extra is available either way.
enum MacLaunchChoice: String, CaseIterable {
    case menuBarFirst
    case fullApp
}

/// Scene identifiers of the Mac app's windows.
enum MacWindowID: String {
    case main
    case welcome
}

/// Decides which window the Mac app shows at launch, on reopen and after the welcome guide.
///
/// Kept apart from the guide completion shared with iPhone and iPad.
struct MacLaunch {
    static let choiceKey = "branches.mac.launchChoice"
    static let setupCompletedKey = "branches.mac.launchSetup.completed"

    /// Preferences that only an earlier run of the app can have written.
    private static let earlierInstallKeys: Set<String> = [
        choiceKey, "branches.onboarding.completed",
        "recentRepositoriesV2", "recentRepositories", "recentRepositoryBookmarks", "gitHostAccounts",
        "menuPanelWidth", "mainWindowWidth", "settings.selectedPane", "appSort",
        "refreshIntervalMinutes", "showDockIcon", "notifyStatusChanges"
    ]

    var defaults: UserDefaults = .standard

    var choice: MacLaunchChoice {
        get { defaults.string(forKey: Self.choiceKey).flatMap(MacLaunchChoice.init) ?? .menuBarFirst }
        nonmutating set { defaults.set(newValue.rawValue, forKey: Self.choiceKey) }
    }

    var isSetupComplete: Bool { defaults.bool(forKey: Self.setupCompletedKey) }

    /// Tells a new install from an existing one, once, before the app writes preferences.
    /// Existing installs skip the guide and keep their behavior.
    func prepare(storedKeys: Set<String>) {
        guard defaults.object(forKey: Self.setupCompletedKey) == nil else { return }
        // AppKit saves status item and window positions under these prefixes.
        let isExisting = !storedKeys.isDisjoint(with: Self.earlierInstallKeys)
            || storedKeys.contains { $0.hasPrefix("NSStatusItem ") || $0.hasPrefix("NSWindow Frame ") }
        defaults.set(isExisting, forKey: Self.setupCompletedKey)
    }

    func opensAtLaunch(_ window: MacWindowID) -> Bool {
        switch window {
        case .welcome: !isSetupComplete
        case .main: isSetupComplete && choice == .fullApp
        }
    }

    /// The window for a Dock or Finder activation; `nil` leaves the visible windows alone.
    func windowToReopen(hasVisibleWindows: Bool) -> MacWindowID? {
        if hasVisibleWindows { return nil }
        return isSetupComplete ? .main : .welcome
    }

    /// Ends the welcome guide and returns the window to open next. Revisiting the guide opens nothing.
    func completeSetup() -> MacWindowID? {
        guard !isSetupComplete else { return nil }
        choice = choice // Keeps the preselected choice even if the user never touched it.
        defaults.set(true, forKey: Self.setupCompletedKey)
        return choice == .fullApp ? .main : nil
    }
}
