# Jumplist Window-level Switching Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make every window (on every Space, including full-screen ones) its own taggable, switchable Jumplist item, replacing v1's one-item-per-process model.

**Architecture:** `JumplistCore` replaces the PID key with `WindowKey(pid, windowID?)` everywhere: store, columns, history, navigation, overlay state. It also gains a pure window filter. The `Jumplist` app gains three new files:
- `PrivateAPI` holds the shared dlsym'd SkyLight/AX symbols.
- `WindowTracker` enumerates windows across Spaces and keeps a live main-thread cache from per-app AXObservers. The overlay and hotkeys read only this cache.
- `Focus` now targets an exact window ID.

The work lands as further commits on `feat/jumplist`.

**Tech Stack:** Swift 6.3, SwiftPM, Swift Testing, AppKit + SwiftUI, ApplicationServices (AX), private SkyLight + private AX via `dlsym`. No third-party dependencies.

**Spec:** `docs/superpowers/specs/2026-12-05-jumplist-windows-design.md`, built on `docs/superpowers/specs/2026-12-04-app-switcher-design.md` (v1). Reference for private-API usage: AltTab's source (github.com/lwouis/alt-tab-macos, `src/api-wrappers/private-apis/` and `src/logic/Window*.swift`).

## Global Constraints

- All v1 constraints still hold: macOS 14+, `Jumplist Dev` signing, bundle ID `local.jumplist.Jumplist`, `LSUIElement`, config path and default chords, a non-activating panel, and `Esc` changes neither focus nor Space.
- **Item = one window**, keyed `WindowKey(pid: Int32, windowID: UInt32?)`. `windowID == nil` is the single app item of a windowless app (or one with no resolvable windows).
- **No new permission prompts.** Never read `kCGWindowName` or call anything that requires Screen Recording. Titles come only from AX.
- **The overlay and hotkeys read only `WindowTracker`'s cached snapshot.** No synchronous AX call on the path from the hotkey to the panel being visible (budget ~50 ms).
- AX calls run off the main thread, with messaging timeouts ≤ 0.5 s on the app element **and** on each window element.
- Private symbols are resolved via `dlopen`/`dlsym`, and every one is optional. If one is missing, degrade (current Space only, or `NSRunningApplication.activate`) and never crash.
- **Ordering never depends on recency or on titles.**
  - Groups use config order, and members use tag order.
  - `other` uses app launch date ascending (nil last), then PID, then window ID ascending. The windowless app item (`nil`) comes first within its app.
- Tags die with the window. Exception: a tag on a windowless app item `(pid, nil)` carries over (group, position, alias) to the **first** window of that PID to appear.
- Every item shows a subtitle:
  - the alias, else the window title, else `#n` (n = 1-based rank among that app's windows by window ID);
  - when two windows of the same PID have the same non-empty title, each gets ` #n` appended (e.g. `New Tab #2`);
  - the windowless app item has no subtitle unless aliased.
- Logging uses subsystem `local.jumplist.Jumplist`.

## Plan rulings (from spec gaps)

- **"First-seen order" is implemented as window-ID order.** CGWindowIDs are allocated monotonically, so ID order is creation order. That's stable across Jumplist restarts and needs no extra state.
- **Two windows with identical titles get a ` #n` suffix.** Otherwise the overlay shows identical rows. The spec's anti-goal is landing on the wrong window.

## Review Focus

1. **Chrome/Electron helper windows** (omnibox popups, extension bubbles, tooltips, 1×1 offscreen windows) must stay out of the list. Pinned in Task 2 (`isSwitchable` tests) and Task 3 (dump check).
2. **A window closes while the overlay is open with it selected.** The selection clamps to the same row, and `Enter` on a closed window does nothing (it never switches to a different window). Pinned in Task 1 (`refreshAfterSelectedWindowCloses`) and Task 5 (gone-window guard).
3. **A browser tab switch changes a window's title.** Order must not change. Pinned in Task 1 (`titleChangeKeepsOrder`).
4. **An app with tagged windows quits.** All its keys are pruned and history forgets them, so no ghost targets for `⌥]`/`` ⌥` ``. Pinned in Task 1 (`pruneRemovesAllWindowsOfQuitApp`, `historyForgetsPrunedKeys`).
5. **A full-screen window on another Space can't be resolved to an AX element.** It must still be listed and switchable. Pinned in Task 2 (`unresolvedLargeWindowIsSwitchable`) and Task 5/6 (manual).

---

## File Structure

```
jumplist/Sources/JumplistCore/
  WindowKey.swift          NEW  WindowKey
  WindowFilter.swift       NEW  WindowCandidate, isSwitchable(_:)
  GroupStore.swift         MOD  keyed by WindowKey; carry-over; subtitles
  Navigation.swift         MOD  History/targets on WindowKey
  OverlayState.swift       MOD  effects/selection on WindowKey
  OverlayModes.swift       MOD  TagPrompt.key
jumplist/Sources/Jumplist/
  PrivateAPI.swift         NEW  dlsym'd SkyLight/AX symbols (moved out of Focus)
  WindowTracker.swift      NEW  enumeration (all Spaces) + live AXObserver cache
  WindowDump.swift         NEW  #if DEBUG: JUMPLIST_DUMP_WINDOWS=path writes snapshot JSON, exits
  WorkspaceMonitor.swift   MOD  app launch/terminate/activate/hide + space change events; no AX
  Focus.swift              MOD  activate(WindowKey, element:) per spec Switching steps
  Controller.swift         MOD  reads tracker cache; history per window
  OverlayView.swift        MOD  scrolling columns, single-line rows
  Snapshot.swift           MOD  window-key fixtures, a 40-item "other"
jumplist/README.md         MOD  window model, Spaces, troubleshooting
```

---

### Task 1: Core: migrate to `WindowKey`

The whole core moves from `Int32` PIDs to `WindowKey`, and the new ordering, subtitle and carry-over rules are added. The app target is adapted mechanically: `WorkspaceMonitor` still produces one `(pid, nil)` instance per app, so the app keeps behaving like v1 and the package stays green.

**Files:**
- Create: `Sources/JumplistCore/WindowKey.swift`
- Modify: `Sources/JumplistCore/{GroupStore,Navigation,OverlayState,OverlayModes}.swift`
- Modify (mechanical only): `Sources/Jumplist/{WorkspaceMonitor,Controller,Focus,OverlayView,Snapshot}.swift`
- Test: `Tests/JumplistCoreTests/*` (port all), `TestHelpers.swift`

**Interfaces:**
- Produces:
  - `public struct WindowKey: Hashable, Sendable, Comparable { public var pid: Int32; public var windowID: UInt32?; public init(pid: Int32, windowID: UInt32? = nil) }`. Comparable orders by pid, then windowID with nil first.
  - `Instance { key: WindowKey; appName: String; bundleID: String?; launchDate: Date?; windowTitle: String? }`, with a convenience `pid` getter.
  - `Item { key: WindowKey; title; subtitle; alias }`, with a convenience `pid` getter.
  - `GroupStore`:
    - `group(of: WindowKey) -> String?`, `alias(of: WindowKey) -> String?`
    - `tag(_: WindowKey, into:alias:) -> Bool`, `untag(_:)`, `moveToAdjacentGroup(_:delta:)`, `reorder(_:delta:)`
    - `prune(keeping present: [WindowKey])`. The argument is an **array**, so the carry-over picks the lowest window ID deterministically.
    - `columns(for: [Instance]) -> [Column]`
  - `History`: `current/previous: WindowKey?`, `lastUsedInGroup: [String: WindowKey]`, `recordActivation(_: WindowKey, group:)`, `forget(_: WindowKey)`
  - `targetInGroup(frontmost: WindowKey?, ...) -> WindowKey?`, `targetGroup(...) -> WindowKey?`, `toggleTarget(...) -> WindowKey?`
  - `OverlayEffect` cases carry `WindowKey`
  - `OverlayState(columns:groupNames:selecting: WindowKey?)`, `selectedKey: WindowKey?`. This replaces `selectedPID`.
  - `TagPrompt.key: WindowKey`, which replaces `pid`.

- [ ] **Step 1: Port helpers and existing tests**

  Update the test helpers to `inst(_ pid:, _ name:, window: UInt32? = nil, launched:, title:, bundle:)` and `col(_ name:, _ keys: [WindowKey], other:)`, plus `func k(_ pid: Int32, _ w: UInt32? = nil) -> WindowKey`. Mechanically convert every existing test, keeping its assertions' meaning. One expectation changes: subtitles now always show, which matches the new constraint. Rewrite those assertions accordingly.

- [ ] **Step 2: Add the new failing tests** (in `GroupStoreTests`, `NavigationTests`, `OverlayNormalTests`)

```swift
@Test func windowsOfOneAppInDifferentGroups() {
    var s = GroupStore(groupNames: ["api", "web"])
    s.tag(k(1, 10), into: "api", alias: nil)
    s.tag(k(1, 11), into: "web", alias: nil)
    let cols = s.columns(for: [inst(1, "Chrome", window: 10, title: "PR"), inst(1, "Chrome", window: 11, title: "staging"),
                              inst(1, "Chrome", window: 12, title: "Gmail")])
    #expect(cols.map(\.name) == ["api", "web", "other"])
    #expect(cols[0].items.map(\.key) == [k(1, 10)])
    #expect(cols[2].items.map(\.key) == [k(1, 12)])
}

@Test func otherOrdersByLaunchThenWindowID() {
    let s = GroupStore(groupNames: [])
    let cols = s.columns(for: [inst(2, "B", window: 30, launched: 5), inst(1, "A", window: 21, launched: 1),
                               inst(1, "A", window: 20, launched: 1), inst(3, "C", launched: 3)])
    #expect(cols[0].items.map(\.key) == [k(1, 20), k(1, 21), k(3), k(2, 30)])
}

@Test func titleChangeKeepsOrder() {
    var s = GroupStore(groupNames: ["g"])
    s.tag(k(1, 10), into: "g", alias: nil); s.tag(k(1, 11), into: "g", alias: nil)
    let a = s.columns(for: [inst(1, "C", window: 10, title: "zzz"), inst(1, "C", window: 11, title: "aaa")])
    let b = s.columns(for: [inst(1, "C", window: 10, title: "aaa"), inst(1, "C", window: 11, title: "zzz")])
    #expect(a[0].items.map(\.key) == b[0].items.map(\.key))
}

@Test func subtitlesAlwaysShownWithDuplicateSuffix() {
    let s = GroupStore(groupNames: [])
    let items = s.columns(for: [inst(1, "C", window: 10, title: "New Tab"), inst(1, "C", window: 11, title: "New Tab"),
                                inst(1, "C", window: 12, title: nil), inst(2, "Mail", window: 5, title: "Inbox"),
                                inst(3, "Finder")])[0].items
    #expect(items.map(\.subtitle) == ["New Tab #1", "New Tab #2", "#3", "Inbox", nil])
}

@Test func windowlessTagCarriesToFirstWindow() {
    var s = GroupStore(groupNames: ["comms"])
    s.tag(k(7), into: "comms", alias: "work slack")
    s.prune(keeping: [k(7, 41), k(7, 40)])
    #expect(s.group(of: k(7, 40)) == "comms")
    #expect(s.alias(of: k(7, 40)) == "work slack")
    #expect(s.group(of: k(7, 41)) == nil)
    #expect(s.group(of: k(7)) == nil)
}

@Test func lastWindowClosingLeavesAppItemUntagged() {
    var s = GroupStore(groupNames: ["g"])
    s.tag(k(7, 40), into: "g", alias: nil)
    s.prune(keeping: [k(7)])
    #expect(s.group(of: k(7)) == nil)
}

@Test func pruneRemovesAllWindowsOfQuitApp() {
    var s = GroupStore(groupNames: ["g"])
    s.tag(k(1, 10), into: "g", alias: "x"); s.tag(k(1, 11), into: "g", alias: nil)
    s.prune(keeping: [k(2, 5)])
    #expect(s.group(of: k(1, 10)) == nil && s.alias(of: k(1, 10)) == nil && s.group(of: k(1, 11)) == nil)
}

// NavigationTests
@Test func historyForgetsPrunedKeys() {
    var h = History()
    h.recordActivation(k(1, 10), group: "g"); h.recordActivation(k(1, 11), group: "g")
    h.forget(k(1, 10))
    #expect(h.previous == nil && h.current == k(1, 11))
}

@Test func toggleBetweenWindowsOfSameApp() {
    var h = History()
    h.recordActivation(k(1, 10), group: "other"); h.recordActivation(k(1, 11), group: "other")
    #expect(toggleTarget(history: h, columns: [col("other", [k(1, 10), k(1, 11)], other: true)]) == k(1, 10))
}

// OverlayNormalTests
@Test func refreshAfterSelectedWindowCloses() {
    var st = OverlayState(columns: [col("g", [k(1, 10), k(1, 11), k(1, 12)])], groupNames: ["g"], selecting: k(1, 11))
    st.refresh(columns: [col("g", [k(1, 10), k(1, 12)])], groupNames: ["g"])
    #expect(st.selectedKey == k(1, 12))
}
```

- [ ] **Step 3: Run the tests and confirm they fail**

  Run `swift test`. The expected failure is a compile error on `WindowKey`/`k(...)`.

- [ ] **Step 4: Implement the core migration**

  - Carry-over in `prune`: for each tagged `(pid, nil)` key that isn't in `present`, take the lowest-window-ID key of that PID in `present` that's untagged, and give it the app item's group slot (same index) and alias. Then drop everything not in `present`.
  - Rank for `#n`: 1-based position among the PID's non-nil keys by window ID.
  - Duplicate-title suffix: within one PID, compare non-empty window titles with an exact string match.

- [ ] **Step 5: Adapt the app target mechanically**

  - `WorkspaceMonitor.instances` returns `Instance(key: WindowKey(pid:), ...)`.
  - `frontmostPID` becomes `frontmostKey: WindowKey?`, which returns `(pid, nil)`.
  - The controller and focus work on `key.pid`.
  - The view and snapshot use `.key`.

  No behaviour change beyond subtitles always showing.

- [ ] **Step 6: Verify**

  Run `swift build && swift test`. Expect all tests to pass (the ported 62 plus the new ones) and no warnings. Run `scripts/bundle.sh debug` and expect it to succeed.

- [ ] **Step 7: Commit**

  Commit with `refactor(core): key items by WindowKey (pid, windowID)`.

---

### Task 2: Core: window filter

**Files:**
- Create: `Sources/JumplistCore/WindowFilter.swift`
- Test: `Tests/JumplistCoreTests/WindowFilterTests.swift`

**Interfaces:**
- Produces:

```swift
public struct WindowCandidate: Sendable, Equatable {
    public var hasAX: Bool            // resolved to an AX element
    public var role: String?          // kAXRoleAttribute
    public var subrole: String?       // kAXSubroleAttribute
    public var title: String?
    public var width: Double, height: Double
    public var level: Int             // CGWindowLevel (kCGWindowLayer)
    public var isMinimized: Bool
    public var isFullScreen: Bool     // "AXFullScreen"
}
public func isSwitchable(_ c: WindowCandidate) -> Bool
```

- Rules:
  - `level` must be 0 (the normal level), except that minimized windows pass on level.
  - **AX-resolved windows:** require role `AXWindow` and subrole `AXStandardWindow` or `AXDialog`. Minimized and full-screen windows pass regardless of subrole. If neither size is ≥ 100, the window is rejected unless it's minimized.
  - **Unresolved windows (`hasAX == false`):** require level 0 and width ≥ 100 and height ≥ 100.

- [ ] **Step 1: Write the failing tests**

  Tests: `standardWindowIsSwitchable`, `chromePopupBubbleRejected` (subrole `AXUnknown`, 300×40, level 0), `floatingPanelRejected` (subrole `AXFloatingWindow`), `tinyOffscreenWindowRejected` (1×1), `highLevelWindowRejected` (level 3), `minimizedWindowAccepted` (subrole nil, minimized, level 0), `fullScreenAccepted`, `unresolvedLargeWindowIsSwitchable` (hasAX false, 1440×900, level 0), `unresolvedSmallWindowRejected` (hasAX false, 80×80). Each asserts `isSwitchable(...) == true/false`.

- [ ] **Step 2: Run the tests and confirm they fail.** Then **Step 3: implement.** Then **Step 4: confirm they pass.**

- [ ] **Step 5: Commit**

  Commit with `feat(core): window switchability filter`.

---

### Task 3: Window enumeration across Spaces (one-shot) + debug dump

**Files:**
- Create: `Sources/Jumplist/PrivateAPI.swift`, `Sources/Jumplist/WindowTracker.swift` (enumeration part), `Sources/Jumplist/WindowDump.swift`
- Modify: `Sources/Jumplist/Focus.swift` (use `PrivateAPI`), `Sources/Jumplist/main.swift` or `AppDelegate.swift` (call the dump hook early, the same way `Snapshot` does)

**Interfaces:**
- Produces:
  - `enum PrivateAPI`. Each symbol is an optional static, so a missing one is nil:
    - `axGetWindow` (`_AXUIElementGetWindow`) and `axCreateWithRemoteToken` (`_AXUIElementCreateWithRemoteToken`)
    - `mainConnectionID` (`SLSMainConnectionID`)
    - `copyManagedDisplaySpaces` (`SLSCopyManagedDisplaySpaces`) and `copyWindowsWithOptionsAndTags` (`SLSCopyWindowsWithOptionsAndTags`)
    - `setFrontProcess` (`_SLPSSetFrontProcessWithOptions`) and `postEventRecordTo` (`SLPSPostEventRecordTo`)
    - `getProcessForPID`

    Follow AltTab's signatures.
  - `struct TrackedWindow: Sendable { key: WindowKey; element: AXUIElement?; title: String?; isMinimized: Bool; isFullScreen: Bool }`. Mark it `@unchecked Sendable` if needed for the AXUIElement.
  - `nonisolated static func enumerate(pid: Int32) -> [TrackedWindow]` on `WindowTracker`. Blocking; call it off the main thread.
    1. Get window IDs for the PID across all Spaces. Take the space IDs from `copyManagedDisplaySpaces`, call `copyWindowsWithOptionsAndTags`, and map the IDs to owner PID, bounds and layer with the public `CGWindowListCreateDescriptionFromArray`. Read only `kCGWindowOwnerPID`, `kCGWindowBounds` and `kCGWindowLayer`, never `kCGWindowName`.
    2. Get AX windows from `kAXWindowsAttribute` and map each to its ID via `axGetWindow`.
    3. For IDs still unresolved, use `axCreateWithRemoteToken` with AltTab's token layout, looping element IDs `0..<1000` and stopping early once every unresolved ID is matched.
    4. Build a `WindowCandidate` for each and keep those passing `isSwitchable`.
    5. If none pass, return `[]`; the caller emits the `(pid, nil)` app item.
  - `WindowDump.runIfRequested()`, `#if DEBUG`. If env `JUMPLIST_DUMP_WINDOWS=<path>` is set, it enumerates all regular apps and writes JSON `[{pid, app, windowID, title, minimized, fullScreen, hasAX}]` to `<path>`, then exits 0.

- [ ] **Step 1: Implement `PrivateAPI`**

  Move Focus's existing symbols into it, and update Focus to use them with no behaviour change. Run `swift build`.

- [ ] **Step 2: Implement `enumerate(pid:)` and `WindowDump`**

  Bound every AX element with `AXUIElementSetMessagingTimeout(…, 0.25)`.

- [ ] **Step 3: Verify on the real system**

  This needs the Accessibility grant on the `Jumplist Dev`-signed bundle, which the user has given. Run:

```bash
scripts/bundle.sh debug && open -W --env JUMPLIST_DUMP_WINDOWS=/tmp/jl-windows.json build/Jumplist.app && cat /tmp/jl-windows.json
```

  Expected:
  - Each open Chrome window appears once with its title.
  - Windows on other Spaces and full-screen Spaces are present.
  - There are no popup or bubble entries.
  - Windowless apps don't appear (the app item is added by the tracker in Task 4).

  If Accessibility isn't granted, the AX fields are empty and every window has `hasAX: false`. Report that as **BLOCKED** and don't tune blind.

- [ ] **Step 4: Commit**

  Commit with `feat: enumerate windows across Spaces via SkyLight + AX`.

---

### Task 4: Live window cache + controller wiring

**Files:**
- Modify: `Sources/Jumplist/WindowTracker.swift`, `Sources/Jumplist/WorkspaceMonitor.swift`, `Sources/Jumplist/Controller.swift`

**Interfaces:**
- Consumes: `enumerate(pid:)` (Task 3), core `WindowKey`/`Instance`/`GroupStore.prune(keeping:)` (Task 1).
- Produces (all on `@MainActor final class WindowTracker`):
  - `var instances: [Instance]`, the cached snapshot. Apps with no switchable windows appear as one `(pid, nil)` instance.
  - `var focusedKey: WindowKey?`, the focused window of the frontmost tracked app (`(pid, nil)` if unknown).
  - `var onChange: (() -> Void)?` fires after the snapshot changes. `var onFocus: ((WindowKey) -> Void)?` fires when the focused window changes system-wide.
  - `func start()`
  - `func trackedWindow(_ key: WindowKey) -> TrackedWindow?` gives Focus the AX element.
- Behaviour:
  - One background thread owns a CFRunLoop. Per-app `AXObserver`s are added to it for `kAXWindowCreated`, `kAXUIElementDestroyed`, `kAXTitleChanged`, `kAXWindowMiniaturized`, `kAXWindowDeminiaturized`, `kAXFocusedWindowChanged`, `kAXApplicationHidden` and `kAXApplicationShown`.
  - Events trigger a re-enumerate of that PID on a serial background queue, coalesced per PID with a 50 ms debounce. The result is published to main.
  - `WorkspaceMonitor` drives the rest: launch adds an observer and enumerates, terminate removes the PID, activate updates `focusedKey`, and `activeSpaceDidChangeNotification` re-enumerates all PIDs.
  - Startup enumerates all regular apps.
- Controller:
  - `columns()` and `hotkeyColumns()` both use `store.columns(for: tracker.instances)`. There's no `TitlePolicy` any more, so remove it.
  - Every `tracker.onChange` calls `store.prune(keeping: tracker.instances.map(\.key))` and forgets history keys not present, then refreshes an open overlay.
  - `tracker.onFocus` calls `history.recordActivation(key, group:)`.
  - The overlay opens with `selecting: tracker.focusedKey`.

- [ ] **Step 1: Implement the tracker cache, observers and workspace events.**

- [ ] **Step 2: Wire the controller**

  The `apply(_:)` effect guards check `tracker.instances` contains the key; this replaces the `runningPIDs` check.

- [ ] **Step 3: Verify**

  - Run `swift build && swift test` and expect everything to pass.
  - Run `scripts/run.sh`, then `log stream --predicate 'subsystem == "local.jumplist.Jumplist"' --level debug`.
  - Open and close a Chrome window. A tracker log line appears within about 100 ms of each change.
  - The "overlay shown N ms" line stays under 50 ms with no AX on that path.

- [ ] **Step 4: Commit**

  Commit with `feat: live per-window cache via AXObserver; controller uses windows`.

---

### Task 5: Focus an exact window

**Files:**
- Modify: `Sources/Jumplist/Focus.swift`, `Sources/Jumplist/Controller.swift`

**Interfaces:**
- Consumes: `TrackedWindow`, `tracker.trackedWindow(_:)`, `PrivateAPI`.
- Produces: `@MainActor static func activate(_ key: WindowKey, window: TrackedWindow?)`, replacing `activate(pid:)`.

Implement the steps in the spec's "Switching to a window" section, in order:
1. If the app is hidden, unhide it with `NSRunningApplication.unhide()`.
2. Call `setFront(psn, windowID, 0x200)`. If the windowID is nil, use `(psn, 0, 0x400)`.
3. Post the two key-window event records (v1's byte layout) using the window's ID.
4. If minimized, set `kAXMinimizedAttribute` to false. Then `AXRaise` on **that** element, skipped when `element == nil`.
5. **Gone guard:** the controller calls `activate` only if `tracker.trackedWindow(key)` is non-nil, or the key is `(pid, nil)` and the PID is running. Otherwise it drops the item and does nothing.
6. If the SkyLight symbols are nil, call `NSRunningApplication.activate()` then `AXRaise` the element.

Hotkey paths and `.switchTo` both go through this function.

- [ ] **Step 1: Implement it**, then run `swift build`.

- [ ] **Step 2: Manual check** (record the results in the report)

  With three Chrome windows, one of them full-screen, use ⌥⇥ to select each and press Enter. Each time, the exact window comes forward. The full-screen one moves you to its Space, and a minimized one is restored.

- [ ] **Step 3: Commit**

  Commit with `feat: focus exact window by ID, across Spaces`.

---

### Task 6: Overlay scrolling, snapshot fixtures, README

**Files:**
- Modify: `Sources/Jumplist/OverlayView.swift`, `Sources/Jumplist/OverlayPanel.swift` (height cap), `Sources/Jumplist/Snapshot.swift`, `README.md`

- Overlay:
  - Each column is a vertical `ScrollView` inside a `ScrollViewReader`, which scrolls to keep the selected row visible after every state update. Scrolling goes through `proxy.scrollTo(key, anchor: nil)` and has no animation.
  - The panel height is capped at 80% of the screen's visible frame.
  - Rows are a single line: the app name, then ` · ` and the subtitle in secondary colour, truncated at the tail.
- Snapshot fixtures:
  - Three Chrome windows split across two groups.
  - One duplicate-title pair (`New Tab #1/#2`).
  - A 40-item "other" with the selection on row 35, which must be visible in `out.png`.
  - The panel height must be ≤ 80% of the screen.
- README:
  - Item = window.
  - Windows on all Spaces, including full-screen.
  - Tags die with the window, with the windowless carry-over rule.
  - Debug env `JUMPLIST_DUMP_WINDOWS`.
  - Troubleshooting: run `tccutil reset Accessibility local.jumplist.Jumplist` and re-grant if the menu says "not granted" after enabling.

- [ ] **Step 1: Implement**, then run `swift build && swift test`.

- [ ] **Step 2: Verify the snapshot**

  Run `JUMPLIST_SNAPSHOT=/tmp/jl.png build/Jumplist.app/Contents/MacOS/Jumplist` and view `/tmp/jl.png`. Row 35 of "other" must be selected and visible, and the panel must fit on screen.

- [ ] **Step 3: Commit**

  Commit with `feat(overlay): scrolling columns, single-line rows; docs`.

- [ ] **Step 4: Manual checklist for the user** (collected at the end)
  1. Three Chrome windows appear as three items, and you can tag them into different groups.
  2. A full-screen window on another Space is listed, and Enter moves to its Space.
  3. ⌥] cycles windows within a group across apps, and ⌥` toggles between two windows of the same app.
  4. Closing a window while the overlay is open removes its row, and Enter doesn't land elsewhere.
  5. Tag Slack (windowless), then open its window: it stays in that group.
  6. Switching Chrome tabs doesn't reorder anything.
  7. Esc changes neither focus nor Space.
