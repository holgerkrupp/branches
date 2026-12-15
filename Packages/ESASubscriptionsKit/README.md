# ESASubscriptionsKit

Local SwiftPM package for StoreKit 2 subscription and entitlement primitives shared by ESA Developer Tools. The package owns verified StoreKit interaction, product metadata, transaction observation, restore/manage actions, legacy-provider injection, deterministic mocks, and a small plan/deep-link contract. Feature limits and operation authorization remain in each app.

## Adoption

Add the package target to the app target in Xcode and import `ESASubscriptionsKit`. Configure a `SubscriptionCatalog` with the app's App Store product identifiers and provide an app-specific `LegacyEntitlementProvider`. The initial repository-local package intentionally has no runtime third-party dependencies. When the shared repository is available, publish a semver tag and replace the local target with a versioned Swift package dependency; keep the public API and test fixtures compatible.

Deep links use the versioned form `esa-devtools://v1/plan/<app-id>` and carry no credentials or purchase commands.
