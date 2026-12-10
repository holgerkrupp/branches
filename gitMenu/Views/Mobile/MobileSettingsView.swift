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
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    GitHubAccountSettingsView(releases: releases) { await model.refresh() }
                    AppStoreConnectSettingsView(releases: releases) { await model.refresh() }

                    GroupBox("Repositories") {
                        VStack {
                            Toggle("Hide forks", isOn: $releases.hidesForks)
                            Toggle("Hide archived", isOn: $releases.hidesArchived)
                        }
                    }
                    GroupBox("iCloud") {
                        Text(iCloudStatus).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    GroupBox("Remote Git Pro") {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(subscriptionManager.accessDescription)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Button("Restore Purchases") { Task { await subscriptionManager.restorePurchases() } }
                            Button("Manage Subscription") { subscriptionManager.openManageSubscriptions() }
                        }
                    }
                }
                .padding()
            }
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
