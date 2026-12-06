# Jumplist

Jumplist is a menu-bar app switcher for macOS. Every window is an **item**, so three Chrome
windows are three items. Items go into a named **group** or into `other`. Global hotkeys move
between items in a group and between groups. A column overlay with vim-style keys lets you
pick, filter and tag items. Windows on every Space are listed, including full-screen windows,
and switching to one moves you to its Space. An app with no windows shows as one windowless item.

Each overlay row is one line: the app icon, the app name, then ` · ` and the window title (or
the alias), truncated at the tail. A column with more rows than fit (the panel is at most 70% of
the screen height) shows `n more` and follows the selection as you move with the keyboard; there
is no trackpad or mouse-wheel scrolling of a column.

## The overlay

The overlay opens on the screen that holds the focused window (the mouse's screen if that is
unknown, or always the mouse's screen with [`overlay_screen = "mouse"`](#configuration)) with the focused item selected. Each group is a column. The header reads
`3 NAME · 4`: the group's number, its name, and how many items it holds. The `other` column has
no number. The column you are in has a highlighted border.

**Look.** The overlay is a frosted panel (the system HUD material) with rounded corners and a
hairline border. It follows the system appearance, light or dark, and the selection is drawn in
your system accent colour. With *Reduce Transparency* on it uses an opaque window background
instead of the material. It fades and scales in over about 120 ms (with *Reduce Motion* it only
fades); moving the selection is never animated.

**Size.** The overlay is as tall as its tallest column needs, up to 70% of the screen height.
`other` does not stretch it: it shows as many rows as the tallest group (at least six), then
`n more ▾`; moving into the hidden rows scrolls the column, with `▴ n more` above once rows are
hidden at the top. A group taller than the overlay scrolls the same way. The panel is centred
when it opens; later changes (filtering, tagging) keep its top edge where it is.

**Jump labels.** Every row starts with a small letter chip: its jump label. In normal mode,
typing a label switches to that window at once, the same as selecting it and pressing Enter
(it obeys `windowless`; to reopen a windowless app, select it and press ⇧Enter). The singles
are `a s d f e r w c v n m i o p`; after those, two-key labels are `z`, `y` or `b` followed by a
single (`za`, `ys`, …). A pending `z`/`y`/`b` shows in the bottom line like a pending count; Esc
or a key that doesn't complete a label cancels it. When all 56 are taken, rows have no label.
Labels are sticky: a window keeps its label until it goes away, and a new window takes the first
free one. At launch they are handed out in visual order (groups left to right, then `other`).
Rows hidden behind `n more` keep working labels. In filter, tag, rename and help modes labels are
hidden and letters type text. `jump_labels = false` hides the chips and turns labels off.

Row marks:

- **Focus bar.** A thin bar at the left edge of a row marks the window that is focused right now.
- **Glyphs.** A row with a state is dimmed and carries one or more glyphs after the title:
  - ⊖ (`minus.circle`) the window is minimized;
  - a slashed eye (`eye.slash`) the app is hidden (⌘H);
  - a window with a plus (`macwindow.badge.plus`) a **windowless** item: the app has no windows,
    and switching to it brings the app forward without opening a window (like ⌘⇥). ⇧Enter also
    asks it to show a window, like clicking its Dock icon; see `windowless` below;
  - ? in a circle (`questionmark.circle`) an **unresolved** window: it has no accessibility
    element, so Jumplist can only raise it by activating its app.

When there are too many columns for the screen (they share 90% of its width), the overlay shows
a window of them around the current column, with `◂ n more` on the left and `n more ▸` on the
right for the columns that are off to a side. Moving into a hidden column scrolls the window.

**Layouts.** `[ui] layout` (or Settings › General › Overlay layout) picks one of three; every
layout uses the same keys, modes, labels, filter, tag, help and hold-and-release, and keeps the
bottom line. Switching layout applies at once, even to an open overlay.

- **`columns`** (default): one column per group, as described above.
- **`list`**: one list about 560 pt wide, groups stacked as sections headed `1 API` (number and
  name; `OTHER` has no number). Rows look the same as in columns (chips, glyphs, focus bar). It
  is as tall as it needs, up to 70% of the screen; past that it shows a window around the
  selection with `▴ n more` / `n more ▾`, and keeps the current section's header on top. Keys
  differ in one way: `j`/`k` (↓/↑, ⌃N/⌃P, with counts) move through every item and **cross
  section boundaries** (no wrap at the ends), and `h`/`l` (←/→) go to the **first item** of the
  previous/next section. Likewise `J`/`K` move a window one step, crossing sections, and `H`/`L`
  move it to the start of the previous/next section.
- **`strip`**: like ⌘⇥ — groups as horizontal clusters of 96 pt app icons (one per window) with
  their labels under them, a small `1 API` header over each and thin dividers between. The
  selected icon sits on a grey tile, a dot under an icon marks the focused window, and a small
  badge shows a glyph. Only the selected window's `app — title` is shown, centred under the strip.
  Wider than 90% of the screen, it shows the icons around the selection with `◂ n more` /
  `n more ▸` (icons never shrink). Keys follow the strip's axes: `h`/`l` (←/→, ⌃N/⌃P, with
  counts) step through windows and **cross into the neighbouring cluster** (no wrap at the
  ends); `j`/`k` go to the **first window** of the cluster on the left/right — by keyboard
  position, `j` being left of `k` (↓/↑: next/previous; nothing at the ends); `H`/`L` move the
  window one step left/right, crossing into the neighbouring cluster, and `J`/`K` move it to the
  start of the cluster on the left/right. Help (`?`) and the key hint show these. Filter, tag and rename prompts
  appear in the bottom line.

When nothing is grouped, a hint says to press `t` to tag the window (`key_hints = false` hides it).
Press `?` for a help sheet that lists every key (any of `?`, Esc or `q` closes it).

## Requirements

- macOS 14 or later
- Xcode or a Swift 6 toolchain (`swift build`)

## Build and run

One-time setup, which creates a self-signed code-signing identity called "Jumplist Dev":

```sh
scripts/make-dev-cert.sh
```

macOS asks for your login password once, to trust the certificate for code signing. A stable
signing identity matters because macOS ties the Accessibility grant to the app's signature. With
the same identity, the grant survives rebuilds. With ad-hoc signing, each build looks like a new
app and you would have to grant access again.

```sh
scripts/run.sh                    # quit any running copy, bundle a debug build, open it
scripts/bundle.sh [debug|release] # build and sign build/Jumplist.app (default: debug)
```

`JUMPLIST_SIGN_ID` picks the signing identity. The default is `Jumplist Dev`, and `-` means
ad-hoc. `bundle.sh` stops with an error if the named identity is not a valid code-signing
identity (`security find-identity -v -p codesigning`).

## Accessibility

Jumplist needs Accessibility access for its keyboard event tap and for focusing windows. On first
launch, macOS shows the prompt. You can also grant access in System Settings → Privacy & Security
→ Accessibility. The menu-bar menu shows `Accessibility: Granted` or a `Not granted — Open
Settings…` item. Jumplist starts by itself once access is granted, with no relaunch needed.

If the signing identity changes (a new certificate, or an ad-hoc build), the old grant no longer
matches. Remove Jumplist from the Accessibility list, add it again, and relaunch.

## Configuration

The config file is `~/.config/jumplist/config.toml`. It is created with the defaults if it is
missing. Edits are picked up automatically, and the menu also has **Reload Config**. Any problems
are listed under `Config: N warnings` in the menu. The file stays the source of truth: the
[Settings window](#settings-window) is a front end for it (see the design in
[`docs/superpowers/specs/2026-12-05-jumplist-settings-design.md`](../docs/superpowers/specs/2026-12-05-jumplist-settings-design.md)).

```toml
# Top-level settings come before any [section].
groups = ["api", "web", "comms"]   # order = column order; "other" is reserved

[keys]
overlay       = "alt-tab"
next_in_group = "alt-]"
prev_in_group = "alt-["
next_group    = "alt-}"
prev_group    = "alt-{"
last          = "alt-`"
group_jump    = ""           # e.g. "ctrl-alt": that chord plus 1–9 (top row) jumps to group N; "" = off

[ui]
switch_popup   = true        # show the HUD after a hotkey switch
key_hints      = true        # show hint lines in the overlay
overlay_screen = "focused"   # "focused" or "mouse"
windowless     = "activate"  # "activate" (like ⌘⇥) or "reopen" (like a Dock click)
jump_labels    = true        # letter chips on overlay rows; typing one switches
hold_to_switch = true        # hold the overlay chord, release to switch (like ⌘⇥)
layout         = "columns"   # "columns", "list" or "strip"
single_group_name = true     # false: no group name when only one group is shown
mode_badge     = true        # false: no NORMAL badge (other modes keep theirs)
```

- `groups` must come before `[keys]`. It can span several lines (`groups = [` … `]`, with
  comments and a trailing comma). Strings can be `"double"` or `'single'` quoted.
- A chord is modifiers (`cmd`, `alt`/`opt`, `ctrl`, `shift`) plus a key, joined with `-`. Keys
  use US-ANSI positions. Shifted symbols imply Shift, so `alt-}` is ⌥⇧].
- **`group_jump`** (in `[keys]`, off by default) takes modifiers only, such as `"ctrl-alt"`.
  With it set, those modifiers plus `1`–`9` (top-row digits only, not the keypad) switch
  straight to the group with that [column number](#configuration) without opening the overlay,
  landing where ⌥} would (the
  window you used last in that group, else its first). The [switch HUD](#switch-hud) shows as for
  ⌥}; a group that doesn't exist or is hidden shows `No group N`. The modifiers need ⌘, ⌥ or ⌃,
  and must not make a digit chord that an action already uses; otherwise the keys stay off and
  Settings › Keys shows why under the row. `"ctrl"` alone works but clashes with macOS's ⌃1–9 "Switch to Desktop N"
  shortcuts (when those are on), so Settings warns about it. While the overlay is open, digits
  keep their overlay meaning (counts).
- **`[ui]`** is optional, and every key in it is too. Missing keys keep the defaults shown
  above. `switch_popup = false` turns off the [switch HUD](#switch-hud). `key_hints = false` hides
  the overlay's hint lines (the tag-mode hint and the first-run "press `t`" hint).
  `overlay_screen = "focused"` opens the overlay and the HUD on the screen of the focused window,
  and `"mouse"` opens them on the mouse's screen. `windowless` decides what Enter and the
  hotkeys do on an app with no windows: `"activate"` brings it forward only, and `"reopen"` also
  asks it to show a window, as a Dock click does. ⇧Enter always reopens. Reopening needs no extra
  permission, but it only works when one copy of the app is running: with several (say, Chrome
  profiles run as separate processes) Jumplist can't target one, so it just brings it forward.
  `jump_labels` shows the [jump labels](#the-overlay) and makes typing one switch; `false` hides
  them and letters keep their other meanings. `hold_to_switch` turns on
  [hold-and-release](#overlay-keys): open the overlay with its chord held (starting on the
  previous window), then release the modifiers to switch; `false` opens it on the focused window
  and keeps it open on release. `single_group_name = false` hides the group's name (its column,
  section or cluster header) whenever only one group is shown — e.g. everything is in `other`.
  `mode_badge = false` hides the NORMAL badge; FILTER, TAG, RENAME and HELP still show, since
  keys mean something else there. With no badge and `key_hints = false`, the bottom line
  disappears in normal mode, coming back only for a pending count or label prefix. `layout` picks the
  overlay's [layout](#the-overlay): `"columns"`, `"list"` or `"strip"`.
  A bad value (not `true`/`false`, or an unknown
  `overlay_screen`) or an unknown key is ignored, keeps the default, and adds a warning such as
  `line 12: overlay_screen must be "focused" or "mouse"`. Changes apply right away, with no
  restart.
- **Group names persist.** Names and their order live in `groups`, and `t` offers them all,
  including groups that are empty right now. A group with no windows is **hidden**: its column
  does not show, but the group is kept. Tagging a window into it, or `t` and its name, brings it
  back. A group is deleted only on purpose: `D` in the overlay, ⌃D in the `t` list, or removing
  it from `groups` in the file.
- **Column numbers are stable.** A named group's number is its 1-based position in `groups`, so
  `g3` is always the 3rd configured group, even when other groups are hidden. If that group is
  hidden, `g3` does nothing. `other` has no number: `go` jumps to it.
- Creating, renaming, reordering or deleting a group (and undoing one) rewrites the `groups`
  line, and everything else in the file is kept. A multi-line array becomes one line. Loading
  the config never writes to it. If the file's `groups` value cannot be rewritten safely (for
  example, a missing `]`), the file is left alone and the change lasts only until the next
  reload.
- Reloading the config (an edit to the file, or **Reload Config**) clears the undo history,
  because the file is the source of truth. Members of a group that is removed from the file go
  to `other`. A name you add to `groups` by hand shows up in `t` and, once it holds a window, as
  a column.
- Membership is per window and held only in memory. Tags die with the window: closing a window
  (or quitting its app, or restarting Jumplist) drops its group and alias. Only the group names
  and their order are saved. A windowless app item that you tagged carries over: when the app
  opens its first window, that window inherits the tag.
- `other` is reserved (any case). Group names are trimmed, and names that are empty or that
  repeat another group's (any case) are rejected.

## Settings window

Choose **Settings…** (⌘,) in the menu-bar menu to open it. There is one window, and ⌘W closes it.
It has two tabs.

**General**

- **Launch at login.** See [Launch at login](#launch-at-login).
- **Show switch popup** (`switch_popup`) and **Show key hints** (`key_hints`).
- **Show the group name when only one group is shown** (`single_group_name`) and **Show the
  NORMAL mode badge** (`mode_badge`).
- **Show jump labels** (`jump_labels`).
- **Hold ⌥ to switch on release** (`hold_to_switch`). The label names the modifiers of your
  overlay chord. If the chord has no ⌘, ⌥ or ⌃, the toggle is disabled with a note saying so.
- **Overlay layout** (`layout`): Columns, List or Strip.
- **Overlay opens on** (`overlay_screen`): the screen of the focused window, or the screen with
  the mouse pointer.
- **Selecting a windowless app** (`windowless`): brings it forward, or opens a window.
- **Open config.toml** opens the file in your editor.

**Keys** lists the six hotkeys. To change one:

- Click its shortcut. The field reads `Type shortcut…`. Press the new combination, and it is
  saved at once.
- Esc cancels. Clicking anywhere else also ends the recording.
- The combination needs ⌘, ⌥ or ⌃ (Shift alone is not enough). Otherwise the row shows
  `Add ⌘, ⌥ or ⌃`.
- Common ⌘ system shortcuts are reserved, since the hotkey tap would swallow them in every app:
  ⌘ (or ⇧⌘) with C, V, X, Z, A, S, W, Q, T, N, F, P, O, H, M, Tab, Space or `,` shows
  `Reserved by macOS (⌘X)`. Adding another modifier, such as ⌥⌘X, is allowed.
- F-keys, arrows, Delete and keypad keys can't be recorded yet.
- A combination that another action already uses is rejected, and the row names the owner
  (`Already used by Next group`). Nothing is written.
- The ⟲ button on a row restores that hotkey's default. It is greyed out when the hotkey already
  has its default.
- **Restore defaults** resets all six at once and turns **Jump to group 1–9** off.

**Jump to group 1–9** (`group_jump`) is a toggle plus a modifier field. Turning it on with nothing
saved starts recording: press any key while holding the modifiers you want (say ⌃⌥ and any key),
and the modifiers alone are saved, shown as `⌃⌥1–9`. Click the field to record again; Esc
cancels; a key without a modifier shows `Add ⌘, ⌥ or ⌃`. Modifiers whose digit chords another
action uses are rejected (`Already used by …`). ⌃ alone is saved but the row warns
`Clashes with macOS desktop shortcuts (⌃1–9)`. Turning the toggle off writes `group_jump = ""`.

Global hotkeys are paused while a field is recording and while the Settings window is focused, so
pressing ⌥⇥ in a field records it instead of opening the overlay. They work again as soon as the
window loses focus or closes.

**The window and `config.toml`.** The file stays the source of truth. A change in the window
rewrites only the lines it changes, in `[keys]` or `[ui]`, and keeps your comments, your
`groups` and the rest as they are. A missing `[keys]` or `[ui]` section is added. A chord that
contains `"` or `\` is written single-quoted (`'alt-"'`) so that it reads back as typed. If you
edit the file by hand, the window follows the edit.

## Global hotkeys (defaults)

| Keys | Action |
| --- | --- |
| ⌥⇥ | Open the overlay. While it is open, ⌥⇥ steps to the next item and ⌥⇧⇥ to the previous one (see below). |
| ⌥] / ⌥[ | Next / previous item in the frontmost item's group (wraps) |
| ⌥} / ⌥{ | Next / previous group (wraps). Goes to the item you used last in that group. |
| ⌥` | Switch back to the previously active item |
| `group_jump` + 1–9 | Off by default. Switch straight to group N (see [`group_jump`](#configuration)). |

You can change these in Settings → Keys, or in `[keys]`. Hotkeys ignore auto-repeat. Each switch by a global hotkey shows a small HUD (below), unless `switch_popup` is off.

**Replacing ⌘⇥.** Set `overlay = "cmd-tab"` (or record ⌘⇥ in Settings → Keys; it is the one
⌘ system shortcut allowed, and only for the overlay). While Jumplist runs with its hotkeys live,
it turns the system app switcher (⌘⇥ and ⌘⇧⇥) off, the way AltTab does, and Jumplist opens
instead: hold ⌘, tap ⇥ to step, release to switch, like the original. ⌘` is left alone. The
system switcher comes back when you bind another chord, while the Settings window is in front,
when Jumplist quits (or is killed with SIGTERM/SIGINT), and at every launch until the hotkeys
are live again. This uses a private macOS call: if a future macOS removes it, ⌘⇥ keeps showing
the system switcher. If Jumplist crashes, the system switcher stays off until Jumplist starts
again or you log out.

## Switch HUD

After a global hotkey switches window, a small popup fades and scales in like the overlay
(fade only with *Reduce Motion*), stays 0.7 s (then fades) in the
lower part of the screen that holds the focused window (or the mouse's screen with
`overlay_screen = "mouse"`). Set `switch_popup = false` to turn it off. It is a strip of the group
you landed in, on the same frosted material as the overlay (light or dark with the system, opaque
under Reduce Transparency):

- the header is the group's number and name (`1 · API`), or just `OTHER`;
- below it, each window in the group as its app icon, in the group's order, with its jump label
  under it (when `jump_labels` is on);
- the window you landed on is larger, on an accent-tinted tile, and its title (`App — title`)
  shows under the strip;
- a group with more than 9 windows shows the 9 nearest the target, with `+n` at either end for
  the ones left out.

⌥` and landing in `other` use the same strip, for whichever group the target is in. Another
switch restarts it. It never takes focus and ignores the mouse. It is not shown while the overlay
is open. When there is nowhere to go, it shows a one-line message instead:

- `No other window in <group>` for ⌥] / ⌥[;
- `No other group` for ⌥} / ⌥{;
- `No previous window` for ⌥`;
- `No group N` for `group_jump` + N when group N doesn't exist or is hidden;
- `Window closed` when the target went away before Jumplist could switch to it.

## Overlay keys

The overlay opens with the focused item selected (with hold and release, the previous window;
see below). While it is open, it captures every key.
Clicking anywhere outside it, or activating another app, closes it. Esc (or `q`) closes it.

**Stepping with the open chord.** While the overlay is open, ⌥⇥ (or ⇥) steps to the next item
and ⇧⇥ (or ⌥⇧⇥) steps to the previous one. Steps run in flat order across columns and wrap
around. Holding ⌥⇥ to open the overlay does not make it start stepping: the auto-repeats of that
first press are ignored.

**Hold and release** (like ⌘⇥). The overlay opens with the **previous window** selected (the one
⌥\` goes to; the focused one if there is none), and releasing ⌥ switches to the selected item,
exactly as Enter would (so `windowless` applies). So a quick ⌥⇥ tap flips back to the last
window; on a tap released within about 0.1 s the panel never appears. While ⌥ is held, any key
works as usual (⇥, `h`/`l`, counts, `x`, reorders…) and the release still switches; a jump label
or Enter switches at once and Esc closes without switching. Entering a mode — `/` filter, `t`
tag, `R` rename, `?` help — keeps the overlay open: releasing ⌥ then does nothing, and the
overlay stays until Enter or Esc, even after leaving the mode. This uses the ⌘/⌥/⌃ modifiers of
your overlay chord (extra modifiers such as ⇧ can come and go). A chord without one of them,
opening from the menu, or `hold_to_switch = false` opens on the focused window and never
switches on release: tap ⌥⇥, carry on with the keys below, and press Enter.

**Normal mode**

| Keys | Action |
| --- | --- |
| `j` / `k`, ↓ / ↑, ⌃N / ⌃P, ⌃J / ⌃K | Down / up in the column (accepts a count, e.g. `3j`); in the list layout, across sections; in the strip, `j` / `k` the group on the left / right and ↓ / ↑ the next / previous group (⌃N / ⌃P: next / previous item) |
| `h` / `l`, ← / → | Previous / next column (accepts a count); in the list layout, the section's first item; in the strip, previous / next item across groups |
| ⇥ / ⇧⇥, ⌥⇥ / ⌥⇧⇥ | Next / previous item across columns (wraps) |
| `gg` / `G` / `{n}G` | First / last / nth item in the column |
| `0` / `$` | First / last column |
| `g1` … `g9` | Jump to the column of the group with that number (no-op if that group is hidden or does not exist) |
| `go` | Jump to the `other` column |
| Enter | Switch to the selected item and close |
| `a` `s` `d` `f` …, `za` … | Switch to the row with that [jump label](#the-overlay) and close |
| ⇧Enter | Same, and a windowless app is asked to show a window (like a Dock click) |
| Esc, ⌃[, ⌃C, `q` | Close without changing focus (Esc first cancels a pending count or `g`) |
| `/` | Filter mode |
| `t` | Tag mode |
| `x` | Untag (move to `other`) |
| `H` / `L` | Columns: move the item to the previous / next group (hidden groups are skipped, as with `<` / `>`), or to `other` past the last visible one. List: to the start of the previous / next group. Strip: one step left / right, crossing into the neighbouring group |
| `J` / `K` | Columns: move the item down / up within its group (in `other` too). List: one step down / up, crossing into the neighbouring group. Strip: to the start of the group on the left / right |
| `R` | Rename the current group (on a named group's column) |
| `<` / `>` | Move the current group left / right: its column and number change, and hidden groups are skipped |
| `D` | Delete the current group: its items go to `other` and lose their aliases |
| `u` | Undo the last tag / move / group change (up to 50 steps) |
| `?` | Help sheet |

Shift plus a motion key moves the item the way the motion key moves the selection. Crossing
groups, an item moving forward lands at the start of the next group and one moving back at the
end of the previous one; forward past the last group it goes into `other`. `other` starts in
launch order; once you move an item in it, it keeps your order (new windows join at the end).
That order, like group memberships, lasts until Jumplist quits.

`R`, `<`, `>` and `D` do nothing on the `other` column. Reordering and deleting rewrite the
`groups` line in the config. Undo restores the groups, their order, memberships and aliases,
and rewrites the `groups` line to match. It never brings back a window that has since closed,
and the undo history is cleared when the config reloads from disk.

**Mouse.** Click a window to switch to it (like Enter). Drag a row (or an icon in the strip) to
rearrange: a line (between rows) or a bar (between icons) marks where it will land, and dropping
puts it there — in its group, another group, or `other`. Dropping on a group's header or empty
space puts it at that group's end. Esc or dropping outside the overlay cancels; `u` undoes a
drop. Mouse actions work in normal mode only (no dragging while filtering), and touching the
overlay with the mouse keeps it open when you then release a held ⌥. Dragging doesn't scroll
past `n more` and can't create a group (use `t`).

You can keep holding ⌥ after ⌥⇥. The keys still work, so ⌥J acts as `j`. The same goes for ⌘
when the overlay chord has ⌘ (⌘⇥): ⌘L acts as `l`. Otherwise ⌘-chords are ignored.

**Filter mode** (`/`): typing fuzzy-matches app names, subtitles and group names in every column.
The best match is selected.

| Keys | Action |
| --- | --- |
| ↓ / ↑, ⌃N / ⌃P, ⌃J / ⌃K | Next / previous match across all columns |
| ⇥ / ⇧⇥ | Next / previous match (wraps) |
| ← / → | Previous / next column |
| Enter | Switch to the selection |
| ⇧Enter | Same, and a windowless app is asked to show a window |
| ⌃W or ⌥⌫ / ⌃U / ⌃H | Delete the previous word / clear the query / backspace |
| Backspace on an empty query, or Esc | Back to normal mode |

**Tag mode** (`t`): the group field starts with the item's current group, selected, or empty if
it is in `other`. Typing replaces the selected name. The alias field starts with its current
alias.

| Keys | Action |
| --- | --- |
| type | Edit the group name (fuzzy completion, or create a new group) |
| ↓ / ↑, ⌃N / ⌃P | Choose a completion |
| ⌃W or ⌥⌫ / ⌃U / ⌃H | Delete the previous word / clear the field / backspace |
| ⌃D | Delete the highlighted existing group. The prompt stays open. |
| ⇥ / ⇧⇥ (and ⌥⇥ / ⌥⇧⇥) | Switch between the group and alias fields (they do not step through items here) |
| Enter | Apply. Keeping the same group only changes the alias, and the position stays. An empty group name (or `other`) selects **no group (other)** and untags the item, like `x`; ⌃N still lets you pick a group from the list instead. |
| ⇧Enter | Apply the group name exactly as typed, ignoring the highlighted completion |
| Esc | Cancel |

To change only an alias, press `t`, then Tab, edit the alias, and press Enter.

**Rename mode** (`R`): the field starts with the group's name, selected. Typing replaces it, and
the text-field keys above work. Enter renames the group, keeping its members, aliases and
position (the group's last-used item is kept too). An empty name, `other`, or another group's
name (any case) keeps the prompt open. Esc cancels.

## Launch at login

Turn on **Launch at login** in Settings → General. macOS stores this choice, not
`config.toml`, so the file never mentions it. Before you turn it on, copy `build/Jumplist.app` to
`/Applications` and launch it from there. `build/` is deleted and rebuilt on every bundle, so a
login item that points into it breaks.

If macOS wants your approval, the window shows `Needs approval in System Settings` with an
**Open Login Items…** button. The toggle counts as on while approval is pending. Approve Jumplist
there, and the window updates when you come back to it. If macOS refuses the change, the error
shows under the toggle.

## Environment variables

- `JUMPLIST_CONFIG_PATH` uses a different config file. It is meant for testing, so you don't
  touch your real config.
- `JUMPLIST_SNAPSHOT=/path/out.png` works in debug builds only. It renders the overlay with fake
  data to `out.png`, `out-filter.png`, `out-tag.png` and more (including `out-list.png`,
  `out-strip.png` and their `-light` variants; see `Snapshot.swift`), then exits.
- `JUMPLIST_SETTINGS_SNAPSHOT=/path/out.png` works in debug builds only. It renders the Settings
  window to `out.png` (General tab), `out-approval.png` (launch at login awaiting approval, with
  an error, plus the "Couldn't save" line), `out-keys.png` (Keys tab with a conflict error and a
  recording field), `out-keys-group.png` (direct group keys set to ⌃, with its warning) and
  `out-nohold.png` (a ⇧⇥ overlay chord: hold-to-switch disabled), then exits. It writes nothing to your config.
- `JUMPLIST_DUMP_WINDOWS=/path/out.json` works in debug builds only. It writes the windows of
  every regular app (as Jumplist sees them) to a JSON file, then exits.
- `JUMPLIST_FOCUS_TEST=<windowID>` (or `<pid>:0` for a windowless app item) works in debug
  builds only. It focuses that item, prints the frontmost app's focused window, and exits.

## Troubleshooting

- **Hotkeys do nothing.** Open the menu-bar menu and check that Accessibility shows `Granted`. If
  the menu shows `Hotkeys: unavailable — check Accessibility`, the event tap could not be
  created. Jumplist retries every 2 s for about 30 s. After that, remove and re-add Jumplist in
  the Accessibility settings and relaunch it. This usually happens after the signing identity
  changes.
- **"Accessibility: Not granted" when you run the binary from a terminal.** Running
  `build/Jumplist.app/Contents/MacOS/Jumplist` directly makes macOS check Accessibility against
  the terminal app, not Jumplist. Always launch with `open build/Jumplist.app` or
  `scripts/run.sh`.
- **The menu says "Accessibility: Not granted" after you enabled it.** Run
  `tccutil reset Accessibility local.jumplist.Jumplist`, then grant Accessibility to Jumplist
  again and relaunch.
- **The overlay closed while you were typing.** macOS sometimes disables the event tap briefly.
  Jumplist turns it back on and closes the overlay, because keys typed in that window went to the
  frontmost app.
- Logs: `log stream --predicate 'subsystem == "local.jumplist.Jumplist"'`.
