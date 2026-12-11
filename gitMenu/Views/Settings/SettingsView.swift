#if os(macOS)
import StoreKit
import SwiftUI

/// A sidebar of panes next to a grouped form, as in System Settings.
struct SettingsView: View {
    let store: GitMenuStore
    @Bindable var credentialsStore: HostCredentialsStore
    @Bindable var subscriptionManager: SubscriptionManager

    @AppStorage("settings.selectedPane") private var paneName = SettingsPane.github.rawValue

    private var pane: SettingsPane { SettingsPane(rawValue: paneName) ?? .github }

    var body: some View {
        NavigationSplitView {
            List(SettingsPane.allCases, selection: Binding(get: { pane }, set: { paneName = $0.rawValue })) { item in
                NavigationLink(value: item) {
                    Label {
                        Text(item.title)
                    } icon: {
                        SettingsPaneIcon(pane: item)
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 215, ideal: 220, max: 260)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            Form {
                switch pane {
                case .github:
                    GitHubAccountSettingsView(releases: store.releases) {
                        await store.releases.refreshGitHub(store.repositories)
                    }
                case .appStore:
                    AppStoreConnectSettingsView(releases: store.releases) {
                        await store.releases.synchronize(store.visibleRepositories)
                    }
                case .hosts:
                    hosts
                case .repositories:
                    RepositorySettingsView(store: store, subscriptionManager: subscriptionManager)
                case .pro:
                    subscription
                case .general:
                    GeneralSettingsView(store: store)
                }
            }
            .formStyle(.grouped)
            .navigationTitle(pane.title)
        }
        .frame(width: 780, height: 580)
        .task {
            subscriptionManager.start()
        }
    }

    @ViewBuilder
    private var hosts: some View {
        // GitHub has its own validated connection.
        ForEach($credentialsStore.accounts) { $account in
            if account.kind != .github {
                accountCard(account: $account)
            }
        }
        Section {
            Button("Add Custom Host", systemImage: "plus.circle", action: credentialsStore.addCustomHost)
        }
    }

    private var subscription: some View {
        Section {
            LabeledContent("Status") {
                Text(subscriptionManager.accessDescription)
                    .foregroundStyle(subscriptionManager.canUseRemoteFeatures ? .green : .secondary)
            }
            HStack {
                if !subscriptionManager.hasStartedTrial {
                    Button("Start Free Trial") {
                        subscriptionManager.startTrial()
                    }
                    .buttonStyle(.borderedProminent)
                }
                if let product = subscriptionManager.products.first {
                    Button("Subscribe for \(product.displayPrice)") {
                        Task { await subscriptionManager.purchase(product) }
                    }
                    .disabled(subscriptionManager.isProcessingPurchase)
                }
                Spacer()
                Button("Restore Purchases") {
                    Task { await subscriptionManager.restorePurchases() }
                }
                Button("Manage") { subscriptionManager.openManageSubscriptions() }
            }
            if let message = subscriptionManager.purchaseErrorMessage, !message.isEmpty {
                Text(message).foregroundStyle(.red)
            }
        } header: {
            Text("Remote Git Pro")
        } footer: {
            Text("Local repositories stay free. Remote browsing, clone, pull and push use a subscription with a free trial.")
        }
    }

    private func accountCard(account: Binding<GitHostAccount>) -> some View {
        let value = account.wrappedValue
        let isCustom = value.kind == .custom

        return Section {
            Toggle("Enabled", isOn: account.isEnabled)
            TextField("Host URL", text: account.hostURL, prompt: Text(isCustom ? "https://git.example.com" : value.kind.defaultURL))
            TextField("Username", text: account.username, prompt: Text("Optional"))
            SecureField("Access Token", text: account.token)
            TextField("Notes", text: account.note, prompt: Text("Optional"))
            if isCustom {
                Button("Remove Host", systemImage: "trash", role: .destructive) {
                    credentialsStore.remove(value.id)
                }
            }
        } header: {
            Label(value.displayTitle, systemImage: value.kind.symbolName)
        } footer: {
            Text(value.statusText)
        }
    }
}

private enum SettingsPane: String, CaseIterable, Identifiable {
    case github, appStore, hosts, repositories, pro, general

    var id: String { rawValue }

    var title: String {
        switch self {
        case .github: "GitHub"
        case .appStore: "App Store Connect"
        case .hosts: "Other Git Hosts"
        case .repositories: "Repositories"
        case .pro: "Remote Git Pro"
        case .general: "General"
        }
    }

    var symbol: String {
        switch self {
        case .github: "person.crop.circle"
        case .appStore: "app.badge"
        case .hosts: "network"
        case .repositories: "folder"
        case .pro: "sparkles"
        case .general: "gearshape"
        }
    }

    var tint: Color {
        switch self {
        case .github: .indigo
        case .appStore: .blue
        case .hosts: .teal
        case .repositories: .orange
        case .pro: .purple
        case .general: .gray
        }
    }
}

/// The tinted rounded square System Settings uses for sidebar rows.
private struct SettingsPaneIcon: View {
    let pane: SettingsPane

    var body: some View {
        Image(systemName: pane.symbol)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 20, height: 20)
            .background(pane.tint.gradient, in: .rect(cornerRadius: 5))
            .accessibilityHidden(true)
    }
}

struct ArchitectureSettingsView: View {
    @AppStorage(ArchitectureModel.refinementDefaultsKey) private var usesRefinement = false

    var body: some View {
        let reason = AppleIntelligenceRefinementProvider.currentUnavailabilityReason
        VStack(alignment: .leading, spacing: 4) {
            Toggle("Use Apple Intelligence to refine architecture", isOn: $usesRefinement)
                .disabled(reason != nil)
            Text(reason ?? "Available. Names and descriptions are refined on this Mac; nothing is sent anywhere.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }
}
#endif
