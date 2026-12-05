# Grouped, Vim-driven App Switcher for macOS — Design

Date: 2026-12-04
Name: **Jumplist** (chosen by user). Code lives in `ideate/jumplist/`.

## Intent and why

macOS Cmd-Tab orders apps by recency, so positions shuffle every time you switch and muscle memory never forms. The user wants a switcher where:

- **Order is stable.** Nothing moves because you used it.
- **Apps are grouped**, arbitrarily, by hand — and navigation works at three levels: *between groups*, *within a group*, and *across everything*.
- **Navigation is Vim-like.**
- **Each running instance is its own item.** The user runs several Chrome processes with different `--user-data-dir` (and different DNS/hosts setups); these must be separately switchable and can live in different groups.

It's a personal daily-driver tool, used dozens of times a day, so speed and predictability matter more than features.

## Goals

1. List all running user-facing app **instances** (one item per process, not per bundle ID).
2. User assigns running instances to named groups by hand; group *names* persist in config, membership lasts as long as the process.
3. Modal overlay (layout: columns, chosen by user) for browsing/switching with Vim keys.
4. Global hotkeys for the frequent moves, working without opening the overlay.
5. Stable ordering everywhere.

## Non-goals (for now)

- Launching instances that aren't running. Groups show **running instances only**.
- Remembering membership across app quits or reboots.
- Window-level switching/grouping. The unit is the process.
- Automatic / rule-based tagging. Tagging is manual only.
- Mac App Store distribution.
- Spaces / window layout management.

## Anti-goals (failure even if it "works")

- Anything reorders by recency.
- The overlay feels laggy (target: visible within ~50 ms of the hotkey).
- Cancelling the overlay (`Esc`) disturbs focus — the previously focused app must stay exactly as it was.
- Switching to "Chrome · staging" lands in the other Chrome instance.

## Constraints

- macOS 14+ (user is on a current release).
- Needs Accessibility permission (event tap + raising windows). TCC permission is tied to code signature: builds must be signed with a **stable identity** (a local self-signed/dev certificate), not ad-hoc, or the permission resets on every rebuild.
- Public `NSRunningApplication.activate` is unreliable for bringing *another* process forward on recent macOS, especially between two instances of the same bundle. Use the approach AltTab uses: private SkyLight `_SLPSSetFrontProcessWithOptions` + `SLPSPostEventRecordTo` to make the target frontmost, then `AXRaise` its main/focused window. Fall back to public API if symbols are missing.

## Approaches considered

1. **Native Swift app — chosen.** Menu-bar agent (`LSUIElement`), non-activating `NSPanel` overlay, `CGEventTap` for keys, `NSRunningApplication` for instances (identified by PID), config as a plain file. Most up-front work; fastest, most native result; full control.
2. **Hammerspoon config.** Usable in an afternoon, but dependent on Hammerspoon, overlay via webview is slower/less native, and it hits limits as the tool grows. Kept in mind as a possible throwaway spike for keymap feel; not chosen.
3. **Electron/Tauri.** Dropped: heavy, slow to show, poor fit for an instant overlay.

User picked 1.

## Decided with the user

- **Unit = running process instance.** Two Chrome processes with different `--user-data-dir` are two items.
- **Grouping is arbitrary and manual** (`t` to tag). Untagged instances appear in a trailing **"other"** group.
- **Running instances only.**
- **Identity is the PID, like macOS itself; tags die with the process** — re-tag after a quit/relaunch.
- **One group per instance.**
- **Name: Jumplist**, code in a new `jumplist/` directory inside `ideate/`.
- **Interaction = modal overlay + direct global hotkeys** (option 3 of the interaction choices).
- **Overlay layout = columns (A):** one column per group, left-to-right in group order; instances top-to-bottom; `h/l` moves between columns, `j/k` within. Mode line at the bottom (`NORMAL` / `FILTER` / `TAG`) with key hints.
- **Native Swift.**

## Design

### Instances and identity

- Enumerate `NSWorkspace.shared.runningApplications` with `activationPolicy == .regular`. Observe launch/terminate notifications to stay live.
- **Identity = PID**, exactly as macOS itself distinguishes instances. No launch-argument reading.
- **Tags are tied to the live process (confirmed by user).** When an instance quits, its membership is gone; a relaunched instance appears in "other" and must be re-tagged with `t`. Nothing re-matches across restarts.
- **Label:** app name, plus a subtitle to tell same-app instances apart — an alias the user can set when tagging; otherwise the frontmost window title, falling back to `#2`, `#3` by launch order.

### Groups and ordering

- A group is a name + ordered list of PIDs. Group order is user-defined.
- An instance belongs to **at most one group** (confirmed by user). So "current group" is always the frontmost instance's group, `H`/`L` *move*, and `x` returns it to "other".
- Within a group, order is the order instances were tagged, adjustable by the user.
- "other": untagged running instances, ordered by **launch time** (oldest first) — stable, never recency.
- Empty groups (no running members) are **hidden** in the overlay but kept in config. *(Final behaviour, 2026-12-05, see `plans/2026-12-05-jumplist-ux.md` Decisions: an empty group's column is hidden, but the group and its name stay in config and in the `t` list. A group is deleted only explicitly: `D` in the overlay, ⌃D in the `t` list, or editing the config. An intermediate "delete when empty" change was reverted.)*

### Config file

> **Superseded note (2026-12-05).** Group names and their order persist in `groups` even when a group is empty (its column is hidden), and deletion is explicit (`D`, ⌃D in `t`, or editing the file). A named group's column number is its 1-based position in `groups`. See `docs/superpowers/plans/2026-12-05-jumplist-ux.md`, Decisions.

`~/.config/jumplist/config.toml` (plain, hand-editable; reloaded on change):

```toml
groups = ["api", "web", "comms"]   # names and order only; must precede [keys] to be valid TOML

[keys]               # all rebindable; defaults shown
overlay      = "alt-tab"
next_in_group = "alt-]"
prev_in_group = "alt-["
next_group   = "alt-}"
prev_group   = "alt-{"
last         = "alt-`"


```

Membership lives only in memory (it's per-PID and dies with the process). The file holds keybindings and the list/order of group names, so `t` offers your usual groups. Creating a group via `t` appends it to this list.

TOML vs JSON is the builder's call; must be human-editable and round-trip without destroying user formatting where feasible.

### Global hotkeys (no overlay)

- `⌥⇥` open overlay
- `⌥]` / `⌥[` next / prev instance in the **current group** (group of the frontmost instance; wraps)
- `⌥}` / `⌥{` next / prev **group**; focuses the instance last used *in that group* (or its first)
- `` ⌥` `` toggle to previously focused instance
- If the frontmost instance is untagged, "current group" = "other".

### Overlay (columns)

- Non-activating floating `NSPanel`, centered on the screen with the mouse/active window. It does **not** take focus; while open, a `CGEventTap` swallows keystrokes and routes them to the overlay. `Esc` closes with zero focus change.
- Opens with the cursor on the currently frontmost instance.

Normal mode keys:

| Key | Action |
|---|---|
| `h` / `l` | previous / next group (column); cursor goes to same row, clamped |
| `j` / `k` | down / up within group |
| `gg` / `G` | first / last in group |
| `0` / `$` | first / last group |
| `{count}` | prefix for motions (`3j`, `2l`) |
| `1`–`9` (as `g1`…) | jump to group N *(builder may pick exact binding; counts must not conflict)* |
| `Enter` | switch to selected, close |
| `Esc` | close, no change |
| `/` | filter mode |
| `t` | tag mode on selected instance |
| `H` / `L` | move selected instance to previous / next group |
| `J` / `K` | reorder selected instance down / up within group |
| `x` | untag (move to "other") |

Filter mode (`/`): fuzzy match over app name, alias/subtitle, and group name — this is the **across all groups** search. Non-matching items hide; empty columns collapse. `Enter` switches to the top/selected match; `Ctrl-n/Ctrl-p` or arrows move; `Esc` returns to normal mode.

Tag mode (`t`): small prompt listing existing groups with fuzzy completion; typing a new name creates the group (appended at the end). Optional second field for alias. `Enter` confirms, `Esc` cancels. Changes are written to the config file immediately.

Group management beyond this (rename/delete/reorder groups) happens by editing the config file in v1. *(Superseded 2026-12-05: the overlay now has `R` rename, `<`/`>` reorder, `D` delete and `u` undo, and each change rewrites the `groups` line.)*

### Switching mechanics

1. Make target PID frontmost via SkyLight private API (see Constraints), fallback `activate`.
2. `AXRaise` its focused/main window. If all its windows are minimized, unminimize the most recent one. If it has no windows, just activate.
3. "Previous instance" (for `` ⌥` ``) and per-group "last used" (for `⌥}`/`⌥{`) are updated on **every** activation system-wide (observe `NSWorkspace.didActivateApplicationNotification`), not just switches made through Jumplist — so clicking a window or using Cmd-Tab keeps them accurate. Jumplist's own activations (if any) are ignored. *(My call: switching through Jumplist alone would leave stale targets.)* This history only affects which instance a hotkey lands on; it never affects displayed order.

### App shell

- Menu-bar icon: Open config, Reload config, Permission status, Quit. No Dock icon.
- First run: explains and requests Accessibility permission; works degraded (menu only) until granted.
- Launch-at-login via `SMAppService`.

### Structure (suggested)

- **Core (pure Swift, unit-tested):** instance model, group/order model (PID → group, in memory), config parse/write, overlay navigation state machine (key → new state), filter matching.
- **System layer (thin):** workspace observer, event tap, focus/raise, panel rendering (SwiftUI inside `NSPanel` is fine).

## Left to the builder

- Project layout (SwiftPM vs Xcode project), signing setup script.
- TOML library or JSON.
- Visual polish of the overlay (base it on mockup A: dark rounded panel, column per group, highlighted current column and selected row, mode line).
- Fuzzy matching algorithm.
- Exact `g1…g9` binding.
- Multi-monitor placement details.

## Open questions

None. Builder check done; single-group membership confirmed by user; activation tracking settled as builder-side call (see Switching mechanics).
