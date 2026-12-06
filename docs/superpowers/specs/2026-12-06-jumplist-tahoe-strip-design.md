# Jumplist: a strip that looks like Tahoe's ⌘⇥

Short design (small change), branch `feat/overlay-ui`. Picked from the mockups: version **C,
centred** (native look, app name only, group names centred over their groups).

## Why
The user wants the overlay's strip to look like macOS's own ⌘⇥ (they run Tahoe, macOS 26). After
polishing the strip, they asked for research on the native look and a comparison. Mockups A/B/C were
built from the measured Tahoe geometry, and they chose C with centred group names.

## Reference: Tahoe ⌘⇥ (from Spaceman PR #808, measured from Dock.app)
128 pt icons, 6 pt gaps, 24 pt padding on all sides. Panel corners are 58 pt and the selection
square's 33.28 pt, both scaled by icon/128. The selection square is the icon's rect inset by
ceil(icon/32), filled white 30/255 (dark) or black 36/255 (light). The name is 13 pt semibold
directly under the icon, inside the bottom padding, at most 280 pt wide. The icons narrow once the
row passes 1280 pt. The panel is Liquid Glass (`NSGlassEffectView`).

## Approaches
- **Tahoe geometry + Liquid Glass + our extras (chosen):** native sizes and glass, plus Jumplist's
  own marks.
- Exactly native (B: one line, the window title): rejected. App name plus title was built first, then
  dropped for the app name alone.
- No group names (A): rejected; the groups stay named.

## Design (strip layout)
- Geometry: the native numbers above. Icons shrink from 128 pt (down to 56 pt) so the row fits
  min(1280 pt, 90% of the screen); past that, the existing "◂ n more" window.
- Selection: Tahoe's flat square; no tile larger than the icon; no focus dot.
- Name under the selected icon, one line, as ⌘⇥ shows it: the window's alias if it has one; else the
  app name, unless that app appears more than once in the overlay, where the window title (or
  "App #n" when untitled) tells them apart. Styled (13 pt semibold, one 16 pt
  line directly under the icon, at most 280 pt wide), inside the native 24 pt bottom padding, so
  the panel is evenly padded. The name is centred under the icon; under an end icon, a long name
  shifts inward only as far as needed to stay 6 pt inside the row. (The user first had the window
  title as a second line, then chose the native single line: the extra line made the panel
  bottom-heavy.)
- Group names: 10 pt semibold caps centred over each group inside the top padding (40 pt; 24 pt
  when `single_group_name = false` hides a lone group's name). The current group's name is
  brighter. Short hairline dividers stay between groups.
- Jump-label badges, minimized/hidden glyphs, the mode line and the hint line are unchanged and
  follow the config.
- Panel: Liquid Glass (`NSGlassEffectView`, regular style) on macOS 26 for the whole overlay (all
  layouts); the frosted `hudWindow` material on 14–15. The strip's corners follow the icon size
  (58 × icon/128, at least 22); other layouts keep 22.

## Left to the builder
How the glass view is swapped in (one host helper), and how the name hangs under the cell.
Snapshots can't show the live glass (it is composited by the WindowServer); they use the fallback.
