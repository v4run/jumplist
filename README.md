# Jumplist

Jumplist is a menu-bar app switcher for macOS. Every window is an **item**, so three Chrome
windows are three items. Items go into a named **group** or into `other`. Global hotkeys move
between items in a group and between groups. A column overlay with vim-style keys lets you
pick, filter and tag items. Windows on every Space are listed, including full-screen windows,
and switching to one moves you to its Space. An app with no windows shows as one windowless item.

Each overlay row is one line: the app name, then ` · ` and the window title, truncated at the
tail. A column with more rows than fit (the panel is at most 80% of the screen height) scrolls
to keep the selection visible.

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
are listed under `Config: N warnings` in the menu.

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
```

- `groups` must come before `[keys]`. It can span several lines (`groups = [` … `]`, with
  comments and a trailing comma). Strings can be `"double"` or `'single'` quoted.
- A chord is modifiers (`cmd`, `alt`/`opt`, `ctrl`, `shift`) plus a key, joined with `-`. Keys
  use US-ANSI positions. Shifted symbols imply Shift, so `alt-}` is ⌥⇧].
- **Groups exist only while they hold a window.** When a group's last window leaves (`x`,
  `H`/`L`, closing the window, quitting the app), the group is deleted and removed from
  `groups`. Names you add to `groups` by hand are deleted on the next load unless a window is
  already in them, so create groups with `t` instead.
- Creating or deleting a group rewrites the `groups` line, and everything else in the
  file is kept. A multi-line array becomes one line. If the file's `groups` value cannot be
  rewritten safely (for example, a missing `]`), the file is left alone and the new group exists
  only until the next reload.
- Membership is per window and held only in memory. Tags die with the window: closing a window
  (or quitting its app, or restarting Jumplist) drops its group and alias. Only the group names
  are saved. A windowless app item that you tagged carries over: when the app opens its first
  window, that window inherits the tag.

## Global hotkeys (defaults)

| Keys | Action |
| --- | --- |
| ⌥⇥ | Open the overlay. Press it again while the overlay is open to close it. |
| ⌥] / ⌥[ | Next / previous item in the frontmost item's group (wraps) |
| ⌥} / ⌥{ | Next / previous group (wraps). Goes to the item you used last in that group. |
| ⌥` | Switch back to the previously active item |

Hotkeys ignore auto-repeat.

## Overlay keys

The overlay opens with the frontmost item selected. While it is open, it captures every key.
Clicking anywhere outside it, or activating another app, closes it.

**Normal mode**

| Keys | Action |
| --- | --- |
| `j` / `k`, ↓ / ↑, ⌃N / ⌃P | Down / up in the column (accepts a count, e.g. `3j`) |
| `h` / `l`, ← / → | Previous / next column (accepts a count) |
| `gg` / `G` | First / last item in the column |
| `0` / `$` | First / last column |
| `g1` … `g9` | Jump to column N |
| Enter | Switch to the selected item and close |
| Esc | Close without changing focus |
| `/` | Filter mode |
| `t` | Tag mode |
| `x` | Untag (move to `other`) |
| `H` / `L` | Move the item to the previous / next group, or to `other` past the last one |
| `J` / `K` | Move the item down / up within its group |

You can keep holding ⌥ after ⌥⇥. The keys still work, so ⌥J acts as `j`.

**Filter mode** (`/`): typing fuzzy-matches app names, subtitles and group names in every column.
The best match is selected.

| Keys | Action |
| --- | --- |
| ↓ / ↑, ⌃N / ⌃P | Next / previous match across all columns |
| ← / → | Previous / next column |
| Enter | Switch to the selection |
| ⌃W or ⌥⌫ / ⌃U / ⌃H | Delete the previous word / clear the query / backspace |
| Backspace on an empty query, or Esc | Back to normal mode |

**Tag mode** (`t`): the group field starts with the item's current group, or empty if it is
in `other`. The alias field starts with its current alias.

| Keys | Action |
| --- | --- |
| type | Edit the group name (fuzzy completion, or create a new group) |
| ↓ / ↑, ⌃N / ⌃P | Choose a completion |
| ⌃W or ⌥⌫ / ⌃U / ⌃H | Delete the previous word / clear the field / backspace |
| Tab | Switch between the group and alias fields |
| Enter | Apply. Keeping the same group only changes the alias, and the position stays. An empty group name (or `other`) selects **no group (other)** and untags the item, like `x`; ⌃N still lets you pick a group from the list instead. |
| Esc | Cancel |

To change only an alias, press `t`, then Tab, edit the alias, and press Enter.

## Launch at Login

Toggle **Launch at Login** in the menu. Before you do, copy `build/Jumplist.app` to
`/Applications` and launch it from there. `build/` is deleted and rebuilt on every bundle, so a
login item that points into it breaks.

## Environment variables

- `JUMPLIST_CONFIG_PATH` uses a different config file. It is meant for testing, so you don't
  touch your real config.
- `JUMPLIST_SNAPSHOT=/path/out.png` works in debug builds only. It renders the overlay with fake
  data to `out.png`, `out-filter.png` and `out-tag.png`, then exits.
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
