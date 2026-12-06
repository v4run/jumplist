# Jumplist: ⌘⇥ feel for the strip and hold-to-switch

Short design (small change), on top of `feat/jumplist`.

## Why
The user runs `layout = "strip"`. Next to native ⌘⇥ it feels wrong in two ways:
- the icons are small (44 pt);
- switching is confusing: in a horizontal strip `j` moves right and `k` moves left, while `h`/`l`
  jump groups; and releasing ⌥ only switches if ⇥ was pressed again while holding — any other key
  silently disarms it, so sometimes release switches and sometimes the overlay stays.

Goal: the strip looks and behaves like ⌘⇥ while keeping Jumplist's powers (one icon per window,
groups, jump letters, Vim keys). Non-goal: one icon per app. Anti-goal: release ever committing a
tag, filter or rename.

## Approaches
- **Change behaviour in place (chosen).** Strip-specific key axis in `OverlayState`, bigger strip
  metrics, and simpler `HoldToSwitch` semantics. Small, testable in the core.
- A separate "⌘⇥ mode" layout: duplicates the strip; rejected.
- Make release-to-pick a new opt-in setting: keeps the confusing default; rejected (the old
  behaviour stays reachable via `hold_to_switch = false`).

## Design

### 1. Strip keys (strip layout only; columns and list unchanged)
| Key | Does |
|---|---|
| `h` / `l`, ← / → | previous / next window, crossing into the neighbouring group at the edges; counts work (`3l`) |
| `j` / `k`, ↓ / ↑ | next / previous group, landing on its first window |
| `H` / `L` | reorder the selected window left / right within its group (today's `K` / `J`) |
| `J` / `K` | move the selected window to the next / previous group (today's `L` / `H`) |
| `g`, `G`, `0`, `$` | unchanged |

The `?` help shows the strip's keys when the strip is the layout. How the axis is represented
(e.g. replacing `listNavigation: Bool` with a navigation enum) is the builder's call.

### 2. Strip look
- Icons 96 pt (⌘⇥ size); cell, header and divider metrics scale to match; jump-letter chips scaled
  up a little.
- Selection: a neutral grey rounded tile like ⌘⇥ (white ~15% in dark, black ~10% in light) instead
  of the accent tile — *my call; the user did not pick between grey and blue*. Columns/list keep
  the accent.
- Overflow unchanged: a window of icons around the selection with "+n" at the edges; icons never
  shrink to fit.
- The ⌥] switch popup is unchanged.

### 3. Release picks (all layouts, `hold_to_switch = true`)
- Opening with the overlay chord while holding ⌘/⌥/⌃ starts a hold. Releasing the held modifier
  commits the selection exactly like ⏎ — whatever keys were pressed while holding (steps, counts,
  `x`, reorders). No more "arming".
- Entering a mode (`/`, `t`, `R`, `?`) ends the hold: the overlay stays open after release until
  ⏎ or Esc, even if the mode is left with Esc first.
- Esc while holding closes without switching. Jump letters switch on press, as now.
- `hold_to_switch = false`: today's behaviour (overlay stays until ⏎ / Esc).

### 4. Starting selection (with a hold)
- The overlay opens with the **previous window** selected (the `last` / ⌥\` target,
  `toggleTarget(history:columns:)`), so a quick tap flips back like ⌘⇥; each further ⇥ steps on
  from there. Falls back to the focused window when there is no previous one. Window order is
  unchanged — only the starting selection moves.
- Without a hold (`hold_to_switch = false`, or opened another way), it starts on the focused window
  as today.

### 5. No flash on a quick tap
- With a hold, the panel appears only after ~100 ms; a release before then commits without ever
  showing it. Keys pressed meanwhile still apply to the state; entering a mode shows it at once.

## Tests / verification
- Core tests: strip navigation (crossing groups, counts, group jumps, reorder mapping); hold
  semantics (release commits after any normal key, never after a mode was entered, Esc cancels);
  starting selection is the previous window with a hold and falls back without history.
- Snapshots: strip at 96 pt in dark and light, narrow one-column with `key_hints = false`, overflow.
- Manual: quick tap flips back with no flash; hold + `l l` + release; hold + `t` + release keeps
  the prompt; hold + Esc.
