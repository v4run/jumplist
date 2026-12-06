# Jumplist Look and Speed Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Give Jumplist:
- a new look: frosted material, light/dark, size-to-content;
- three layouts;
- sticky jump labels;
- hold-and-release switching;
- a group-strip switch popup;
- direct group keys;
- the "flick" icon with light and dark versions.

**Architecture:**
- Each new behaviour is a pure, tested piece of `JumplistCore`:
  - `LabelBook` and the label keys in `OverlayState`;
  - `HoldToSwitch`;
  - `HudStrip`;
  - list navigation;
  - the `group_jump` target;
  - the new config keys.
- The app target only renders and wires them.
- Work follows the spec's four stages:
  - **Stage 1:** Task 1.
  - **Stage 2:** Tasks 2–6.
  - **Stage 3:** Task 7.
  - **Stage 4:** Task 8.

**Tech Stack:** Swift 6.3, SwiftPM, Swift Testing, AppKit and SwiftUI, CoreGraphics, and Xcode 26.4 `actool`/`iconutil` for the icon.

**Spec:** `docs/superpowers/specs/2026-12-06-jumplist-look-and-speed-design.md`. Mockups are in `.superpowers/brainstorm/54742-1796494276/content/`:
- `overlay-style.html`
- `jump-labels.html`
- `hud.html`
- `icon-flick-modes.html`

## Global Constraints

- **Code layout:**
  - `JumplistCore` stays pure: no AppKit, tested with Swift Testing.
  - The app target is AppKit plus SwiftUI.
  - macOS 14+ and `LSUIElement`.
- **Config:**
  - `config.toml` is the single source of truth.
  - Writes go through `updatingSetting` (line-preserving).
  - A new key with a bad value warns as `line N: …` and keeps its default.
- **New keys and defaults:**
  - `[ui] layout = "columns"` (`"columns" | "list" | "strip"`)
  - `[ui] jump_labels = true`
  - `[ui] hold_to_switch = true`
  - `[keys] group_jump = ""` (empty means off)
- **Label letters:**
  - Single labels, in this order: `a s d f e r w c v n m i o p`.
  - Two-key prefixes: `z y b`.
  - The second letter is any of the 14 single letters.
  - No label is ever a normal-mode command key.
- **Labels are sticky:** bound to a `WindowKey` until that key disappears from the tracker. A new key gets the first free label in alphabet order.
- **Speed:** the overlay open path stays cache-only (no AX, no IPC).
- **Accessibility:** Reduce Transparency gives an opaque background, and Reduce Motion fades only.
- **Animation:** fade and scale in over about 120 ms. Selection moves without animation.
- **Selection colour:** the system accent colour.
- **Running the app:**
  - Never run the binary directly, except in snapshot mode.
  - Relaunch with `pkill -x Jumplist; scripts/bundle.sh debug && codesign -v build/Jumplist.app && open build/Jumplist.app`.
- **Debug hooks** stay `#if DEBUG`.
- **Commits** end with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.

## Review Focus

1. **Closing a window in the middle of a group** leaves every other window's label unchanged. Test: `labelsStayWhenAWindowCloses`, Task 3.
2. **Tapping ⌥⇥ and releasing ⌥** leaves the overlay open. Only press-again-while-held, then release, switches. Tests: `tapAndReleaseDoesNotSwitch` and `secondPressThenReleaseSwitches`, Task 4.
3. **A dangling prefix:** typing `z` then a non-label key (`j`) cancels the prefix and runs `j`. Test: `prefixThenCommandRunsCommand`, Task 3.
4. **More than 56 windows:** the extra rows have no label and are still reachable with hjkl. Test: `overflowLeavesRowsUnlabelled`, Task 3.
5. **Light mode and Reduce Transparency:** text stays readable on the light material and on the opaque fallback. Checked by eye in the snapshots: light, dark and reduced, Task 5.

---

### Task 1: The "flick" icon (Stage 1)

**Files:**
- Create: `scripts/make-icon.swift`
- Create: `Resources/AppIcon/` (generated PNGs, committed)
- Modify: `scripts/bundle.sh`, `Resources/Info.plist`, `Sources/Jumplist/AppDelegate.swift`
- Create: `Sources/Jumplist/MenuBarIcon.swift`

**Interfaces:**
- Produces: `enum MenuBarIcon { @MainActor static func image(unavailable: Bool) -> NSImage }`. It returns a template image, 18×18 pt.

- [ ] **Step 1: Write `scripts/make-icon.swift`.** It is a CoreGraphics script run with `swift scripts/make-icon.swift <outdir>` and writes `light-1024.png` and `dark-1024.png`.
  - **Geometry:** copy it from `icon-flick-modes.html` (`#flickL`, `#flickD`), on a 128-unit canvas scaled to 1024.
    - Back window at (18, 44), 80×62, radius 9.
    - Middle window at (22, 40).
    - Front window translated to (40, 24), rotated 14°, with three traffic-light dots and two motion lines.
  - **Colours:** use the spec's. Draw the full square; macOS applies the mask.
- [ ] **Step 2: Run it and look at both PNGs.**
  - Run: `swift scripts/make-icon.swift Resources/AppIcon && open Resources/AppIcon`
  - Expected: two 1024² PNGs that match the mockup.
- [ ] **Step 3: Compile the app icon in `bundle.sh`.**
  - Build an asset catalog in a temp directory, `Assets.xcassets/AppIcon.appiconset`, from the two PNGs. Its `Contents.json` lists the macOS sizes and adds a `"appearances": [{"appearance":"luminosity","value":"dark"}]` entry for the dark images.
  - Run `xcrun actool --compile "$APP/Contents/Resources" --platform macosx --minimum-deployment-target 14.0 --app-icon AppIcon --output-partial-info-plist <tmp>/partial.plist Assets.xcassets`.
  - Also build `AppIcon.icns` from the light PNG with `sips` and `iconutil`.
  - Add `CFBundleIconName = AppIcon` and `CFBundleIconFile = AppIcon` to `Info.plist`.
  - If `actool` rejects the dark appearance for macOS, try an Icon Composer `.icon` bundle passed to `actool` the same way.
  - If neither works, ship the `.icns` (light only) and record the failure in the report. Don't block the task.
- [ ] **Step 4: Write `MenuBarIcon.image(unavailable:)`.**
  - Draw it with `NSImage(size:flipped:drawingHandler:)` and set `isTemplate = true`.
  - The shape is the round-3 #7 glyph:
    - a back window `rect(1,7,10.5,8) r1.8` at 45% alpha;
    - a front window `rect(6,2.5,10.5,8) r1.8` rotated 16° about (11, 7).
  - `unavailable` adds a 1.6 pt diagonal slash.
  - Use it in `AppDelegate` in place of the `rectangle.split.3x1` symbols, keeping the accessibility descriptions.
- [ ] **Step 5: Bundle, relaunch and check by eye.**
  - Run the relaunch command.
  - Then: `qlmanage -t -s 256 -o /tmp build/Jumplist.app`, and view the thumbnail.
  - Report what can't be checked from here: Finder in dark mode, and the menu bar itself.
- [ ] **Step 6: Commit** `feat: flick app icon (light/dark) and menu-bar glyph`.

---

### Task 2: Core config keys

**Files:**
- Modify: `Sources/JumplistCore/Config.swift`, `Sources/JumplistCore/KeyChord.swift`
- Test: `Tests/JumplistCoreTests/ConfigTests.swift`, `KeyChordTests.swift`

**Interfaces:**
- Produces:
  - `public enum OverlayLayout: String, Sendable, CaseIterable { case columns, list, strip }`
  - `UISettings` gains `layout: OverlayLayout = .columns`, `jumpLabels: Bool = true` and `holdToSwitch: Bool = true`. Init parameters have defaults, so existing call sites compile.
  - `Config` gains `public var groupJump: Set<Modifier>?` (nil means off). It is parsed from `[keys] group_jump`.
  - `public func parseModifiers(_ s: String) throws -> Set<Modifier>`. `"ctrl-alt"` gives `[.ctrl, .alt]`. `""` throws `.empty`. A key name throws `.unknownModifier`.
  - `public func formatModifiers(_ m: Set<Modifier>) -> String` uses the order `cmd-alt-ctrl-shift`.
  - `public func groupJumpProblem(_ m: Set<Modifier>, keys: [HotkeyAction: KeyChord]) -> String?`
    - `"Add ⌘, ⌥ or ⌃"` when none of those is present.
    - `"Already used by <title>"` when modifiers plus any digit 1–9 equals a configured chord.
    - `"Clashes with macOS desktop shortcuts (⌃1–9)"` when it is exactly `[.ctrl]`.
    - nil otherwise.

- [ ] **Step 1: Write the failing tests.**

```swift
@Test func uiNewKeysDefault() {
  let u = parseConfig("").config.ui
  #expect(u.layout == .columns); #expect(u.jumpLabels); #expect(u.holdToSwitch)
  #expect(parseConfig("").config.groupJump == nil)
}
@Test func uiNewKeysParse() {
  let r = parseConfig("[keys]\ngroup_jump = \"ctrl-alt\"\n[ui]\nlayout = \"strip\"\njump_labels = false\nhold_to_switch = false\n")
  #expect(r.warnings.isEmpty)
  #expect(r.config.ui.layout == .strip); #expect(!r.config.ui.jumpLabels); #expect(!r.config.ui.holdToSwitch)
  #expect(r.config.groupJump == [.ctrl, .alt])
}
@Test func uiNewKeysBadValuesWarn() {
  let r = parseConfig("[keys]\ngroup_jump = \"ctrl-1\"\n[ui]\nlayout = \"grid\"\njump_labels = 1\n")
  #expect(r.warnings.count == 3); #expect(r.config.ui.layout == .columns); #expect(r.config.groupJump == nil)
}
@Test func emptyGroupJumpIsOffWithoutWarning() {
  let r = parseConfig("[keys]\ngroup_jump = \"\"\n"); #expect(r.warnings.isEmpty); #expect(r.config.groupJump == nil)
}
@Test func groupJumpProblems() {
  let keys = Config.defaults.keys
  #expect(groupJumpProblem([.shift], keys: keys) == "Add ⌘, ⌥ or ⌃")
  #expect(groupJumpProblem([.ctrl], keys: keys) == "Clashes with macOS desktop shortcuts (⌃1–9)")
  #expect(groupJumpProblem([.ctrl, .alt], keys: keys) == nil)
}
@Test func modifiersRoundTrip() throws {
  #expect(formatModifiers(try parseModifiers("alt-ctrl")) == "alt-ctrl")
  #expect(throws: KeyChordError.self) { try parseModifiers("ctrl-a") }
}
```

- [ ] **Step 2: Run `swift test`.** Expected: these tests fail to compile or fail.
- [ ] **Step 3: Implement.**
  - Parse in the existing `[ui]` and `[keys]` switch.
  - `group_jump` is not a `HotkeyAction`. Handle it before the action lookup so it isn't an "unknown action".
  - Warning texts:
    - `layout must be "columns", "list" or "strip"`
    - `<key> must be true or false`
    - `invalid modifiers '<spec>' for group_jump`
- [ ] **Step 4: Run `swift test`.** Expected: all pass.
- [ ] **Step 5: Commit** `feat(core): layout, jump_labels, hold_to_switch, group_jump config`.

---

### Task 3: Core jump labels

**Files:**
- Create: `Sources/JumplistCore/Labels.swift`
- Modify: `Sources/JumplistCore/GroupStore.swift` (`Item.label`), `OverlayState.swift`
- Test: `Tests/JumplistCoreTests/LabelTests.swift`

**Interfaces:**
- Produces:
  - `public let labelSingles: [Character] = Array("asdfewrcvnmiop")`. Note the order: a s d f e r w c v n m i o p.
  - `public let labelPrefixes: [Character] = ["z", "y", "b"]`
  - `public struct LabelBook: Equatable, Sendable`, with:
    - `public init()`
    - `public mutating func sync(_ keys: [WindowKey])`. `keys` is every tracked item in visual order.
      - It drops labels of keys not in `keys`.
      - Then it gives each unlabelled key the first free label: all 14 singles, then `za zs … zp`, `ya …`, `ba …`.
      - **Handoff:** a dropped `(pid, nil)` key's label passes to a new key with the same pid in the same `sync` call, before free labels are handed out.
    - `public func label(for key: WindowKey) -> String?`
    - `public func key(for label: String) -> WindowKey?`
  - `Item` gains `public var label: String?`, defaulting to nil in `init`.
  - `public func labeled(_ columns: [Column], with book: LabelBook) -> [Column]`
  - `OverlayState`:
    - `init(columns:groupNames:selecting:jumpLabels: Bool = false)`
    - `public private(set) var labelPrefix: Character?`, shown in the footer like a pending count.
  - Normal-mode handling, only when `jumpLabels` is true:
    - A single-label char that labels a visible item returns `.switchTo(key)`.
    - A prefix char sets `labelPrefix`.
    - The next char completes the label: a match switches. A miss clears the prefix, and the key is then handled as a normal key.
    - Esc while a prefix is pending clears it without closing.
    - A label char with no matching item is a no-op.
    - Label handling runs after the pending-`g` branch (so `go` still means "go to other") and clears any pending count.

- [ ] **Step 1: Write the failing tests.**

```swift
@Test func labelsAssignInVisualOrder() {
  var b = LabelBook(); b.sync([k(1,1), k(2,2), k(3,3)])
  #expect([k(1,1), k(2,2), k(3,3)].map { b.label(for: $0) } == ["a", "s", "d"])
}
@Test func labelsStayWhenAWindowCloses() {
  var b = LabelBook(); b.sync([k(1,1), k(2,2), k(3,3)]); b.sync([k(1,1), k(3,3)])
  #expect(b.label(for: k(3,3)) == "d")
  b.sync([k(1,1), k(3,3), k(4,4)]); #expect(b.label(for: k(4,4)) == "s")  // reuses the freed label
}
@Test func overflowUsesPrefixesThenNothing() {
  var b = LabelBook(); let keys = (1...57).map { k(Int32($0), UInt32($0)) }; b.sync(keys)
  #expect(b.label(for: keys[13]) == "p"); #expect(b.label(for: keys[14]) == "za")
  #expect(b.label(for: keys[55]) == "bp")
}
@Test func overflowLeavesRowsUnlabelled() {
  var b = LabelBook(); let keys = (1...57).map { k(Int32($0), UInt32($0)) }; b.sync(keys)
  #expect(b.label(for: keys[56]) == nil)
}
@Test func windowlessLabelFollowsItsFirstWindow() {
  var b = LabelBook(); b.sync([k(1,1), k(7)]); b.sync([k(1,1), k(7,70)])
  #expect(b.label(for: k(7,70)) == "s")
}
@Test func typingALabelSwitches() {
  var s = OverlayState(columns: labeled([col("a", [k(1,1), k(2,2)])], with: book([k(1,1), k(2,2)])),
                       groupNames: ["a"], selecting: k(1,1), jumpLabels: true)
  #expect(s.handle(.char("s")) == .switchTo(k(2,2)))
}
@Test func prefixThenLabelSwitches() { /* 15 items; "z","a" → .switchTo(15th key) */ }
@Test func prefixThenCommandRunsCommand() {
  // 2 items in one column, selecting the first: "z" then "j" → no switch, labelPrefix nil, selection moved down.
}
@Test func labelsOffKeepLettersInert() {
  // jumpLabels: false → .char("s") returns nil and selection is unchanged.
}
@Test func commandKeysAreNeverLabels() {
  #expect(Set(labelSingles + labelPrefixes).isDisjoint(with: Set("hjklgGtxuqHJKLRD/?$<>0123456789")))
}
```

  Add `func book(_ keys: [WindowKey]) -> LabelBook` to `TestHelpers.swift`.
- [ ] **Step 2: Run `swift test`.** Expected: these tests fail.
- [ ] **Step 3: Implement** `Labels.swift`, `Item.label` and the `OverlayState` changes as above. `refresh(columns:groupNames:)` keeps `labelPrefix`.
- [ ] **Step 4: Run `swift test`.** Expected: all pass, including the existing 161.
- [ ] **Step 5: Commit** `feat(core): sticky jump labels`.

---

### Task 4: Core hold-to-switch and popup strip

**Files:**
- Create: `Sources/JumplistCore/HoldToSwitch.swift`
- Modify: `Sources/JumplistCore/Hud.swift`
- Test: `Tests/JumplistCoreTests/HoldToSwitchTests.swift`, `HudTests.swift`

**Interfaces:**
- Produces:
  - `public struct HoldToSwitch: Equatable, Sendable`. A state machine with no clock:
    - `public mutating func opened(holding m: Set<Modifier>)`. An empty `m` means arming is impossible.
    - `public mutating func chordPressed()`: a step while the modifier is still held arms it.
    - `public mutating func otherKey()`: disarms.
    - `public mutating func modifiersChanged(to now: Set<Modifier>) -> Bool`. Returns true exactly once: when armed and `now` no longer contains all of the held modifiers. After the first release, the hold has ended either way.
    - `public mutating func reset()`
  - `HudMessage.target(...)` becomes `case strip(HudStrip)`.
  - `public struct HudStrip: Equatable, Sendable { group: String; number: Int?; items: [Item]; selected: Int; hiddenBefore: Int; hiddenAfter: Int }`
    - `items` holds at most 9 items: a window around the target, in stable order.
    - `selected` indexes into `items`.
  - `hudMessage(action:from:target:columns:)` keeps its signature and returns `.strip`. `.noTarget` cases are unchanged.

- [ ] **Step 1: Write the failing tests.**

```swift
@Test func tapAndReleaseDoesNotSwitch() {
  var h = HoldToSwitch(); h.opened(holding: [.alt]); #expect(h.modifiersChanged(to: []) == false)
  h.chordPressed(); #expect(h.modifiersChanged(to: []) == false)  // hold already ended
}
@Test func secondPressThenReleaseSwitches() {
  var h = HoldToSwitch(); h.opened(holding: [.alt]); h.chordPressed()
  #expect(h.modifiersChanged(to: [.alt, .shift]) == false)  // still held (⇧ added to step back)
  #expect(h.modifiersChanged(to: []) == true); #expect(h.modifiersChanged(to: []) == false)
}
@Test func otherKeyDisarms() {
  var h = HoldToSwitch(); h.opened(holding: [.alt]); h.chordPressed(); h.otherKey()
  #expect(h.modifiersChanged(to: []) == false)
}
@Test func noModifierNeverArms() {
  var h = HoldToSwitch(); h.opened(holding: []); h.chordPressed(); #expect(h.modifiersChanged(to: []) == false)
}
@Test func hudStripWindowsAroundTarget() {
  let c = col("a", (1...12).map { k(Int32($0), UInt32($0)) }, number: 1)
  guard case .strip(let s) = hudMessage(action: .nextInGroup, from: k(10,10), target: k(11,11), columns: [c])
  else { Issue.record("no strip"); return }
  #expect(s.items.count == 9); #expect(s.items[s.selected].key == k(11,11))
  #expect(s.hiddenBefore + s.items.count + s.hiddenAfter == 12); #expect(s.number == 1)
}
```

  Update the existing `HudTests` that match `.target` to match `.strip`, with the same group, position and title expectations through `items[selected]`.
- [ ] **Step 2: Run `swift test`.** Expected: these tests fail.
- [ ] **Step 3: Implement.** Centre the 9-item window on the target and clamp it to the ends.
- [ ] **Step 4: Run `swift test`.** Expected: all pass.
- [ ] **Step 5: Commit** `feat(core): hold-to-switch state machine; popup strip message`.

---

### Task 5: App look, with labels in columns

**Files:**
- Modify: `Sources/Jumplist/OverlayView.swift`, `OverlayPanel.swift`, `Controller.swift`, `SettingsView.swift`, `Snapshot.swift`
- Modify: `README.md`

**Interfaces:**
- Consumes:
  - `LabelBook`, `labeled(_:with:)` and `OverlayState(…, jumpLabels:)` from Task 3;
  - `UISettings.jumpLabels` from Task 2.
- Produces: `Controller.labels: LabelBook`, kept in sync with `tracker.instances` in visual order on every `windowsChanged()` and at launch. `columns()` returns `labeled(store.columns(for:), with: labels)`.

- [ ] **Step 1: Material.**
  - Host the SwiftUI root in an `NSVisualEffectView` with `material = .hudWindow`, `blendingMode = .behindWindow` and `state = .active`, using a continuous corner radius of 16 and `maskImage` for the rounded mask.
  - Remove `.environment(\.colorScheme, .dark)` and the flat `Color(white: 0.11)` fill.
  - Text uses `.primary`/`.secondary`. Selection is a rounded `Color.accentColor` fill with white text.
  - Add a hairline border: `Color.primary.opacity(0.12)`.
  - When `NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency` is true, use an opaque `Color(nsColor: .windowBackgroundColor)` background instead.
- [ ] **Step 2: Size to content.**
  - Panel height = the tallest visible column's need, capped at 70% of the screen's `visibleFrame` height.
  - The "other" column shows what fits, then "n more ▾". Moving into the hidden rows scrolls the column.
  - Keep the panel's top edge fixed when the height changes. Only the first show centres it.
- [ ] **Step 3: Motion.** Fade the alpha from 0 to 1 and scale from 0.97 to 1 over 0.12 s on show. Use the fade only when `accessibilityDisplayShouldReduceMotion` is true. Selection changes are not animated.
- [ ] **Step 4: Label chips.**
  - Each row shows `item.label` before the icon. It's a monospace 10.5 pt chip: accent at 18% fill, accent text. On the selected row it's white at 25% fill with white text.
  - The chips show only when `ui.jumpLabels` is true and the mode is normal.
  - The footer shows a pending `labelPrefix` the same way as a pending count.
  - The hint becomes `a–p jump · ⏎ switch · …`.
  - Help sheet: add `("a s d f …", "jump to a window (z y b: two-key labels)")`.
- [ ] **Step 5: Settings › General.** Add toggles "Show jump labels" (`jump_labels`) and "Hold ⌥ to switch on release" (`hold_to_switch`; the label names the overlay chord's modifiers). Both write through `save("ui", …)`.
- [ ] **Step 6: Snapshots.** Add these to the `JUMPLIST_SNAPSHOT` set:
  - `x-light.png` and `x-dark.png`, rendered with `NSAppearance(named: .aqua / .darkAqua)`;
  - `x-reduced.png`, with Reduce Transparency forced through a debug flag on the view.

  View all three.
- [ ] **Step 7: README.** Document the look, jump labels (alphabet, sticky, the `jump_labels` key), the `hold_to_switch` key (its behaviour lands in Task 6) and the Settings toggles.
- [ ] **Step 8: Verify.**
  - `swift build` with no warnings, and `swift test` all green.
  - Bundle and view the snapshots.
  - Relaunch.
- [ ] **Step 9: Commit** `feat: new overlay look (material, light/dark, size-to-content) with jump labels`.

---

### Task 6: App hold-to-switch and popup strip

**Files:**
- Modify: `Sources/Jumplist/EventTap.swift`, `Controller.swift`, `HudPanel.swift`, `Snapshot.swift`, `README.md`

**Interfaces:**
- Consumes:
  - `HoldToSwitch`, `HudStrip` and `HudMessage.strip` from Task 4;
  - `UISettings.holdToSwitch`.

- [ ] **Step 1: Event mask.**
  - `EventTap` takes an extra mask parameter; the controller passes `keyDown | flagsChanged`.
  - `flagsChanged` events always pass through (return false).
  - The handler ignores them unless `overlayVisible`.
- [ ] **Step 2: `TapState` gains `hold: HoldToSwitch`.** Inside the lock:
  - Opening via the overlay chord calls `opened(holding: chord.modifiers ∩ {cmd, alt, ctrl})` when `holdToSwitch` is on. When it's off, it calls `opened(holding: [])`.
  - The step decisions call `chordPressed()`.
  - `.overlayKey` calls `otherKey()`.
  - On `flagsChanged`, `modifiersChanged(to:)` returning true hops to main and sends the overlay `.enter`, the same path as ⏎.
  - Overlay close calls `reset()`.
  - Opening from the menu calls `opened(holding: [])`.
- [ ] **Step 3: Popup strip view** (`hud.html` option B), on the same material as Task 5 with a radius of 18.
  - The header is `"\(number) · \(group)"`, or just `group` for other.
  - Icons are 36 pt, the selected one 48 pt on an accent tile at 35%.
  - Label chips show under each icon when `jumpLabels` is on.
  - "+n" shows at either end when items are hidden.
  - The selected item's `title — subtitle` shows below.
  - `.noTarget` keeps the text style on the new material.
- [ ] **Step 4: Snapshots.** Add `x-hud-strip.png` (dark) and `x-hud-strip-light.png`, and view them.
- [ ] **Step 5: README.** Document hold-and-release (tap versus hold) and the new popup.
- [ ] **Step 6: Verify** the build, tests, snapshots and relaunch. Report what needs hands-on checking: the hold and release itself, with a real ⌥.
- [ ] **Step 7: Commit** `feat: hold-to-switch on modifier release; group-strip switch popup`.

---

### Task 7: List and strip layouts (Stage 3)

**Files:**
- Modify: `Sources/JumplistCore/OverlayState.swift`
- Create: `Sources/Jumplist/OverlayLayouts.swift` (the `ListLayout` and `StripLayout` views)
- Modify: `OverlayView.swift`, `OverlayPanel.swift`, `Controller.swift`, `SettingsView.swift`, `Snapshot.swift`, `README.md`
- Test: `Tests/JumplistCoreTests/OverlayNormalTests.swift`

**Interfaces:**
- Consumes: `OverlayLayout` and `UISettings.layout` from Task 2.
- Produces: `OverlayState` gains `public var listNavigation: Bool` (false by default). When it's true:
  - `j`/`k` (and ↓/↑, ⌃N/⌃P) move through items across column boundaries, without wrapping. Counts apply.
  - `h`/`l` (and ←/→) go to row 0 of the previous or next column.
  - Everything else is unchanged.

- [ ] **Step 1: Write the failing tests.**

```swift
@Test func listNavigationCrossesSections() {
  var s = OverlayState(columns: [col("a", [k(1), k(2)]), col("b", [k(3)])], groupNames: ["a","b"], selecting: k(2))
  s.listNavigation = true
  _ = s.handle(.char("j")); #expect(s.selectedKey == k(3))
  _ = s.handle(.char("j")); #expect(s.selectedKey == k(3))   // no wrap
  _ = s.handle(.char("k")); #expect(s.selectedKey == k(2))
}
@Test func listNavigationHLGoToSectionStart() {
  var s = OverlayState(columns: [col("a", [k(1), k(2)]), col("b", [k(3), k(4)])], groupNames: ["a","b"], selecting: k(2))
  s.listNavigation = true
  _ = s.handle(.char("l")); #expect(s.selectedKey == k(3))
  _ = s.handle(.char("j")); _ = s.handle(.char("h")); #expect(s.selectedKey == k(1))
}
```

- [ ] **Step 2: Run `swift test`.** Expected: these tests fail.
- [ ] **Step 3: Implement `listNavigation`.** Then run `swift test`. Expected: all pass.
- [ ] **Step 4: `ListLayout`.**
  - A single list, 560 pt wide.
  - Section headers read `"1 API"`, and "OTHER" has no number.
  - Rows are the same as in columns, including chips, glyphs and the focus mark.
  - It scrolls to keep the selection visible. The height is capped at 70%, as in Task 5.
- [ ] **Step 5: `StripLayout`.**
  - Horizontal clusters per visible column, with 44 pt icons and chips under them.
  - A small uppercase header per cluster and 1 px dividers between clusters.
  - The selected icon sits on an accent tile.
  - The selected item's `app — title` shows centred below.
  - It scrolls horizontally when wider than 90% of the screen.
  - Prompts (filter, tag, rename) and the hint footer stay at the bottom.
- [ ] **Step 6: Wiring.**
  - The panel picks the view by `ui.layout`.
  - The controller sets `state.listNavigation = (ui.layout == .list)` on open.
  - A layout change applies live; an open overlay is re-rendered.
- [ ] **Step 7: Settings › General.** Add the "Overlay layout" radio: Columns, List, Strip. It writes `layout`.
- [ ] **Step 8: Snapshots.** Add `x-list.png`, `x-strip.png` and the light variants. View them.
- [ ] **Step 9: README.** Document the layouts and how their keys differ: list j/k crosses sections.
- [ ] **Step 10: Verify** the build, tests, snapshots and relaunch.
- [ ] **Step 11: Commit** `feat: list and strip overlay layouts`.

---

### Task 8: Direct group keys (Stage 4)

**Files:**
- Modify: `Sources/JumplistCore/Navigation.swift`, `Hud.swift`
- Modify: `Sources/Jumplist/Controller.swift`, `SettingsView.swift`, `KeyRecorder.swift`, `README.md`
- Test: `Tests/JumplistCoreTests/NavigationTests.swift`

**Interfaces:**
- Consumes: `Config.groupJump`, `groupJumpProblem` and `formatModifiers` from Task 2.
- Produces:
  - `public func targetGroupNumber(_ n: Int, columns: [Column], history: History) -> WindowKey?`. It returns the column with `number == n`, landing on the same pick as `targetGroup`: its last-used item, else its first. A missing or empty group returns nil.
  - `public func hudNoGroup(_ n: Int) -> HudMessage`, which is `.noTarget("No group \(n)")`.

- [ ] **Step 1: Write the failing tests.**

```swift
@Test func groupNumberLandsOnLastUsed() {
  var h = History(); h.recordActivation(k(3), group: "b")
  let cols = [col("a", [k(1)], number: 1), col("b", [k(2), k(3)], number: 2)]
  #expect(targetGroupNumber(2, columns: cols, history: h) == k(3))
  #expect(targetGroupNumber(1, columns: cols, history: h) == k(1))
  #expect(targetGroupNumber(5, columns: cols, history: h) == nil)
}
```

- [ ] **Step 2: Run `swift test`.** Expected: these tests fail.
- [ ] **Step 3: Implement.** Refactor `targetGroup`'s `pick` into a shared private helper. Then run `swift test`. Expected: all pass.
- [ ] **Step 4: Tap.**
  - `TapState` gains `groupJump: Set<Modifier>?`.
  - When the overlay is not visible and not paused, a keyDown whose modifiers equal `groupJump` and whose key code is a digit 1–9 (the `keyCodes` for "1"…"9") becomes `.hotkey`-like work that calls `performGroupJump(n)` on main.
  - Auto-repeat is swallowed.
  - The work switches to the target and shows the popup strip, or shows `hudNoGroup(n)`.
- [ ] **Step 5: Settings › Keys.** Add a "Jump to group 1–9" row:
  - a toggle, plus a recorder that captures modifiers only;
  - it finishes recording on the first keyDown, taking that event's modifiers, or on Esc;
  - `groupJumpProblem` is shown in red under the row;
  - it writes `[keys] group_jump = "<formatModifiers>"`, and turning it off writes `""`.
- [ ] **Step 6: README.** Document `group_jump`, its validation and the ⌃1–9 warning.
- [ ] **Step 7: Verify** the build, tests and relaunch. Report the hands-on check: ⌃⌥2 with the config set.
- [ ] **Step 8: Commit** `feat: direct group keys (group_jump + 1–9)`.
