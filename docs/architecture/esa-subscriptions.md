# ESA subscriptions architecture

This document records the Branches prototype contract for the reusable
`ESASubscriptionsKit` package. It is intentionally independent of any
app-specific feature policy.

## Entitlement model

`EntitlementSnapshot` is a `Sendable` value with an access tier and source:
`free`, `standaloneSubscription`, `bundleSubscription`, `legacyPurchase`,
`gracePeriod`, `pending`, `unavailable`, or `unknown`. A verified Branches
legacy purchase is permanent and is never derived from an IAP transaction or
from another app's receipt. Subscription access is based only on verified
current entitlements for the configured product IDs; bundle catalog metadata is
not itself entitlement proof.

## StoreKit boundary

The package owns product discovery, verified transaction observation, purchase,
restore, Apple subscription management, and test injection. Apps provide a
`SubscriptionCatalog` (standalone IDs, optional annual IDs, bundle IDs, legal
links) and an app-specific `LegacyEntitlementProvider`. Apps provide feature
policies and operation-boundary authorization; the package never knows what a
premium feature is.

Observation starts before product loading. Unverified, revoked, upgraded,
expired, unavailable, and pending states remain distinguishable. Grace-period
access is retained according to verified StoreKit renewal information. A
purchase completion may refresh UI but never replays a previously rejected
operation.

## Dashboard/deep links

Versioned plan routes use `esa-devtools://v1/plan/<app-id>` and are allowlisted
per app. URLs carry no credentials, receipt identifiers, or purchase commands.
If the target app is unavailable or does not understand the route, the caller
falls back to its App Store page or normal launch. Branches may show its own
verified entitlement and Apple-authoritative bundle context, but labels sibling
standalone status as unknown unless the owning app reports it through an
authoritative Apple-supported surface.

## Distribution

The initial implementation is a local SwiftPM package so the three apps can
adopt one implementation without a fake subdirectory Git dependency. When the
owner creates the ESA-owned repository, publish a semver tag, change the app's
package dependency to that repository, and keep the package's public API and
test fixtures compatible. No third-party runtime dependency is required.
