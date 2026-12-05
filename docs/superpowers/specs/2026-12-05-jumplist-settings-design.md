# Jumplist Settings Window: Design (short)

Date: 2026-12-05. Approved by the user in conversation. It builds on the v1, windows and UX-pass specs and plans.

## Intent

Configure Jumplist without hand-editing `config.toml`: hotkeys, launch at login, key hints, and the other display options.

## Decided with the user

- A **Settings window**, opened from **Settings… (⌘,)** in the menu-bar menu, with **General** and **Keys** tabs.
- **`config.toml` stays the single source of truth.** The window writes only the lines it changes, so comments and layout survive. Editing the file while the window is open updates the window.
- **Keys tab:** one recorder field per hotkey (open overlay, next/prev in group, next/prev group, previous window).
  - Click a field, then press a new combo. Esc cancels.
  - **Jumplist's own hotkeys pause while recording (user OK'd).**
  - A combo with no modifier, or one already used by another action, is rejected and the action that owns it is named.
  - Each field has a ⟲ reset to its default. **Restore defaults** resets them all.
- **General tab:**
  - **Launch at login.**
  - **Show switch popup:** the HUD for ⌥] ⌥[ ⌥} ⌥{ ⌥`.
  - **Show key hints:** the user's "tooltip". When off, the overlay's bottom hint line and the "Press t to tag…" banner are hidden.
  - **Overlay opens on:** the focused window's screen (default) or the mouse's screen.
- Opening Settings makes Jumplist active for that window only, since it has no Dock icon. Global hotkeys are ignored while the Settings window is focused, so the overlay can't open on top of it.

## Approaches

1. **Settings window writing `config.toml` (chosen).** One place for everything. Hand edits and the window stay in sync.
2. A separate settings file, or `UserDefaults`. Rejected: configuration would be split in two, and the hand-edited file would stop being authoritative.

## Config format

```toml
groups = [...]

[keys]
overlay = "alt-tab"
# …

[ui]
switch_popup = true          # default true
key_hints = true             # default true
overlay_screen = "focused"   # "focused" | "mouse"; default "focused"
```

- Unknown `[ui]` keys and bad values produce warnings (shown in the menu) and fall back to the defaults, like `[keys]` does today.
- Saving a key writes `[keys]` in the existing chord syntax, e.g. `alt-]`. A missing section or key line is added. Every other line stays byte-for-byte unchanged.

## Designer's calls

- **Launch at login is not stored in `config.toml`.** macOS (`SMAppService`) is the only source of truth, because a second copy could disagree with what macOS actually does. The toggle reads and writes `SMAppService` directly. If approval is needed, it shows the status and a button that opens System Settings › Login Items.
- **The menu changes:** the menu-bar "Launch at Login" toggle moves into Settings. Open Config and Reload Config stay in the menu.
- Writes from the window use the existing self-write suppression, so they don't trigger a reload loop.
- The Settings window is a normal titled, closable window that floats like a standard macOS settings window. It's SwiftUI inside an `NSWindow`, because the app runs on the AppKit app lifecycle, not SwiftUI's.

## Anti-goals

- A setting that's saved but not applied until a relaunch.
- Losing user comments or formatting in `config.toml`.
- A recorder that lets the combo through and triggers the real hotkey.
- Being able to save a combo that conflicts with another action or has no modifier.
