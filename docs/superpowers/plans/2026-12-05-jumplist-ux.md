# Jumplist UX Pass Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Fix the UX review's findings and add the extras the user picked, without breaking the stable-ordering promise.

**Architecture:** Pure behaviour goes in `JumplistCore` with Swift Testing tests: groups, prompts, keys, undo and HUD text. The AppKit layer (`Sources/Jumplist`) does wiring and rendering only. Work continues on branch `feat/jumplist`.

**Tech Stack:** Swift 6.3, SwiftPM, Swift Testing, AppKit + SwiftUI.

**Spec:** `docs/superpowers/specs/2026-12-05-jumplist-windows-design.md` (and v1 `2026-12-04-app-switcher-design.md`). The user's decisions from 2026-12-05 below override them where they differ.

## Decisions (user, 2026-12-05)

1. **Group names persist; empty groups are hidden, not deleted.**
   - Group names and their order live in `config.toml` and are offered in `t`.
   - An empty group's column is hidden.
   - Groups are deleted only on purpose: `D` in the overlay, ⌃D in the `t` list, or editing the config.
   - This reverts commit 9083d5f's auto-delete.
2. **Column numbers are stable.**
   - A named group's number is its 1-based position in `groupNames`, shown in its header. `g3` always means the 3rd configured group, and is a no-op if that group is hidden.
   - `other` has no number. `go` jumps to it.
3. **⌥⇥ / ⇥ while the overlay is open step to the next item; ⇧⇥ / ⌥⇧⇥ step to the previous one.** Steps run in flat order across columns and wrap. Esc (or `q`) closes the overlay. Releasing ⌥ does nothing.
4. **Extras:**
   - a switch HUD for global hotkeys;
   - a `?` help sheet and a first-run hint;
   - group management: `R` rename, `<`/`>` reorder, `D` delete, `u` undo;
   - a mark on the focused window, and counts in column headers.
5. **Already shipped (6e96ab1), keep it:**
   - ⌃W / ⌥⌫ / ⌃U / ⌃H in text fields.
   - An empty or `other` group name in `t` puts **no group (other)** first, so Enter untags.

## Global Constraints

- Ordering never depends on recency or titles. The 50 ms cache-only overlay path and all the existing anti-goals still hold.
- `other` is reserved, compared case-insensitively. Group names are trimmed, and names that are empty or duplicate (case-insensitive) are rejected.
- Every change to `groupNames` (create, rename, reorder, delete, undo) rewrites the `groups` line through `ConfigFile.writeGroups`. Config edits never write on load.
- Debug hooks stay `#if DEBUG`. Never run the app binary directly except in snapshot/dump mode. Relaunch with `pkill -x Jumplist; open build/Jumplist.app`.
- Commits end with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.

## Review Focus

1. `g{n}` must still target the n-th configured group after groups are hidden, renamed, reordered or deleted.
2. After undo, the store's groups, members, aliases and the config's `groups` line must all match the restored state.
3. In the tag prompt, a pre-filled group name must never be appended to (the `apiweb` bug).
4. While the overlay is open, ⌥⇥ must step, not close or reopen it. A tap of the overlay chord with ⇧ steps back.
5. When the focused window's screen isn't known, the overlay and HUD fall back to the mouse's screen and never go off-screen.

---

### Task 1: Core: persistent groups, stable numbers, group management, undo

**Files:**
- Core: `GroupStore.swift`, `OverlayState.swift`, `OverlayModes.swift`; new `Undo.swift`.
- App: `Controller.swift`, `ConfigFile.swift` (wiring only).
- Tests: new or extended files in `Tests/JumplistCoreTests`.

**Interfaces (produces):**
- `Column` gains `public var number: Int?`. It's the 1-based index in `groupNames` for named groups and nil for `other`. Empty named columns stay hidden.
- `GroupStore` keeps `dropEmptyGroups()` but nothing in the app calls it. Remove every `syncGroups()` call from `Controller` (on config apply, prune, untag and move), plus the helper itself. Writing the config when `t` creates a group stays.
- New `GroupStore` methods:
  - `renameGroup(_ old: String, to new: String) -> Bool`. Members, aliases and position are kept. It returns false on an empty name, `other`, or a collision with a different group; a change of case only is allowed.
  - `moveGroupName(_ name: String, by delta: Int)`, clamped.
  - `deleteGroup(_ name: String)`. Its members go to `other` and their aliases are dropped.
- New `OverlayEffect` cases: `.renameGroup(from: String, to: String)`, `.shiftGroup(String, delta: Int)`, `.deleteGroup(String)`, `.undo`.
- `OverlayMode.rename(RenamePrompt)`:
  - `RenamePrompt { group: String; input: String; selected: Bool }`. It starts pre-filled with the group name and `selected = true`.
  - The first typed character replaces the whole name. ⌫, ⌃W and ⌃U on selected text clear it.
  - Enter returns `.renameGroup`, or does nothing if the name is unchanged. Esc returns to normal mode.
- Normal-mode keys:
  - `R` starts a rename on the current column if it's a named group.
  - `<` / `>` return `.shiftGroup(currentColumn, -1/+1)`, and the cursor follows the column.
  - `D` returns `.deleteGroup(currentColumn)` (named groups only).
  - `u` returns `.undo`.
  - `g{n}` jumps to the column whose `number == n`. `go` jumps to `other`.
- In the tag prompt's list, ⌃D on a highlighted `.existing(name)` returns `.deleteGroup(name)` and stays in tag mode. `OverlayKey` gains `.ctrlD`, mapped from ⌃D in `overlayKey`.
- `public struct UndoStack<T> { mutating func push(_ t: T); mutating func pop() -> T? }`, capped at 50 entries.
  - `Controller` pushes the current `GroupStore` before every mutating effect: tag, untag, moveGroup, reorder, rename, shift and delete.
  - `u` pops it, assigns it back to the store, prunes against the current windows, and writes the config if `groupNames` changed.
  - Undo never touches a window that's gone; pruning handles that.

**Tests (names and assertions):**
- `emptyGroupsHiddenButKeptAndNumbered`:
  - Groups are `["a","b","c"]` and only `c` has a member.
  - The columns are `["c", "other"]` with `number == 3` on `c`.
  - `groupNames` is unchanged.
- `gNTargetsConfiguredGroup`: `g3` selects the `c` column even though `a` and `b` are hidden. `g1` is a no-op. `go` selects `other`.
- `renameKeepsMembersAliasAndPosition`, `renameRejectsOtherEmptyAndCollision`, `renameCaseOnlyAllowed`.
- `shiftGroupReordersAndClamps`, `deleteGroupSendsMembersToOtherAndDropsAliases`.
- `renamePromptReplacesSelectedPrefill`: typing `w` on the pre-filled `api` gives `w`. Enter then returns `.renameGroup(from: "api", to: "w")`.
- `tagPromptCtrlDDeletesHighlightedGroup`.
- `undoStackPushPopAndCap`.
- `shiftAndDeleteKeysEmitEffects`: `<`, `>`, `D` and `u`. `D` does nothing on the `other` column.

**Verify:** `swift build` with no warnings and `swift test` all green. Then run `scripts/bundle.sh debug` and relaunch.

**Commit:** `feat: persistent groups with stable numbers; rename/reorder/delete/undo`

---

### Task 2: Core: keyboard model fixes

**Files:**
- Core: `KeyTranslation.swift`, `OverlayState.swift`, `OverlayModes.swift`.
- App: `Controller.swift`, which passes the shift flag through.
- Tests in `Tests/JumplistCoreTests`.

**Interfaces and behaviour:**
- `overlayKey(keyCode:characters:control:option:shift:)` gains `shift: Bool = false`. `OverlayKey` gains `.backtab` and `.shiftEnter`.
- Key mapping:
  - ⇧⇥ gives `.backtab`, and ⇧⏎ gives `.shiftEnter`.
  - ⌃[ (keyCode 33 with control) and ⌃C give `.escape`.
  - ⌃J and ⌃K give `.down` and `.up`.
- **Tab prompt pre-fill is selected.**
  - `TagPrompt` gains `groupSelected: Bool`. `beginTag` sets it when the pre-filled name isn't empty.
  - While it's set, a typed character replaces the whole group field, and ⌫, ⌃W or ⌃U clears it.
  - ←, →, Tab, ⌃N and ⌃P deselect it, and so does any edit.
  - The view highlights the selected text, which is the Task 3 renderer's job; the state lives here.
- **Ranking in the tag list:**
  - When the input isn't empty and no existing group starts with it (case-insensitive), `.create(input)` comes first.
  - Exact matches still come first.
  - `.shiftEnter` always applies the literal input: an exact existing group if the names are equal, otherwise it creates the group. With empty input it untags.
- **Tab in normal and filter modes:**
  - ⇥ moves to the next item in flat order and wraps. `.backtab` moves to the previous one.
  - In tag and rename prompts, Tab still switches fields; `.backtab` does too.
- **Esc:**
  - A pending count or `g` is cleared first, and the overlay stays open.
  - Otherwise Esc closes the overlay as now.
  - `q` closes the overlay in normal mode.
- **`{n}G` and `{n}gg`** go to row n−1, clamped. Without a count, `G` goes to the last row and `gg` to the first.
- **`?`** switches to `OverlayMode.help`. In help mode `?`, Esc and `q` return to normal mode, and every other key is ignored.

**Tests:**
- `prefillReplacedByFirstKeystroke`: tag on an item in `api`, type `web`. The group input is `web`, never `apiweb`.
- `prefillBackspaceClearsAll`.
- `prefillDeselectedByArrowThenAppends`.
- `createRankedFirstWhenNoPrefixMatch`: groups `["webapp"]`, input `wb`; the first option is `.create("wb")`.
- `prefixMatchStillFirst`: input `web` with `webapp` gives `.existing("webapp")` first.
- `shiftEnterUsesLiteral`: input `web` with `webapp` present returns `.tag(_, group: "web", _)`.
- `ctrlBracketAndCtrlCAreEscape`, `ctrlJKMove`.
- `tabStepsFlatAndWraps`, `backtabStepsBack`.
- `escClearsPendingCountFirst`, `qCloses`.
- `countGGoesToRow`, `countGgGoesToRow`.
- `helpModeToggle`.

**Commit:** `feat(keys): replace-on-type prefill, literal ⇧⏎, ⌃[/⌃C/⌃J/⌃K, ⇥ stepping, Esc cancels count, help mode`

---

### Task 3: App: overlay behaviour and visuals

**Files:**
- App: `Controller.swift`, `OverlayView.swift`, `OverlayPanel.swift`, `AppDelegate.swift`, `WindowTracker.swift` (frames and flags).
- Core: `GroupStore.swift` (`Item` flags).
- Debug: `Snapshot.swift` (fixtures).

**Behaviour:**
- **The overlay chord while the overlay is open:** it sends `.tab`, and the chord plus ⇧ sends `.backtab`. It no longer closes the overlay.
- **Screen:**
  - The overlay goes on the screen that contains the center of the focused window's frame.
  - The frame comes from the WindowServer snapshot bounds: store `frame: CGRect?` on `Instance`, and convert from CG top-left coordinates to AppKit coordinates.
  - If the frame is unknown, use the mouse's screen.
- **Item flags (core):**
  - `Instance` gains `isMinimized`, `isAppHidden` and `isResolved`, all defaulting to false/false/true, plus `frame`.
  - `Item` gains `public var flags: ItemFlags`, an OptionSet with `minimized`, `hidden`, `windowless` and `unresolved`, which `columns(for:)` fills in.
  - Add a core test `itemFlagsFromInstance`.
- **Rows:**
  - Rows with any flag are dimmed (60% opacity) and get a small SF Symbol after the title:
    - minimized: `minus.circle`
    - hidden: `eye.slash`
    - windowless: `macwindow.badge.plus`
    - unresolved: `questionmark.circle`
  - The focused window's row has a 3 pt accent bar at its left edge. `OverlayModel` gets `focusedKey`.
- **Headers:**
  - Named groups show `3  web` with a muted number on the left and a count on the right (`· 4`).
  - `other` is muted, with no number.
- **Widths:**
  - A column is `clamp(availableWidth / columns, 180, 280)` wide.
  - If the total width still exceeds 90% of the screen's visible frame, the columns go in a horizontal `ScrollView` that keeps the current column visible.
- **Selection colour:** a fixed blue (`#2F5FB3`, from mockup A) with white text, instead of the accent colour.
- **Mode line:**
  - Normal mode: `⏎ switch · esc close · / filter · t tag · x untag · H L move · ? help`.
  - The other modes show their own keys.
  - The tag prompt draws the selected pre-fill (`groupSelected`) with a selection background.
- **Help:** when the mode is `.help`, a sheet inside the panel lists every key in two columns, grouped as Navigate / Act / Groups / Text fields.
- **First-run hint:** when there are no named columns, a one-line banner above the columns reads `Press t to tag this window into a group`.
- **Rename prompt:** it renders like the tag prompt's group field.
- **Menu-bar icon:** when Accessibility isn't granted or hotkeys are unavailable, use the `rectangle.split.3x1.slash` symbol if it exists, otherwise `exclamationmark.triangle`.
- **Snapshot fixtures** cover:
  - one of each flag;
  - the focused mark;
  - a hidden empty group, so the numbers skip (e.g. `1 api`, `3 comms`);
  - 8 groups, to exercise horizontal scroll;
  - help mode written to `out-help.png`.

**Verify:**
- `swift build` and `swift test`, then `scripts/bundle.sh debug`.
- Run the snapshot mode (`JUMPLIST_SNAPSHOT=/tmp/jl.png build/Jumplist.app/Contents/MacOS/Jumplist`) and view every PNG.
- Relaunch with `open`.

**Commit:** `feat(overlay): ⌥⇥ steps, focused-screen placement, state glyphs, focus mark, numbered headers with counts, help sheet, first-run hint`

---

### Task 4: Switch HUD for global hotkeys

**Files:**
- New core file `Hud.swift` with tests.
- New app file `HudPanel.swift`.
- `Controller.swift`.

**Interfaces:**
- `public enum HudMessage: Equatable { case target(group: String, position: Int, total: Int, title: String, subtitle: String?), noTarget(String) }`.
- `public func hudMessage(action: HotkeyAction, from: WindowKey?, target: WindowKey?, columns: [Column]) -> HudMessage`.
  - `position` and `total` are counted within the target's column.
  - `group` is the column name, or `other`.
- `noTarget` texts:
  - `"No other window in <group>"` for next/prev in group;
  - `"No other group"` for next/prev group;
  - `"No previous window"` for last.

**Behaviour:**
- On each ⌥] / ⌥[ / ⌥} / ⌥{ / ⌥` press, show a borderless non-activating `NSPanel` that ignores the mouse.
  - Position: centred in the lower third of the target window's screen, or the focused one's for `noTarget`.
  - Text: `web · 2/3 · Chrome — staging` (subtitle optional).
  - It stays 0.7 s, then fades out over 0.15 s.
  - A repeated press replaces the text and restarts the timer.
- `noTarget` shows the same panel with the message in secondary colour.
- The HUD never takes focus and never appears while the overlay is open.

**Tests:** `hudTargetPositionAndTotal`, `hudNoTargetMessages` (one per action), `hudOtherGroupName`.

**Commit:** `feat: switch HUD for global hotkeys`

---

### Task 5: Docs

- **README:** keys (all new ones), group persistence and deletion, column numbers and `go`, ⌥⇥ stepping, the HUD, the help sheet, glyph meanings.
- **v1 spec:** add a superseded note in the config section.
- **Windows spec:** add an "Overlay" note pointing to this plan's Decisions.

**Commit:** `docs: UX pass`.
