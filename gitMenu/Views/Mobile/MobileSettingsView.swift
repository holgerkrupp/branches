#if os(iOS)
import SwiftUI

struct MobileSettingsView: View {
    let model: MobileRepositories
    @Bindable var subscriptionManager: SubscriptionManager

    @Environment(\.dismiss) private var dismiss
    @State private var iCloudStatus = "Checking…"

    var body: some View {
        @Bindable var releases = model.releases

        NavigationStack {
            Form {
                GitAccountsSettingsView(releases: releases) { await model.refresh() }
                AppStoreConnectSettingsView(releases: releases) { await model.refresh() }
                Section {
                    NavigationLink("Google Play") {
                        Form {
                            GooglePlaySettingsView(releases: releases) { await model.refresh() }
                        }
                        .navigationTitle("Google Play")
                    }
                }

                Section("Repositories") {
                    Toggle("Hide Forks", isOn: $releases.hidesForks)
                    Toggle("Hide Archived", isOn: $releases.hidesArchived)
                }
                Section("iCloud") {
                    Text(iCloudStatus).foregroundStyle(.secondary)
                }
                Section("Branches Pro") {
                    Text(subscriptionManager.accessDescription)
                    if !subscriptionManager.isUnlimited {
                        Button("Subscribe…") {
                            dismiss()
                            Task {
                                try? await Task.sleep(for: .milliseconds(600))
                                subscriptionManager.presentPaywall(.repositories)
                            }
                        }
                    }
                    Button("Restore Purchases") { Task { await subscriptionManager.restorePurchases() } }
                    Button("Manage Subscription") { subscriptionManager.openManageSubscriptions() }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Button("Done") { dismiss() }
            }
            .task { iCloudStatus = await CloudLibrary.statusDescription() }
        }
    }
}
#endif
