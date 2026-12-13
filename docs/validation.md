# Branches: Validation guide

## First checks

Use a throwaway repository with dirty files and a disposable remote; test menu bar, keyboard shortcuts, and denied or expired credentials without pushing to real projects.

- Discover schemes with `xcodebuild -list -project 'gitMenu.xcodeproj'` on macOS, then build/test the actual affected scheme and destination. Treat a generic compile as different from a device test.

## Record results

For app or host changes, record the commit, toolchain, scheme/configuration, OS/device, the path tested and whether it passed. Test a representative permission/denial or offline path when the change crosses that boundary. Consider compact width, resizing, VoiceOver, keyboard and localization as appropriate to the surface. Mark simulator-only, unsigned and synthetic checks separately; do not report real hardware, paid transactions or production services as verified unless tested.
