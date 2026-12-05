# Jumplist look and speed: design

Date: 2026-12-06. Decided with the user in conversation, with mockups in the visual companion (`.superpowers/brainstorm/54742-1796494276/content/`). It builds on the v1, windows, UX-pass and settings specs.

## Intent

The user wants Jumplist to **look and feel better** and to **switch faster**. Research behind this is in the conversation, and the main notes are summarized here.
- **Polished switchers** (AltTab, ⌘⇥, Raycast) and Apple's HIG point the same way: system materials, sizing to content, soft rounded selection, and animations under 150 ms.
- **The biggest speed wins** for a keyboard user with stable positions:
  1. hold-and-release switching;
  2. persistent one-key jump labels, which only work because Jumplist never reorders;
  3. direct group keys.

Jumplist currently has no app icon, and the menu bar uses a stock SF Symbol.

## Goals

1. **A new look for the overlay and switch popup.**
   - They sit on the frosted macOS material, follow light and dark mode, and size to their content.
   - Selection is a soft rounded fill.
2. **Three overlay layouts**, chosen in Settings and in `[ui] layout`:
   - `columns` (the default): today's model, polished.
   - `list`: one list, with groups as labelled sections.
   - `strip`: like ⌘⇥, with big icons clustered by group. Only the selected window's title shows.
3. **Jump labels, always visible.** Pressing a row's label in normal mode switches to it immediately.
4. **Hold-and-release.** While still holding the overlay chord's modifier, pressing the chord again steps the selection. Releasing the modifier then switches.
5. **Direct group keys** (off by default). A chosen modifier chord plus 1–9 switches to group N without opening the overlay.
6. **The switch popup becomes a group strip:**
   - The group's windows show as icons with their labels.
   - The one you landed on is raised, and its title shows.
7. **A new icon,** the "flick" (mockup round 3, #7):
   - A window flicked off a deck of windows.
   - Separate light and dark versions, plus a matching menu-bar template glyph.

## Non-goals

- Window thumbnails or live previews. They need Screen Recording permission and cost latency.
- Ordering by recency. Stable positions remain a core value.
- Typing to filter without `/`. It would cost the bare Vim keys.
- Custom themes or colours, beyond following the system appearance and accent colour.

## Anti-goals (a failure even if it works)

- **Labels that move.**
  - A window's label stays the same for as long as the window lives.
  - Closing or adding another window must never relabel existing ones.
- **A label on a command key.** No label may make `h j k l g G t x u q H J K L R D / ? $ < > 0-9` stop doing what they do now.
- **A slower overlay.** The open path stays cache-only. The new material and layouts must not add visible latency when opening.
- **Hold-and-release that breaks today's tap.**
  - Tapping ⌥⇥ and releasing must still leave the overlay open for Vim-style use.
  - Only a press-again-while-held followed by a release switches.
- **An icon that looks wrong in either appearance,** or a menu-bar glyph that isn't a template (it must tint with the menu bar).

## Constraints

- Swift 6.3 SwiftPM package and macOS 14+:
  - `JumplistCore` stays pure and tested with Swift Testing.
  - The app target uses AppKit plus SwiftUI.
  - `LSUIElement`.
- The build is still `scripts/bundle.sh` and the "Jumplist Dev" signing identity. Never run the binary directly except in snapshot mode.
- `config.toml` is the single source of truth, with line-preserving writes (`updatingSetting`). New `[ui]` and `[keys]` entries follow the existing parse and warning rules.
- Light/dark app icon variants need macOS 26 icon support. The machine runs macOS 26.2 with Xcode 26.4, and `actool` is present. On macOS 14–15 the light icon is used.

## Approaches

1. **One design, built in stages (chosen).** Each stage leaves a working app:
   - **Stage 1:** the icon.
   - **Stage 2:** the new look, jump labels, hold-and-release and the switch popup strip, in the columns layout.
   - **Stage 3:** the list and strip layouts.
   - **Stage 4:** direct group keys.

   All decisions are made up front, and the user can live with stage 2 before stage 3 builds on it.
2. **Separate projects, one design each.** Rejected: more ceremony, for decisions that are already made.

## Design

### Look (all layouts, overlay and popup)

**Background and panel**
- Use `NSVisualEffectView` with the `.hudWindow` material, `.behindWindow` blending and state `.active`. This replaces today's flat `Color(white: 0.11)`.
- Add a 1 px hairline border at about 14% white in dark mode, and the system separator colour in light mode.
- Use a continuous corner radius of about 16 for the overlay and 18 for the popup.

**Appearance and colour**
- Follow the system appearance, light or dark (designer's call: system apps do it).
- Text uses the semantic label colours:
  - Window titles use secondary.
  - Group headers use secondary, in caps with a small letter-spacing.
- Selection is a rounded fill in the **system accent colour** (`controlAccentColor`), replacing the fixed blue.
- When *Reduce Transparency* is on, fall back to an opaque window background.

**Size and position**
- **Size to content.**
  - The overlay is as tall as its tallest visible column (or list) needs, capped at about 70% of the screen height.
  - Long columns scroll inside.
  - "other" no longer stretches the panel. It shows what fits and then "n more", and moving into it scrolls.
- Keep the panel's top edge fixed when its height changes, so it doesn't re-centre (fixes a known deferred issue).

**Motion**
- The overlay and popup fade and scale in over about 120 ms.
- Selection moves without animation, which feels fastest.
- Honour *Reduce Motion* by fading only.

**Kept from today:** the hint footer, the mode badge, the row glyphs (minimized, hidden, windowless, unresolved), the stable group numbers and the focus mark. They are restyled only.

### Jump labels

**What they look like and when they apply**
- Every row shows its label as a small monospace chip before the app icon. On the selected row the chip is inverted.
- In **normal mode**, typing a label switches to that window immediately, the same as selecting it and pressing ⏎. It obeys `[ui] windowless`. There is no shifted label to reopen a windowless app, because shifted letters such as `D` and `R` are commands. To reopen, move to the row and press ⇧⏎.
- In filter, tag, rename and help modes, labels are hidden or inert, and letters type text as now.

**The alphabet**
- Single-key labels, in this order: `a s d f e r w c v n m i o p` (14).
- Two-key labels: the prefix `z`, `y` or `b` followed by any of the 14 single letters, giving 42 more.
- When those run out, rows have no label and stay reachable with hjkl or filter.
- None of these letters is a normal-mode command. `o` only means something after `g`, which isn't affected.
- Typing a prefix starts a pending state, shown in the footer like a pending count.
  - Esc, or a key that doesn't complete a label, cancels the prefix.
  - A non-label key is then handled as normal.

**Sticky assignment**
- A label is bound to a `WindowKey` and stays bound until that window disappears from the tracker.
- A newly seen window gets the first free label in alphabet order.
- At launch, initial labels are handed out in visual order: groups left to right and top to bottom, then other. This keeps the starting labels tidy.
- Labels live in memory only. Window IDs don't survive a relaunch anyway.
- Store this in `JumplistCore`, e.g. a `LabelBook` with tests for:
  - stability across closes and opens;
  - reuse of freed labels;
  - two-key overflow;
  - `windowless` → windowed handoff, where the label follows the tag the same way `prune` already hands over tags.

**Designer's calls (from the builder check):**
- **Labels are assigned eagerly, to every tracked item**, as the tracker learns about windows, not when the overlay opens. The "visual order at launch" rule applies to the first full scan.
- **Rows not on screen keep working labels.** That covers rows behind "n more" and windowless app items. Their labels are learned, so they stay valid.
- **The popup strip's chips follow `jump_labels` too.** When it's off, no chips appear anywhere.

**Settings:** `[ui] jump_labels = true` (default true) shows labels and enables them. When false, letters keep their meaning and no chips show.

### Hold-and-release

**How it works**
- Let `M` be the modifiers of the `[keys] overlay` chord (⌥ by default).
- The overlay opens with the chord. If `M` is released before the chord is pressed again, the overlay stays open, exactly as now.
- If, while `M` stays held, the chord is pressed again (which already steps to the next item) or ⇧ plus the chord is pressed (step back), the overlay is **armed**. Releasing `M` then switches to the selection.
- Any other key while armed (j, a label, Esc…) **disarms** it and is handled as normal.
  - Esc closes as now.
  - A label switches as normal.
- Implement this in the event tap with a `flagsChanged` watch on `TapState`, behind the existing lock.
  - The tap's event mask gains `flagsChanged`. It is evaluated only while the overlay is visible, and it passes every event through.
- **Designer's call:** if the overlay chord has no modifier, or the overlay was opened another way (for example from the menu), arming is disabled and the overlay behaves as today.

**Settings:** `[ui] hold_to_switch = true` (default true).

### Direct group keys

- A new `[keys] group_jump` takes a modifiers-only chord, e.g. `"ctrl-alt"`. It is empty or absent by default, which means off.
- When it's set, that chord plus `1`–`9` switches to the group with that stable number. It doesn't open the overlay, and the popup shows as for ⌥}.
- The target window is the one ⌥} would land on when entering that group.
- Group N not existing, or being empty, is a no-op with a popup reading "No group N".
- Validation is like `chordProblem`:
  - at least one of ⌘ ⌥ ⌃;
  - no clash with existing actions when combined with a digit;
  - warn when it collides with macOS's ⌃1–9 desktop shortcuts.
- **Settings › Keys** gets a "Jump to group 1–9" row: a toggle plus a modifier recorder that records modifiers only.

### Switch popup (group strip)

**Contents**
- The header shows the group number and name. "other" has no number.
- Below it, a row of the group's window icons, about 36 pt each, each with its label chip under it.
- The window you landed on is about 48 pt, on an accent-tinted rounded tile, and its title shows below.

**Limits and cases**
- If the group has more than 9 windows, show the 9 nearest the target, in stable order, with "+n" at the ends.
- `⌥\`` (last window) and landing in "other" use the same strip, for whichever group the target is in.
- A closed target ("Window closed") and "no target" keep today's text messages, restyled.

**Timing and settings**
- Duration, placement and `switch_popup` behaviour are unchanged.

### Layouts

`[ui] layout = "columns" | "list" | "strip"`, default `columns`. There's a radio choice in Settings › General. Every layout:
- uses the same `OverlayState`, so the keys, modes, labels, filter, tag, help and hold-and-release behave identically;
- maps `h/l` to the previous/next group and `j/k` to the previous/next item within a group;
- keeps the hint footer and mode badge.

**columns**
- Today's model with the new look and labels. One column per visible group plus "other".
- The existing scrolling with "◂ n more" and "n more ▸" at the edges is kept.

**list**
- One centred list, about 560 pt wide, with groups as section headers ("1 API").
- `j/k` move through items and cross section boundaries.
- `h/l` jump to the first item of the previous or next section.
- It scrolls to keep the selection visible.

**strip**
- Groups are horizontal clusters of about 44 pt icons with labels under them, separated by thin dividers.
- Only the selected window's app and title show, centred under the strip.
- Filter, tag and rename prompts appear in the footer, as now.
- `j/k` step within the group's cluster. `h/l` move between clusters.
- Overflow beyond the screen width scrolls horizontally.

### Icon

**The design**
- A rounded tile with three window "cards", like a deck:
  - a back window;
  - a middle window;
  - a front window tilted about 14° up and to the right, mid-flick, with two short motion lines to its left.
- The front window has the three traffic-light dots.

**The two versions**
- **Light version:** an off-white tile (`#ffffff → #dde2ec`) with graphite windows. The front window is `#262a35`.
- **Dark version:** a graphite tile (`#2c2f3a → #121318`) with light windows. The front window is `#e9ecf3`.
- Exact geometry: see `icon-flick-modes.html` in the mockups.

**Delivery**
- Produce a macOS 26 icon with light and dark (plus tinted and clear if the tooling makes that cheap) through an Icon Composer `.icon` file. Compile it with `xcrun actool` in `bundle.sh` and set `CFBundleIconName`.
- Also ship a classic `.icns` built from the light version, set as `CFBundleIconFile`, for macOS 14–15.
- If compiling the `.icon` file turns out not to work from SwiftPM, the fallback is an asset catalog `AppIcon` with a dark-appearance variant, compiled by `actool`.
- **Verify by eye** in Finder, Settings › Login Items and the Accessibility list, in both appearances.

**Menu-bar glyph**
- A template image, 18×18 pt in a 22 pt bar: a back window at 45% alpha with a front window tilted about 16°.
- PDF or 1x/2x PNG with `isTemplate = true`.
- The "hotkeys unavailable" state keeps a distinct template variant: the same glyph with a slash or warning mark.

## Configuration summary

```toml
[keys]
group_jump = ""           # e.g. "ctrl-alt"; empty = off

[ui]
layout = "columns"        # "columns" | "list" | "strip"
jump_labels = true
hold_to_switch = true
```

All three `[ui]` keys and `group_jump` are editable in Settings and apply live.

## Left to the builder

- The exact spacing, sizes and font weights, within the values above.
- How `LabelBook` is threaded through `columns()`/`Item`. A natural spot is a new `label: String?` on `Item`.
- How the event tap tracks the held modifier.
- The `.icon` file's internal structure.
- Snapshot coverage: add snapshots for each layout, light and dark, plus the popup strip.
