# Jumplist Settings Window Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a Settings window (General + Keys) that reads and writes `config.toml`.

**Architecture:**
- **JumplistCore** gets three things: `[ui]` parsing, a line-preserving setting writer, and chord formatting/validation. All are pure and tested.
- **The app** gets a SwiftUI Settings window in an `NSWindow`, a key recorder, tap pausing, and live application of settings.

**Tech Stack:** Swift 6.3, SwiftPM, Swift Testing, AppKit + SwiftUI, ServiceManagement.

**Spec:** `docs/superpowers/specs/2026-12-05-jumplist-settings-design.md`

## Global Constraints

- `config.toml` is the single source of truth for everything except launch at login, which lives in `SMAppService`.
- Writes change only the target line. A missing section or key is appended. All other bytes stay unchanged.
- The `[ui]` defaults are `switch_popup = true`, `key_hints = true` and `overlay_screen = "focused"`.
- A hotkey chord needs at least one of ⌘ ⌥ ⌃. A chord is unique across the six actions.
- Settings apply immediately, with no relaunch. The overlay open path stays cache-only.
- Debug hooks stay `#if DEBUG`.
- Never run the binary directly except in snapshot mode. Relaunch with `pkill -x Jumplist; open build/Jumplist.app`.
- Commits end with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.

## Review Focus

1. **Comments and blank lines survive.** Saving a hotkey or `[ui]` value must keep every comment and blank line. A file whose `[ui]` section is missing gets one appended.
2. **The recorder never fires the real hotkey,** and the tap always resumes, even if the window closes mid-record.
3. **A config edited on disk updates an open Settings window** without clobbering a recording in progress.
4. **No relaunch is needed to stop the popup.** Turning off the switch popup while a HUD is showing hides it.
5. **Launch at login matches reality.** The toggle shows the real `SMAppService` status, including "requires approval".

---

### Task 1: Core: `[ui]` config, setting writer, chord format/validation

**Files:**
- `Sources/JumplistCore/Config.swift`, `KeyChord.swift`
- `Tests/JumplistCoreTests/ConfigTests.swift`, `KeyChordTests.swift`

**Interfaces (produces):**
- `public enum OverlayScreen: String, Sendable { case focused, mouse }`
- `public struct UISettings: Equatable, Sendable { switchPopup: Bool; keyHints: Bool; overlayScreen: OverlayScreen; static let defaults }`
- `Config` gains `public var ui: UISettings`, with `Config.defaults.ui == .defaults`.
- `parseConfig` accepts a `[ui]` section.
  - Booleans are bare `true` or `false`. `overlay_screen` is a quoted string.
  - An unknown key or bad value adds a warning and keeps the default.
  - `[ui]` is no longer an "unknown section".
- `public func updatingSetting(in text: String, section: String, key: String, value: String) -> String`
  - `value` is the raw TOML value, already quoted where needed.
  - If the key exists in that section, its value is replaced. A trailing `# comment` on that line is kept.
  - If the section exists but the key doesn't, `key = value` goes after the section's last non-blank line.
  - If the section doesn't exist, `\n[section]\nkey = value\n` is appended. Make sure the file ends with a newline first.
  - `groups` handling is untouched.
- `public func formatKeyChord(_ chord: KeyChord) -> String?` is the inverse of `parseKeyChord`.
  - Modifiers come in the order `cmd-alt-ctrl-shift`, then the key name.
  - Shifted punctuation is written the way the parser expects, e.g. `alt-}` rather than `alt-shift-]`. Pick whichever round-trips.
  - Returns nil for a keyCode it can't name.
- `public func displayString(_ chord: KeyChord) -> String`. Uses macOS symbols in the order ⌃⌥⇧⌘, then the key: `⇥`, `]`, `` ` ``, `Space`, `⏎`, letters uppercase.
- `public func chordProblem(_ chord: KeyChord, for action: HotkeyAction, in keys: [HotkeyAction: KeyChord]) -> String?`
  - With no ⌘/⌥/⌃: `"Add ⌘, ⌥ or ⌃"`.
  - Used by another action: `"Already used by <Action title>"`.
  - Otherwise nil.
- `public extension HotkeyAction { var title: String }` returns "Open overlay", "Next in group", "Previous in group", "Next group", "Previous group", "Previous window".

**Tests:**
- `uiDefaultsWhenMissing`
- `uiParsesValues`
- `uiBadValueWarnsAndDefaults`
- `updatingSettingReplacesKeepingComment`: `overlay = "alt-tab"  # mine` becomes `overlay = "cmd-j"  # mine`.
- `updatingSettingAddsKeyToExistingSection`
- `updatingSettingAppendsMissingSection`
- `updatingSettingLeavesOtherLinesByteIdentical`
- `formatKeyChordRoundTripsAllDefaults`: format then parse each default gives the same chord.
- `displayStringSymbols`: `alt-tab` gives `⌥⇥`, and `alt-}` gives `⌥⇧]` or `⌥}` (match the parser's semantics and document which).
- `chordProblemNoModifier`
- `chordProblemDuplicate`
- `chordProblemOK`

**Commit:** `feat(core): [ui] settings, line-preserving setting writer, chord format/validate`

---

### Task 2: App: apply settings live; pause hotkeys

**Files:**
- `Sources/Jumplist/ConfigFile.swift`, `Controller.swift`, `HudPanel.swift`
- `Sources/Jumplist/OverlayPanel.swift`, `OverlayView.swift`, `Snapshot.swift`

**Behaviour:**
- `ConfigFile.writeSetting(section:key:value:)` reads the file and calls `updatingSetting`. Like `writeGroups`, it suppresses the self-reload, then writes atomically. It also updates the in-memory `config` and calls the `onChange` path, so the app applies the change immediately even though the reload is suppressed.
  - If the file can't be read, nothing is written and the error is logged.
- `Controller.apply(config:)` stores `config.ui`:
  - `switchPopup == false`: global hotkeys never show the HUD, and an HUD that's already showing is hidden.
  - `keyHints == false`: the overlay hides its bottom hint line in every mode, plus the first-run banner. The mode name and the prompt fields stay. Pass `showHints` through `OverlayModel`, and include it in the panel's height reserve.
  - `overlayScreen == .mouse`: the overlay and HUD use the mouse's screen and ignore the focused frame.
- Pausing:
  - Add `TapState.paused: Bool`. While it's set, the tap matches no global chords and passes every event through.
  - Add `Controller.setHotkeysPaused(_:)`.
  - Global hotkeys are also ignored while `SettingsWindow.isKey`. Expose a closure the Controller checks in `perform` and `openOverlay`.
- Snapshot: add `x-nohints.png`, the overlay with `keyHints = false`.

**Verify:**
- `swift build` with no warnings and `swift test` all green.
- Bundle, run the snapshot, and look at the no-hints image.
- Relaunch.

**Commit:** `feat: apply [ui] settings live; pausable hotkeys`

---

### Task 3: App: Settings window

**Files:**
- New: `Sources/Jumplist/SettingsWindow.swift` (the `NSWindow` controller), `SettingsView.swift` (SwiftUI) and `KeyRecorder.swift`.
- `AppDelegate.swift`

**Behaviour:**
- **Menu:**
  - Add a **Settings…** item with key equivalent `,` after the status items.
  - Remove the menu's Launch at Login toggle.
  - Keep Open Config, Reload Config and Quit.
- **Window:**
  - Titled and closable, about 520×420, centred on first open, single instance.
  - On open: `NSApp.activate()` (macOS 14 API), then make it key and order it front.
  - On close: return to the previous app with `NSApp.hide(nil)` only if Jumplist has no other windows.
  - A `TabView` with **General** and **Keys**.
- **General tab:**
  - **Launch at login:** a toggle bound to `SMAppService.mainApp.status`. It re-reads the status on appear and after toggling. In `.requiresApproval` it shows "Needs approval in System Settings" with a button that runs `SMAppService.openSystemSettingsLoginItems()`. Errors show inline.
  - **Show switch popup** and **Show key hints:** toggles that write `[ui]` through `ConfigFile.writeSetting`.
  - **Overlay opens on:** a radio choice writing `overlay_screen`.
  - The **Open config.toml** button reuses the menu action.
- **Keys tab:** one row per `HotkeyAction`: the title, a recorder field showing `displayString`, and a ⟲ button (disabled when the chord is already the default).
  - Clicking the field starts recording. It pauses hotkeys and installs a local `NSEvent` keyDown monitor while the window is key.
  - The next keyDown with modifiers gives a `KeyChord` (key code plus modifier flags).
  - Esc with no modifiers cancels.
  - If `chordProblem` is non-nil, the field shows the message in red under the row and nothing is written.
  - Otherwise it writes `[keys] <action> = "<formatKeyChord>"`. If `formatKeyChord` returns nil, it shows "Unsupported key".
  - Recording ends on success, Esc, clicking elsewhere, or the window closing or resigning key. Ending always unpauses the hotkeys and removes the monitor; use `defer`-style cleanup.
  - **Restore defaults** writes all six defaults.
- **Live sync:** the window's model observes the Controller's or ConfigFile's current `Config`. External edits update the rows, except a row that is mid-recording.
- **Debug snapshot:** add `#if DEBUG` env `JUMPLIST_SETTINGS_SNAPSHOT=<path>`. It renders both tabs to PNGs and exits. View them.

**Verify:**
- Build and test, bundle, then view the snapshots and relaunch.
- Live check with osascript or menu: open Settings from the status menu. If there's no way to click, at least open it from the `#if DEBUG` hook and screenshot it.
- Report what couldn't be checked by hand: recording keys and the login toggle.

**Commit:** `feat: Settings window (General, Keys) with key recorder`

---

### Task 4: Docs

- **README:** the Settings window, the `[ui]` keys, launch at login moved to Settings, and the recorder rules.
- **Settings spec:** link it from the README.

**Commit:** `docs: settings window`
