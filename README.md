# Jumplist

A keyboard-first window switcher for macOS that lives in the menu bar.

- **Every window is an item.** Three Chrome windows are three items; separate app instances stay separate.
- **You decide the order.** Put items into named groups (the rest go to `other`); nothing reorders by recency.
- **Fast to drive.** Vim-style keys, jump labels, filter, hold-and-release like ⌘⇥, drag and drop.
- **All Spaces.** Windows on every Space are listed, full-screen ones included; switching moves you there.

## Install

Requires macOS 14+ and Swift 6 (Xcode or a toolchain).

```sh
scripts/make-dev-cert.sh   # once: a stable "Jumplist Dev" signing identity (asks for your password)
scripts/install.sh         # build a release, copy it to /Applications, launch it
```

Grant **Accessibility** when asked (System Settings › Privacy & Security › Accessibility). The
stable signing identity keeps that grant across rebuilds. Turn on **Launch at login** in
Settings › General.

## Hotkeys

| Default | Action |
| --- | --- |
| ⌥⇥ | Open the overlay (hold ⌥, tap ⇥ to step, release to switch) |
| ⌥] / ⌥[ | Next / previous window in the current group |
| ⌥} / ⌥{ | Next / previous group (its last-used window) |
| ⌥` | Previous window |
| `group_jump` + 1–9 | Straight to group N (off by default) |

A small popup shows where a hotkey took you (`switch_popup`).

**Replace ⌘⇥:** set `overlay = "cmd-tab"`. While Jumplist runs, the system switcher (⌘⇥, ⌘⇧⇥) is
turned off, and it is restored when Jumplist quits. This uses a private macOS call, as AltTab
does; after a crash the system switcher stays off until Jumplist runs again or you log out.

## The overlay

Three layouts (`layout`): **columns** (a column per group), **list** (one list, groups as
sections) and **strip** (⌘⇥-style icons, groups side by side).

**Hold and release.** Opened with its chord held, the overlay starts on your previous window, and
releasing the modifier switches to the selection, so a quick tap flips back without the panel
appearing. `/`, `t`, `R` or `?` keep it open until ⏎ or Esc. With `hold_to_switch = false` it
opens on the focused window and waits for ⏎.

**Jump labels.** Each window has a sticky letter (`a s d f e r w c v n m i o p`, then `za`, `yb`…);
typing it switches at once.

**Mouse.** Click a window to switch to it. Drag one to rearrange: a marker shows where it lands,
in any group or `other`. Esc cancels; `u` undoes.

### Keys

| Key | Action |
| --- | --- |
| ⏎ / ⇧⏎ | Switch / switch and open a window if the app has none |
| Esc, `q` | Close |
| `h` `j` `k` `l`, arrows | Move (counts work: `3j`) |
| ⇥ / ⇧⇥ | Next / previous window, wrapping |
| `gg` `G` · `0` `$` · `g1`–`g9` `go` | First / last window · first / last group · group N / `other` |
| `H` `J` `K` `L` | Move the window the way `h` `j` `k` `l` move the selection |
| `t` · `x` | Tag into a group (with an optional alias) · untag |
| `R` · `<` `>` · `D` | Rename · move · delete the current group |
| `/` | Filter (fuzzy) |
| `u` | Undo (up to 50 steps) |
| `?` | Help for the current layout |

Motion follows the layout:

| | columns | list | strip |
| --- | --- | --- | --- |
| `j` / `k` | down / up the column | down / up, across groups | group on the left / right |
| `h` / `l` | previous / next column | previous / next group | left / right, across groups |

In list and strip, moving a window along the row (`J`/`K` in list, `H`/`L` in strip) carries it
into the neighbouring group at the edge. You can keep holding ⌥ (or ⌘ with ⌘⇥) after opening:
⌥L reads as `l`.

Glyphs: ⊖ minimized · slashed eye: app hidden · window with a plus: app has no windows ·
? : can only be raised by activating its app.

## Configuration

`~/.config/jumplist/config.toml` is created on first run and reloaded on every edit. Settings
(⌘, from the menu) edits the same file, and problems show as warnings in the menu.

```toml
groups = ["api", "web", "comms"]   # column order; must come before any [section]

[keys]
overlay       = "alt-tab"          # "cmd-tab" replaces the system switcher
next_in_group = "alt-]"
prev_in_group = "alt-["
next_group    = "alt-}"
prev_group    = "alt-{"
last          = "alt-`"
group_jump    = ""                 # e.g. "ctrl-alt": ⌃⌥1–9 jump to group N

[ui]
layout            = "columns"      # "columns", "list" or "strip"
hold_to_switch    = true           # release the held chord to switch
jump_labels       = true           # letter chips; typing one switches
key_hints         = true           # hint line at the bottom
mode_badge        = true           # the NORMAL badge
single_group_name = true           # the header when only one group is shown
switch_popup      = true           # popup after a hotkey switch
overlay_screen    = "focused"      # or "mouse"
windowless        = "activate"     # "reopen": open a window, like a Dock click
```

Chords are modifiers (`cmd`, `alt`, `ctrl`, `shift`) plus a key, joined with `-`. Group names and
their order are saved. Memberships, aliases and the order inside `other` are kept in memory and
end with the window (or when Jumplist quits). An empty group is hidden, not deleted.

## Troubleshooting

- **Hotkeys do nothing:** the menu should say `Accessibility: Granted`. If it doesn't (or the
  signing identity changed), remove Jumplist from the Accessibility list, add it again and relaunch.
- **Not granted although it's on:** run `tccutil reset Accessibility local.jumplist.Jumplist`, then grant it again.
- Launch the app with `open`, not by running the binary (macOS would check the terminal instead).
- Logs: `log stream --predicate 'subsystem == "local.jumplist.Jumplist"'`

## Development

```sh
swift test             # core tests
scripts/run.sh         # debug build, launched from build/
scripts/bundle.sh      # build and sign build/Jumplist.app (debug or release)
```

`JumplistCore` holds the tested logic; `Jumplist` is the AppKit/SwiftUI app.
`JUMPLIST_CONFIG_PATH` points at another config file. Debug builds also honour
`JUMPLIST_SNAPSHOT=out.png` and `JUMPLIST_SETTINGS_SNAPSHOT=out.png` (render the UI to images),
`JUMPLIST_DUMP_WINDOWS=out.json` and `JUMPLIST_FOCUS_TEST=<windowID>`. Designs and plans are in
`docs/superpowers/`.
