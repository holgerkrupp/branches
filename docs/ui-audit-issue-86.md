# Action and control audit (issue #86)

Status: static code audit of `gitMenu/Views`, builds verified for macOS and iOS Simulator. No device, screenshot or accessibility-setting validation yet; those belong in the verification tracker. Rules live in [hig.md](../hig.md#actions-and-liquid-glass-branches).

| Surface | Before | After |
| --- | --- | --- |
| App Store link sheet | Remove Link / Cancel / Save as text buttons in a custom footer, no confirmation | Toolbar Cancel/Save, separated destructive Remove Link row (44 pt) with confirmation explaining nothing else is deleted; accessibility identifiers |
| Portfolio Focus editor | Custom footer | Toolbar Cancel/Save in a NavigationStack |
| Paywall | Restore Purchases / Not Now as link/plain text | Large bordered buttons, symbol on Restore |
| Menu bar extra | Plain text Open Repository | Prominent bordered. Compact icon buttons and Quit kept (native compact behavior) |
| Icon-only borderless buttons (complete, delete, add tag, ref delete) | Glyph-sized hit area | `.touchTarget()` 44 pt on iOS |
| Reply, Connect App Store, vendor Save, New version Create, Add/Locate rows, Onboarding Back | Text-only | Bordered with SF Symbols |
| Delete Reply | Text only | Trash symbol; existing confirmation kept |

Reviewed and kept: whole-row tappable `.plain` buttons (dashboard, architecture inspector/comparison, money tile), the inline assistant citation link, existing sheets that already use toolbar placements (issue editing, ref creation, reviews, performance, settings), hover-revealed Mac row menus, 20/22 pt icon badges that are not controls.

Not covered: toolbar grouping on every screen, Dynamic Type, Reduce Transparency, long localized strings, split view and compact Mac window checks, screenshots, UI tests (the project has no UI test target).
