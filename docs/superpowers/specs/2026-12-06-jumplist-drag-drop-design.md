# Jumplist: drag and drop to rearrange windows; click to switch

Short design (small change), on top of `feat/jumplist`.

## Why
Rearranging with keys works but the user wants to drag windows into place. The overlay has no
mouse handling today (a click outside closes it; inside, nothing).

## Behaviour (all layouts, normal mode only)
- Press on a row (columns/list) or icon (strip) and drag (> 4 pt): the window follows the pointer
  as a ghost; the original dims; an insertion marker shows where it lands — a line between rows,
  a bar between icons.
- Drop: inserted at the marker — same group, another group, or `other` (manual order). Over a
  group's header or empty space: the end of that group. In a gap between items the last target
  stays. Outside the panel, or Esc: cancel. Other keys are ignored while dragging.
- Undo with `u`; the selection follows the dragged window.
- Any mouse press pins the overlay (`keepsOpen`), so releasing a held ⌥ never switches mid-drag.
- Click (no drag): switch to that window, like ⏎. Not in filter/tag/rename/help.
- No auto-scroll past "n more" edges; dragging can't create a group (use `t`).

## Approaches
- **Own mouse tracking (chosen):** an `NSHostingView` subclass takes mouseDown/Dragged/Up and
  hit-tests against item and group frames the SwiftUI views report in one coordinate space; the
  drop target is a pure, tested function in the core. Full control of the marker, works in a
  non-activating panel.
- System drag and drop (`onDrag`/`onDrop`): meant for cross-app transfer, flaky in a
  non-activating panel, no control over the insertion point. Rejected.

## Core
- `GroupStore.place(_:inGroup:before:shown:)`: insert into a group (alias kept) or `other`
  (adopting its shown order) before a given item or at the end.
- `dropTarget(at:items:groups:axis:)`: the target for a point — before the hovered item or
  after it (by its midpoint on the layout's axis), the end of a group under the point, else nil.
- `OverlayEffect.place(WindowKey, group: String?, before: WindowKey?)`; `OverlayState.pin()` and
  `select(_:)`.

## Verification
Core tests for `place` and `dropTarget`; a debug snapshot drives synthetic mouse events through
the hosting view (mid-drag marker shot, and the order after the drop) in every layout, including
the user's one-group, hints-off strip.
