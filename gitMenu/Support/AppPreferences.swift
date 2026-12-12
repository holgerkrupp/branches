import Foundation

enum AppPreferences {
    static let refreshIntervalKey = "refreshIntervalMinutes"
    static let showDockIconKey = "showDockIcon"
    static let notifyKey = "notifyStatusChanges"
    static let onboardingCompletedKey = "branches.onboarding.completed"
    static let macLaunchChoiceKey = "branches.mac.launchChoice"

    static let refreshIntervals = [0, 5, 15, 30, 60, 360]

    /// Minutes between background refreshes; 0 turns them off.
    static var refreshInterval: Int {
        UserDefaults.standard.object(forKey: refreshIntervalKey) as? Int ?? 30
    }

    static var showsDockIcon: Bool {
        UserDefaults.standard.object(forKey: showDockIconKey) as? Bool ?? true
    }

    static var onboardingCompleted: Bool {
        get { UserDefaults.standard.bool(forKey: onboardingCompletedKey) }
        set { UserDefaults.standard.set(newValue, forKey: onboardingCompletedKey) }
    }

    #if os(macOS)
    static var macLaunchChoice: MacLaunchChoice {
        MacLaunchChoice(rawValue: UserDefaults.standard.string(forKey: macLaunchChoiceKey) ?? "") ?? .menuBarFirst
    }
    #endif
}

#if os(macOS)
import AppKit
import ServiceManagement
import SwiftUI

enum LaunchAtStartup {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    static func setEnabled(_ isEnabled: Bool) throws -> SMAppService.Status {
        if isEnabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }

        return SMAppService.mainApp.status
    }
}

enum MacLaunchChoice: String {
    case menuBarFirst
    case fullApp
}

/// The app lives in the menu bar; it gets a Dock icon only while a real window is open
/// and the user wants one.
@MainActor
enum ActivationPolicy {
    private static var windows = Set<ObjectIdentifier>()

    static func windowOpened(_ window: NSWindow) {
        guard windows.insert(ObjectIdentifier(window)).inserted else { return }
        apply()
        NSApp.activate()
    }

    static func windowClosed(_ window: NSWindow) {
        windows.remove(ObjectIdentifier(window))
        apply()
    }

    static func apply() {
        let policy: NSApplication.ActivationPolicy = !windows.isEmpty && AppPreferences.showsDockIcon ? .regular : .accessory
        if NSApp.activationPolicy() != policy {
            NSApp.setActivationPolicy(policy)
            if !windows.isEmpty { NSApp.activate() }
        }
    }
}

private struct ActivationPolicyWindowObserver: NSViewRepresentable {
    final class View: NSView {
        private var closeObserver: NSObjectProtocol?
        private var keyObserver: NSObjectProtocol?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, closeObserver == nil else { return }
            ActivationPolicy.windowOpened(window)
            closeObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { note in
                MainActor.assumeIsolated {
                    if let window = note.object as? NSWindow { ActivationPolicy.windowClosed(window) }
                }
            }
            // A closed window can be shown again without recreating its views.
            keyObserver = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) { note in
                MainActor.assumeIsolated {
                    if let window = note.object as? NSWindow { ActivationPolicy.windowOpened(window) }
                }
            }
        }
    }

    func makeNSView(context: Context) -> View { View() }
    func updateNSView(_ nsView: View, context: Context) {}
}

extension View {
    func managesActivationPolicy() -> some View {
        background(ActivationPolicyWindowObserver())
    }
}
#endif
