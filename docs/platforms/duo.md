# Adaptive iPhone layouts and Duo

Reusable guidance only; this file declares neither device support nor an
implemented layout. Read [iPhone/iPad guidance](iphone-ipad.md) and the
[HIG checklist](../../hig.md) first. Verify current official device guidance,
SDK availability, and deployment requirements before adopting device-specific APIs.
Do not carry hardware dimensions or SDK assumptions from a design spike into code.

## Layout and continuity

- Drive compact and expanded layouts from live scene geometry, size classes,
  safe areas, and available regions rather than device names or fixed dimensions.
- Prefer system navigation stacks, split views, tabs, sheets, and toolbars.
  Reveal useful hierarchy as space permits without changing destination identity.
- Keep navigation, selection, drafts, focus, undo, search, and scroll anchors in
  state owners that survive compact/expanded subtree replacement. Share domain
  state rather than creating a second model for each layout.
- Define how pushed destinations map to selected columns and back again. Closing
  or resizing must restore the same work and destination.
- Keep indivisible controls clear of unavailable regions. Let standard scrolling
  containers adapt; evaluate custom canvases and overlays separately.
- Keep commands with the content they affect. Use semantic labels, symbols,
  grouping, and system overflow so actions remain discoverable as bars adapt.
- Adopt newer arrangement or reserved-region APIs only after verifying their
  availability and hosting constraints; provide a working deployment fallback.

## Verification

Exercise narrow and expanded windows, intermediate resize widths, rotation,
keyboard appearance, large text, and assistive input. Where the toolchain and
hardware support folding configurations, check open/close and partial-fold
transitions, safe areas, sheets, and custom controls. Verify navigation, focus,
selection, drafts, scroll anchors, and ongoing operations survive every transition.
Record simulator and physical-device results separately, including unavailable
configurations. Guidance alone is not proof of hardware compatibility.
