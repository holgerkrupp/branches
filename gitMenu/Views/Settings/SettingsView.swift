#if os(macOS)
import StoreKit
import SwiftUI

/// A sidebar of panes next to a grouped form, as in System Settings.
struct SettingsView: View {
    let store: GitMenuStore
    @Bindable var subscriptionManager: SubscriptionManager
    let agents: MCPController

    @AppStorage("settings.selectedPane") private var paneName = SettingsPane.accounts.rawValue

    private var pane: SettingsPane { SettingsPane(rawValue: paneName) ?? .accounts }

    @State private var showsPaywall = false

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
                case .accounts:
                    GitAccountsSettingsView(releases: store.releases) {
                        await store.releases.refreshHosts(store.repositories)
                    }
                case .appStore:
                    AppStoreConnectSettingsView(releases: store.releases) {
                        await store.releases.synchronize(store.visibleRepositories)
                    }
                case .googlePlay:
                    GooglePlaySettingsView(releases: store.releases) {
                        await store.releases.refreshChannels(store.visibleRepositories)
                    }
                case .repositories:
                    RepositorySettingsView(store: store, subscriptionManager: subscriptionManager)
                case .agents:
                    AgentSettingsView(controller: agents)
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
        .environment(subscriptionManager)
        .task {
            subscriptionManager.start()
        }
    }

    private var subscription: some View {
        Section {
            LabeledContent("Status") {
                Text(subscriptionManager.accessDescription)
                    .foregroundStyle(subscriptionManager.isUnlimited ? .green : .secondary)
            }
            HStack {
                if !subscriptionManager.isUnlimited, !subscriptionManager.products.isEmpty {
                    Button("Subscribe…") {
                        showsPaywall = true
                    }
                    .buttonStyle(.borderedProminent)
                }
                Spacer()
                Button("Restore Purchases") {
                    Task { await subscriptionManager.restorePurchases() }
                }
                .disabled(subscriptionManager.isProcessingPurchase)
                Button("Manage") { subscriptionManager.openManageSubscriptions() }
            }
            if let message = subscriptionManager.purchaseErrorMessage, !message.isEmpty {
                Text(message).foregroundStyle(.red)
            }
        } header: {
            Text("Branches Pro")
        } footer: {
            Text("Free: all folders on this Mac, plus the first hosted repository and App Store app you choose. The subscription removes both limits.")
        }
        .sheet(isPresented: $showsPaywall) {
            SubscriptionPaywallView(subscriptionManager: subscriptionManager)
        }
    }
}

private enum SettingsPane: String, CaseIterable, Identifiable {
    case accounts, appStore, googlePlay, repositories, agents, pro, general

    var id: String { rawValue }

    var title: String {
        switch self {
        case .accounts: "Git Accounts"
        case .appStore: "App Store Connect"
        case .googlePlay: "Google Play"
        case .repositories: "Repositories"
        case .agents: "Agents"
        case .pro: "Branches Pro"
        case .general: "General"
        }
    }

    var symbol: String {
        switch self {
        case .accounts: "person.crop.circle"
        case .appStore: "app.badge"
        case .googlePlay: "play.rectangle"
        case .repositories: "folder"
        case .agents: "point.3.connected.trianglepath.dotted"
        case .pro: "sparkles"
        case .general: "gearshape"
        }
    }

    var tint: Color {
        switch self {
        case .accounts: .indigo
        case .appStore: .blue
        case .googlePlay: .green
        case .repositories: .orange
        case .agents: .teal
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
