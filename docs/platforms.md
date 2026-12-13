# Branches: Platform support

**Repository type:** Native app.

The default branch's checked-in Xcode project currently shows macOS; no iOS/iPadOS target is established by this snapshot. Any mobile plans and the menu-bar/full-window transition do not establish shipping status.

## Build settings observed in source

These are values found in checked-in configurations, not a release matrix. They can differ by target/configuration. Use the actual build settings for the app, extension, package or test under change.

- [project.pbxproj](../gitMenu.xcodeproj/project.pbxproj): `SDKROOT = macosx`, `MACOSX_DEPLOYMENT_TARGET = 26.5`.

## Source of truth

- [project.pbxproj](../gitMenu.xcodeproj/project.pbxproj)
- [README.md](../README.md)

Do not raise or lower minimum versions, add device families, or imply shipping support as part of a documentation-only change. Gate newer APIs by availability when needed and test a fallback on the oldest supported destination. Only mark an integration supported after checking the relevant target and runtime.
