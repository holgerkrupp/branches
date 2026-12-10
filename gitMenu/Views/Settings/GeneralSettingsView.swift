#if os(macOS)
import ServiceManagement
import SwiftUI

struct GeneralSettingsView: View {
    let store: GitMenuStore

    @AppStorage(AppPreferences.refreshIntervalKey) private var refreshInterval = 30
    @AppStorage(AppPreferences.showDockIconKey) private var showsDockIcon = true
    @AppStorage(AppPreferences.notifyKey) private var notifies = false
    @State private var launchesAtLogin = LaunchAtStartup.isEnabled
    @State private var message: String?
    @State private var cloudStatus = ""

    var body: some View {
        Form {
            Section {
                Picker("Refresh in Background", selection: $refreshInterval) {
                    ForEach(AppPreferences.refreshIntervals, id: \.self) { minutes in
                        Text(title(minutes)).tag(minutes)
                    }
                }
                Toggle("Launch at Login", isOn: Binding(get: { launchesAtLogin }, set: setLaunchAtLogin))
                Toggle("Show Dock Icon While a Window Is Open", isOn: $showsDockIcon)
                Toggle("Notify When an App’s Status Changes", isOn: Binding(get: { notifies }, set: setNotifications))
                if let message {
                    Text(message).font(.callout).foregroundStyle(.secondary)
                }
            }
            Section("iCloud") {
                Text(cloudStatus).foregroundStyle(.secondary)
                Text("Folders stay on each Mac, and access tokens and keys stay in the Keychain.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .task { cloudStatus = await CloudLibrary.statusDescription() }
            Section {
                ArchitectureSettingsView()
            }
        }
        .formStyle(.grouped)
        .onChange(of: refreshInterval) { store.startBackgroundRefresh() }
        .onChange(of: showsDockIcon) { ActivationPolicy.apply() }
        .onAppear { launchesAtLogin = LaunchAtStartup.isEnabled }
    }

    private func title(_ minutes: Int) -> String {
        switch minutes {
        case 0: return "Never"
        case 60: return "Every Hour"
        case 360: return "Every 6 Hours"
        default: return "Every \(minutes) Minutes"
        }
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            let status = try LaunchAtStartup.setEnabled(enabled)
            message = enabled && status == .requiresApproval
                ? "Approve gitMenu in System Settings > General > Login Items."
                : nil
        } catch {
            message = error.localizedDescription
        }
        launchesAtLogin = LaunchAtStartup.isEnabled
    }

    private func setNotifications(_ enabled: Bool) {
        guard enabled else {
            notifies = false
            return
        }
        Task {
            notifies = await ReleaseStore.requestNotificationPermission()
            message = notifies ? nil : "Allow notifications for gitMenu in System Settings > Notifications."
        }
    }
}
#endif
