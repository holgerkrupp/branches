import StoreKit
import SwiftUI

struct SubscriptionPaywallView: View {
    @Bindable var subscriptionManager: SubscriptionManager
    @Environment(\.dismiss) private var dismiss

    private var trialDays: Int {
        Int(SubscriptionManager.trialDuration / 86_400)
    }

    var body: some View {
        #if os(macOS)
        content.frame(width: 430)
        #else
        ScrollView { content }
        #endif
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Remote Git Pro")
                    .font(.system(size: 26, weight: .bold))

                Text(subscriptionManager.paywallFeature?.title ?? "Unlock Remote Git Features")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.secondary)

                Text(subscriptionManager.accessDescription)
                    .font(.system(size: 13.5))
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 10) {
                #if os(macOS)
                paywallFeatureRow(
                    title: "Browse remote repos",
                    detail: "Inspect hosted repositories without cloning."
                )
                paywallFeatureRow(
                    title: "Clone and sync",
                    detail: "Clone repositories, then pull and push from the menu bar."
                )
                paywallFeatureRow(
                    title: "Local stays free",
                    detail: "Opening, refreshing, committing, branching, and local history stay unlocked."
                )
                #else
                paywallFeatureRow(
                    title: "Add GitHub repositories",
                    detail: "Add repositories from your account to this device."
                )
                paywallFeatureRow(
                    title: "Remote history",
                    detail: "Browse branches and commits without a local copy."
                )
                #endif
            }

            if let feature = subscriptionManager.paywallFeature {
                Text(feature.summary)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.white.opacity(0.05))
                    )
            }

            if let message = subscriptionManager.purchaseErrorMessage, !message.isEmpty {
                Text(message)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.red)
            }

            VStack(alignment: .leading, spacing: 10) {
                if !subscriptionManager.hasStartedTrial {
                    Button("Accept \(trialDays) Days Free") {
                        subscriptionManager.startTrial()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                }

                if subscriptionManager.isLoadingProducts {
                    ProgressView("Loading subscription options…")
                        .controlSize(.small)
                } else if subscriptionManager.products.isEmpty {
                    Text("No App Store subscription products are available yet. Add your remote subscription product ID in `SubscriptionManager` and configure it in App Store Connect.")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(subscriptionManager.products, id: \.id) { product in
                        Button {
                            Task {
                                await subscriptionManager.purchase(product)
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(product.displayName)
                                    .font(.system(size: 13.5, weight: .semibold))
                                Text(Self.priceDescription(for: product))
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(.secondary)
                                if !subscriptionManager.hasStartedTrial {
                                    Text("\(trialDays) days free trial available before first charge.")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(Color.white.opacity(0.05))
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(subscriptionManager.isProcessingPurchase)
                    }
                }
            }

            Text("Subscriptions renew automatically at the price shown until cancelled in your App Store account settings.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)

            HStack(spacing: 12) {
                Link("Privacy Policy", destination: Self.privacyPolicyURL)
                Link("Terms of Use (EULA)", destination: Self.termsOfUseURL)
            }
            .font(.system(size: 11.5))

            HStack {
                /*
                Button("Restore Purchases") {
                    Task {
                        await subscriptionManager.restorePurchases()
                    }
                }
                .buttonStyle(.plain)
                .disabled(subscriptionManager.isProcessingPurchase)

                Button("Manage Subscriptions") {
                    subscriptionManager.openManageSubscriptions()
                }
                .buttonStyle(.plain)
*/
                Spacer()

                Button("Not Now") {
                    subscriptionManager.dismissPaywall()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }
            .font(.system(size: 12.5, weight: .medium))
        }
        .padding(22)
    }

    static let privacyPolicyURL = URL(string: "https://extremelysuccessfulapps.com/privacy.txt")!
    static let termsOfUseURL = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!

    private static func priceDescription(for product: Product) -> String {
        guard let period = product.subscription?.subscriptionPeriod else {
            return product.displayPrice
        }
        let unit: String
        switch period.unit {
        case .day: unit = period.value == 1 ? "day" : "\(period.value) days"
        case .week: unit = period.value == 1 ? "week" : "\(period.value) weeks"
        case .month: unit = period.value == 1 ? "month" : "\(period.value) months"
        case .year: unit = period.value == 1 ? "year" : "\(period.value) years"
        @unknown default: unit = "period"
        }
        return "\(product.displayPrice) per \(unit)"
    }

    private func paywallFeatureRow(title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(GitLaneColor.main.color)
                .font(.system(size: 14, weight: .semibold))

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13.5, weight: .semibold))

                Text(detail)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
            }
        }
    }
}
