# Jumplist — Window-level Switching — Design

Date: 2026-12-05
Builds on: `2026-12-04-app-switcher-design.md` (the "v1 spec"). Everything there still holds unless this document changes it. Code: `ideate/jumplist/`, branch `feat/jumplist` (v1 implemented, 62 tests green, not yet merged).

## Intent and why

While testing v1 the user opened three Chrome windows and saw one item. v1's unit is the process, so three windows of one process collapse into one. The user wants Jumplist to **switch between windows**, and to **tag individual windows into groups**. It's the same reason they run separate Chrome instances (different work contexts, different groups), without needing separate instances.

The user **uses full-screen apps**. Each full-screen window lives in its own Space, so a current-Space-only switcher would miss exactly the windows they care about.

## Goals

1. Every window of every regular app is its own item, across **all Spaces, including full-screen Spaces**.
2. Windows are tagged into groups by hand (`t`), one group per window, the same as instances in v1.
3. Switching to an item focuses **that exact window**, moving to its Space if needed.
4. Ordering stays stable: nothing reorders by recency.
5. Overlay still appears within ~50 ms of the hotkey.

## Non-goals

- Remembering tags across window close or app relaunch. Tags die with the window.
- Tabs as items. A Chrome window is one item no matter how many tabs it has.
- Rule-based or automatic tagging.
- Window layout or arranging Spaces.
- Showing windows of apps that aren't running.

## Anti-goals

- Switching to "Chrome · staging" lands on a different Chrome window, or on the right window but the wrong Space.
- `Esc` changes focus or Space.
- Opening the overlay waits on a full window scan (laggy).
- The list fills with invisible junk (helper windows, tooltips, panels of 1×1 px, Chrome's popup bubbles).
- Positions shuffle because a window title changed or a window was focused.

## Constraints

- Everything from v1: macOS 14+, Accessibility permission, stable signing identity, native Swift.
- **No new permission prompts.** In particular, no Screen Recording.
- Windows on other Spaces aren't visible through the public Accessibility API; private APIs are required (see Approaches).

## Approaches

1. **AltTab-style private APIs — chosen by user.** SkyLight lists window IDs across all Spaces. `_AXUIElementGetWindow` maps an AX window to its `CGWindowID`. `_AXUIElementCreateWithRemoteToken` reaches AX elements for windows on other Spaces. Per-app AX observers keep a live cache. Focus by window ID via the SkyLight calls v1 already uses. Trade-off: more private API surface, which a macOS update may break. AltTab has maintained this path for years, so breakages are known and fixable.
2. **Public `CGWindowListCopyWindowInfo`.** Sees all Spaces, but window titles require Screen Recording permission and the list is noisy. Switching to a specific window on another Space still needs the private calls from 1. Rejected: adds a permission without avoiding private APIs.
3. **Current Space only.** Rejected: full-screen windows would never appear.

## Design

### The item

- **Item = one window**, identified by `(pid, CGWindowID)`. The CGWindowID is stable for a window's lifetime and unique system-wide.
- **Windowless apps:** a running regular app with zero windows appears as **one app item**, `(pid, nil)`. Switching to it activates the app (v1's 0x400 path). When the app opens its first window, the app item is replaced by the window item. *(Proposed in conversation.)*
- **Windowless items can be tagged, and the tag carries over** to the app's first window (it takes the app item's group, position and alias). Later windows start in "other". The reverse also holds: when an app's last window closes and it becomes windowless, the app item starts in "other". *(Designer's call: Slack/Mail closed to windowless and reopened should stay in their group.)*
- **Unresolved windows:** a window SkyLight lists that can't be matched to an AX element is still shown if it passes a size/level filter (normal window level, at least 100×100 pt), labelled `App · #n`, and switched to by SkyLight alone (step 1–2 of Switching, no AXRaise). Dropping them would silently lose full-screen windows on other Spaces, the windows the user cares about most. When it later resolves, it becomes a normal item with the same key (same CGWindowID), keeping its tag. *(Designer's call.)*
- **What counts as a window:** AX role `AXWindow` with subrole `AXStandardWindow` or `AXDialog`, **or** minimized, **or** full-screen. Exclude: zero-size or tiny windows, `AXFloatingWindow`/`AXSystemDialog` utility panels, windows with no title *and* not standard. *(Builder tunes the filter; the anti-goal is junk in the list.)*
- **Minimized windows are listed.** Switching to one un-minimizes it.
- **Hidden apps (⌘H)** are listed. Switching unhides the app and raises the window.

### Labels

- Title: app name. Subtitle, shown on **every** item (v1 only showed it for duplicate apps): the **alias** if the user set one, else the **window title**, else `#n` by appearance order. *(Designer's call: with windows as items, the title is what tells them apart.)*
- For browsers the window title follows the active tab, so it changes; the alias exists to give a stable label.
- Titles update live (AX title-changed notification) but **title changes never move an item.**

### Groups, tagging, ordering

- Same as v1 with "instance" replaced by "window": `t` tags the selected window, `x` untags, `H/L` move between groups, `J/K` reorder, one group per window, group names persist in config, membership is in memory only.
- **A tag dies with its window.** A new window starts in "other", even if it's another window of an already-tagged app. *(Builder's call; consistent with v1's PID rule.)*
- Ordering inside a group: tag order, user-adjustable. "other": app launch time (oldest first), then window **first-seen** order within the app. Never recency, never title.
- Windowless app items sort in "other" by launch time like any other app.

### Hotkeys

Same chords as v1, now acting on windows:
- `⌥]` / `⌥[`: next/prev **window** in the current group. Current group = group of the focused window (frontmost app's focused window); untagged → "other".
- `⌥}` / `⌥{`: next/prev group, landing on the window last focused in that group (else its first).
- `` ⌥` ``: previously focused **window** (can be another window of the same app).
- Focus history is updated from every window focus change system-wide (app activation **and** focused-window-changed within an app), not only Jumplist's own switches. Still never affects displayed order.

### Overlay

Unchanged layout (columns, mockup A), modes and keys, plus: **columns scroll vertically** when they're taller than ~80% of the screen, keeping the cursor row in view (`j`/`k`, `gg`/`G`, `{count}` motions all scroll). Rows are long-truncated single lines (app · subtitle) to fit more. *(Designer's call: per-window "other" can hold 40+ items.)* The overlay opens with the cursor on the **focused window**. The filter matches app name, window title, alias and group name. Items with the same title across apps show the app name, so `Chrome · Inbox` and `Mail · Inbox` stay distinguishable.

#### Overlay (UX pass, 2026-12-05)

Later changes to the overlay (persistent hidden groups with stable column numbers, `go`, ⌥⇥ stepping while open, group rename/reorder/delete/undo, help sheet, switch HUD, state glyphs and focus mark) are recorded in `docs/superpowers/plans/2026-12-05-jumplist-ux.md`, section "Decisions (user, 2026-12-05)". Where they differ from the paragraph above, the plan and `jumplist/README.md` win.

### Window tracking (system layer)

- **Discovery:** on launch and when an app launches, enumerate its windows: AX windows on the current Space plus, for other Spaces, SkyLight's window list for that PID resolved to AX elements via the remote-token technique. Map each to its CGWindowID.
- **Live updates:** per-app `AXObserver` for window created, element destroyed, title changed, miniaturized/deminiaturized, focused window changed, application hidden/shown. Space changes (`NSWorkspace.activeSpaceDidChangeNotification`) trigger a cheap re-sync of the affected apps to catch windows AX missed.
- **The overlay reads the cache.** Opening it never queries AX synchronously. AX calls run off the main thread with short messaging timeouts (v1 already sets these) so one hung app can't stall Jumplist.
- Apps that don't support AX well (some Electron/Java apps) fall back to an app item if no windows can be resolved.

### Switching to a window

1. Make the owning PID frontmost with `_SLPSSetFrontProcessWithOptions(psn, windowID, 0x200)`, passing the **window ID** (v1 passes 0). This is what moves to the window's Space, including a full-screen Space.
2. Post the AltTab key-window event records for that window ID (v1 already does this).
3. `AXRaise` that exact window's AX element (not "focused/main window" as in v1). If minimized: set `AXMinimized = false` first. If the app is hidden: unhide first.
4. If the window is gone by the time Enter is pressed (race), drop the item and do nothing; don't fall through to a different window.
5. Fallback if SkyLight symbols are missing: `NSRunningApplication.activate` + `AXRaise` on that element (works on the current Space only; acceptable degradation).

### Core model changes (pure Swift, unit-tested)

- `Instance`/`Item` key changes from `pid: Int32` to a `WindowKey { pid: Int32; windowID: UInt32? }` (nil = windowless app item). `GroupStore`, `History`, navigation, overlay state and the tag flow work on `WindowKey`. Their existing tests port over with window keys; new tests cover: several windows of one app in different groups, windowless↔first-window transition, pruning a closed window, a title change not reordering, "other" ordering by launch then first-seen.
- `prune` removes keys for closed windows; pruning a whole PID still works when an app quits.

## Left to the builder

- Exact window filter heuristics (see What counts as a window), tuned against Chrome, Ghostty, Finder, Slack, Mail, System Settings.
- The private-API signatures and fallbacks (follow AltTab's current source).
- Threading and caching structure for the AX observers.
- How long-running remote-token brute force is bounded (AltTab caps the ID range); must not delay startup noticeably.
- Whether `JUMPLIST_SNAPSHOT` (debug) needs window fixtures.

## Delivery

Built on top of the unmerged `feat/jumplist` branch (v1), as further commits on that branch; v1 isn't merged on its own first. *(Designer's call: v1 hasn't been hand-tested and the item model changes under it anyway.)*

## Open questions

None. Builder check done; its questions were settled as designer's calls above (unresolved windows, tagging windowless items, tall columns, subtitles always on, branch).
