# Jumplist: move keys follow the motion keys; manual order in `other`

Short design (small change), on top of `feat/jumplist` (after the ⌘⇥-feel change).

## Why
In the list and strip, groups and windows lie along one axis, yet moving a window used separate
keys for "within the group" and "to another group" — confusing. And `other` is always sorted by
launch time, so windows there can't be rearranged.

## Rule
Shift + a motion key moves the window the way the lowercase key moves the selection.

| Layout | Motion | Move |
|---|---|---|
| columns (unchanged) | `j`/`k` in column, `h`/`l` between columns | `J`/`K` reorder in group, `H`/`L` previous/next group (appended) |
| list | `j`/`k` flat across sections, `h`/`l` section start | `J`/`K` one step along the flat order, crossing into the neighbouring group at an edge; `H`/`L` to the start of the previous/next group |
| strip | `h`/`l` flat across groups, `j`/`k` group start | `H`/`L` one step, crossing at an edge; `J`/`K` to the start of the next/previous group |

Crossing: moving forward off a group's end lands at the start of the next shown group; moving
back off a group's start lands at the end of the previous one. Forward past the last named group
goes into `other` (at its start); back from the start of the first group does nothing. Groups are
the shown (non-empty) columns, as for `h`/`l`. The selection follows the moved window.

## `other` gets a manual order
- `GroupStore` keeps an `otherOrder`. Untouched, `other` sorts by launch time as now.
- Reordering in `other` (`J`/`K` in columns, the step keys in list/strip) adopts the displayed
  order and moves the window in it. Windows not in the order (new ones, untagged with `x`) follow,
  by launch time — so new windows appear at the end.
- A window moved into `other` lands at the edge it entered from (start when moving forward).
- In memory only, like group memberships; pruned with closed windows; undoable like other moves.

## Not changing
`<`/`>`, the switch popup, columns-layout keys.

## Tests
GroupStore: reorder in `other`, crossing forward/back between groups and into/out of `other`,
landing at the start, new windows after the manual order, prune. OverlayState: per-layout mapping
of `H`/`J`/`K`/`L` to effects. README key table gains list/strip rows.
