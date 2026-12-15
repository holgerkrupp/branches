# Branches monetization release verification

Status: automated policy and persistence checks are in
`Tests/MonetizationVerificationTests.swift`. StoreKit account, signed-build,
and App Store checks below remain manual until the shared `ESASubscriptionsKit`
public test seam is available in this checkout.

## Automated coverage

The test target covers numeric paid/free cutover boundaries, Mac versus
non-production acquisition, free and Pro operation authorization, standalone
and Bundle entitlement states, grace periods, pending purchases, unavailable
products, unverified transactions, duplicate purchase suppression, blocked
remote-operation non-replay, and preservation of local plans and mappings when
entitlements change or the app is recreated.

The legacy fixture is intentionally injected and deterministic. It does not use
sandbox purchase dates or historical IAP transactions. A verified legacy source
remains Pro when subscription or Bundle state changes.

## Manual checks required for release readiness

Run with a signed macOS 27 build and StoreKit configuration, then repeat the
account-sensitive cases with real App Store accounts where noted:

- Verify `AppTransaction.shared` and `originalAppVersion` for a paid Mac
  customer, including reinstall, another Mac, offline launch, and update.
- Verify a new free acquisition at the configured cutover version; confirm no
  production cutoff is changed by the test configuration.
- Purchase monthly and annual Branches Pro products using StoreKit test and a
  real sandbox account. Confirm localized price, billing period, introductory
  offer eligibility, renewal, cancellation, refund, revocation, and grace
  period behavior.
- Purchase the ESA Developer Bundle. Cancel only Branches, cancel another
  bundle component, and cancel the whole Bundle. Confirm Branches uses only
  authoritative verified entitlement data and that legacy ownership survives.
- Exercise pending purchase, offline product discovery, unavailable products,
  unverified transactions, Restore Purchases, and Apple Manage Subscriptions.
- Confirm an entitled legacy customer is not shown an individual Branches
  purchase button and is labeled “Legacy purchase — Branches Pro included”.
- Attempt every premium operation through the UI, background jobs, MCP,
  App Intents, and remote mutation paths. A rejected mutation must not replay
  automatically after a later purchase.
- Verify local repositories, plans, mappings, settings, credentials, and
  GitHub/ASC authorization remain intact across free/Pro transitions,
  reinstall, restore, refund, revocation, and expiration.
- Test duplicate taps and concurrent purchase requests; only one StoreKit
  purchase may be initiated. Test VoiceOver, keyboard navigation, localization,
  and macOS Settings/Manage Subscription routing.

Record account type, OS/build, StoreKit configuration, product IDs, and result
for each run. Do not change production pricing, release the app, or change its
paid/free distribution status as part of this verification.
