import SwiftUI

 #if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The Branches entry point for the ESA Developer Tools catalog.
///
/// This view deliberately treats sibling-app state as unknown. Branches has no
/// authority to infer another app's subscription from its own StoreKit state.
struct DeveloperToolsDashboardView: View {
    @Environment(SubscriptionManager.self) private var subscriptionManager

    private let products: [DeveloperToolProduct] = [
        .init(id: "branches", name: "Branches", detail: "Git branches, repositories and App Store releases.", icon: "arrow.triangle.branch", appStoreURL: URL(string: "https://apps.apple.com/us/search?term=Branches")!),
        .init(id: "storelocalizer", name: "StoreLocalizer", detail: "Localize App Store metadata from your Mac.", icon: "character.book.closed", appStoreURL: URL(string: "https://apps.apple.com/us/search?term=StoreLocalizer")!),
        .init(id: "screenshottool", name: "ScreenshotTool", detail: "Create App Store screenshots efficiently.", icon: "rectangle.dashed.badge.record", appStoreURL: URL(string: "https://apps.apple.com/us/search?term=ScreenshotTool")!),
        .init(id: "esa-bundle", name: "ESA Developer Bundle", detail: "Pro access for Branches, StoreLocalizer and ScreenshotTool.", icon: "shippingbox", appStoreURL: URL(string: "https://apps.apple.com/us/search?term=ESA+Developer+Bundle")!)
    ]

    var body: some View {
        Section {
            Text("Explore the ESA Developer Tools. Branches can show its verified status; sibling-app status is reported as unknown until that app provides an authoritative result.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            ForEach(products) { product in
                DeveloperToolCard(product: product, status: status(for: product)) { action(for: product) }
            }

            HStack {
                Button("Restore Purchases") {
                    Task { await subscriptionManager.restorePurchases() }
                }
                .disabled(subscriptionManager.isProcessingPurchase)
                Button("Manage Subscriptions") {
                    subscriptionManager.openManageSubscriptions()
                }
                Spacer()
            }
        } header: {
            Label("Developer Tools", systemImage: "wrench.and.screwdriver")
        } footer: {
            Text("Purchases and subscriptions are handled by Apple. Branches does not require an ESA account.")
        }
    }

    private func status(for product: DeveloperToolProduct) -> DeveloperToolStatus {
        switch product.id {
        case "branches":
            if subscriptionManager.accessDescription.contains("bought Branches before") {
                return .legacy
            }
            return subscriptionManager.isUnlimited ? .pro : .free
        case "esa-bundle":
            // Bundle entitlement proof is intentionally left to ESASubscriptionsKit.
            return .unknown
        default:
            return .unknown
        }
    }

    private func action(for product: DeveloperToolProduct) {
        if product.id == "branches" && status(for: product) == .legacy { return }
        if product.id == "branches" && !subscriptionManager.isUnlimited {
            subscriptionManager.presentPaywall(.repositories)
            return
        }
        open(product.planURL)
    }

    private func open(_ url: URL) {
        #if os(macOS)
        NSWorkspace.shared.open(url)
        #else
        UIApplication.shared.open(url)
        #endif
    }
}

private struct DeveloperToolProduct: Identifiable {
    let id: String
    let name: String
    let detail: String
    let icon: String
    let appStoreURL: URL
    var planURL: URL {
        URL(string: "esa-devtools://v1/plan/\(id)")!
    }
}

private enum DeveloperToolStatus: Equatable {
    case free, pro, legacy, unknown

    var title: String {
        switch self {
        case .free: "Free"
        case .pro: "Branches Pro active"
        case .legacy: "Legacy purchase — Branches Pro included"
        case .unknown: "Status unavailable"
        }
    }
}

private struct DeveloperToolCard: View {
    let product: DeveloperToolProduct
    let status: DeveloperToolStatus
    let action: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: product.icon)
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: 30)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(product.name).font(.headline)
                Text(product.detail).font(.caption).foregroundStyle(.secondary)
                Text(status.title).font(.caption.weight(.medium)).foregroundStyle(status == .unknown ? .secondary : .primary)
            }
            Spacer(minLength: 8)
            if status != .legacy {
                Button(status == .unknown ? "Open" : "Plan") { action() }
                    .buttonStyle(.bordered)
                Link("Install", destination: product.appStoreURL)
                    .font(.caption)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}
