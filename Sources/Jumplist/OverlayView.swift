import AppKit
import JumplistCore
import SwiftUI

/// Observable wrapper the persistent hosting view renders from.
@MainActor
@Observable
final class OverlayModel {
  var state: OverlayState
  /// Needed for `tagOptions`; `OverlayState` keeps its own copy internal.
  var groupNames: [String]
  /// Rows drawn per shown column (by name); a column missing here shows all its rows.
  var rowWindows: [String: RowWindow] = [:]
  /// The focused window's key: its row gets a focus bar.
  var focusedKey: WindowKey?
  /// Width of one column (`clamp(available / columns, 180, 280)`).
  var columnWidth: CGFloat = OverlayMetrics.maxColumnWidth
  /// When the columns don't all fit in 90% of the screen width: the indices shown (the rest are
  /// summarised as "n more" at the edges).
  var columnWindow: Range<Int>?
  /// `[ui] layout`: columns (one per group), one sectioned list, or a strip of icon clusters.
  var layout: OverlayLayout = .columns
  /// List layout: its width, and the entries shown when they don't all fit the height cap.
  var listWidth: CGFloat = LayoutMetrics.listWidth
  var listWindow: SliceWindow?
  /// Strip layout: the icons shown when they don't all fit 90% of the screen width.
  var stripWindow: SliceWindow?
  /// Strip layout: the icon size, shrunk from ⌘⇥'s 96 pt so the row fits the screen.
  var stripIcon: CGFloat = LayoutMetrics.stripMaxIcon
  /// The panel's corner radius (the strip's follows its icon size).
  var cornerRadius: CGFloat = OverlayMetrics.cornerRadius
  /// `[ui] key_hints`: false hides the bottom hint line in every mode and the first-run banner.
  var showHints = true
  /// `[ui] single_group_name = false` with one group shown: no group header.
  var hideGroupHeaders = false
  /// `[ui] mode_badge`: false hides the NORMAL badge.
  var showModeBadge = true
  /// A mouse drag in progress (see `OverlayHostingView`).
  var drag: OverlayDrag?
  /// Item and group frames for the mouse tracking (not observed).
  @ObservationIgnored let frames = FrameStore()
  /// Reduce Transparency: an opaque window background replaces the material.
  var reduceTransparency = false
  #if DEBUG
    /// Snapshots force the Reduce Transparency look without touching system settings.
    var forceReduceTransparency = false
  #endif

  init(state: OverlayState, groupNames: [String]) {
    self.state = state
    self.groupNames = groupNames
  }
}

/// App icons cached per PID (an `NSRunningApplication` lookup per row per render is wasteful).
@MainActor
enum AppIcons {
  private static var cache: [Int32: NSImage] = [:]
  private static let fallback = NSWorkspace.shared.icon(for: .application)

  static func icon(for pid: Int32) -> NSImage {
    if let hit = cache[pid] { return hit }
    let image = NSRunningApplication(processIdentifier: pid)?.icon ?? fallback
    cache[pid] = image
    return image
  }

  /// Drops icons for PIDs no longer shown (PIDs can be reused by unrelated processes).
  static func prune(keeping pids: Set<Int32>) {
    cache = cache.filter { pids.contains($0.key) }
  }
}

enum OverlayMetrics {
  static let minColumnWidth: CGFloat = 180
  static let maxColumnWidth: CGFloat = 280
  static let columnSpacing: CGFloat = 8
  static let panelPadding: CGFloat = 12
  static let rowHeight: CGFloat = 32
  static let rowSpacing: CGFloat = 2
  static let iconSize: CGFloat = 22
  static let cornerRadius: CGFloat = 22
  /// A "n more ▾" line inside a column.
  static let moreHeight: CGFloat = 18
  /// Jump-label chip width (fits two letters, so icons line up).
  static let chipWidth: CGFloat = 22

  /// Height of `rows` rows in a column list.
  static func listHeight(rows: Int) -> CGFloat {
    rows <= 0 ? 0 : CGFloat(rows) * (rowHeight + rowSpacing) - rowSpacing
  }
}

/// Selection and marks use the system accent colour.
private let accent = Color.accentColor

/// Mockup A: one column per visible group, a mode line at the bottom.
struct OverlayView: View {
  let model: OverlayModel

  var body: some View {
    let state = model.state
    let columns = state.visibleColumns
    VStack(alignment: .leading, spacing: 10) {
      if case .help = state.mode {
        HelpSheet(jumpLabels: state.jumpLabels, layout: state.layout)
      } else {
        if model.showHints, showFirstRunHint(columns, state.mode) {
          HStack(spacing: 6) {
            Image(systemName: "lightbulb").foregroundStyle(Color.accentText)
            Text("Press ") + Text("t").fontWeight(.bold).foregroundColor(.primary)
              + Text(" to tag this window into a group")
          }
          .font(.system(size: 12))
          .foregroundStyle(.secondary)
          .padding(.horizontal, 10)
          .padding(.vertical, 6)
          .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(accent.opacity(0.18)))
        }
        if columns.isEmpty {
          Text(emptyText(state.mode))
            .font(.system(size: 13))
            .foregroundStyle(.secondary)
            .frame(width: model.columnWidth, height: OverlayMetrics.rowHeight)
        } else if model.layout == .list {
          ListLayout(model: model)
        } else if model.layout == .strip {
          StripLayout(model: model)
        } else if let window = model.columnWindow?.clamped(to: columns.indices), !window.isEmpty {
          VStack(alignment: .leading, spacing: 4) {
            HStack {
              moreLabel(window.lowerBound, leading: true)
              Spacer(minLength: 0)
              moreLabel(columns.count - window.upperBound, leading: false)
            }
            columnStack(columns, state, window: window)
          }
        } else {
          columnStack(columns, state, window: columns.indices)
        }
      }
      if ModeLine.hasContent(state, showHints: model.showHints, showBadge: model.showModeBadge) {
        ModeLine(state: state, groupNames: model.groupNames, showHints: model.showHints, showBadge: model.showModeBadge)
          // Lined up with the strip's icons, which sit further in than the other layouts' content.
          .padding(.horizontal, model.layout == .strip ? LayoutMetrics.stripExtraInset : 0)
          .padding(.bottom, model.layout == .strip ? LayoutMetrics.stripExtraInset : 0)
      }
    }
    .padding(OverlayMetrics.panelPadding)
    .panelChrome(cornerRadius: model.cornerRadius, reduceTransparency: model.reduceTransparency)
    .fixedSize()
    .overlay(alignment: .topLeading) {
      if let drag = model.drag, let item = columns.lazy.flatMap(\.items).first(where: { $0.key == drag.key }) {
        DragGhost(item: item).position(drag.point)
      }
    }
    .coordinateSpace(.named(overlaySpace))
    .environment(\.frameStore, model.frames)
  }

  /// Columns `window` (absolute indices), so `isCurrent` compares against `state.col`.
  private func columnStack(_ columns: [Column], _ state: OverlayState, window: Range<Int>) -> some View {
    let chips = showsChips(state)
    return HStack(alignment: .top, spacing: OverlayMetrics.columnSpacing) {
      ForEach(Array(window), id: \.self) { index in
        let column = columns[index]
        ColumnView(
          column: column, isCurrent: index == state.col,
          selectedRow: index == state.col ? state.row : nil, focusedKey: model.focusedKey,
          width: model.columnWidth,
          rows: model.rowWindows[column.name] ?? .all(column.items.count), showLabels: chips,
          showHeader: !model.hideGroupHeaders, drag: model.drag
        )
        .reportsGroupFrame(column)
      }
    }
  }

  /// `◂ 2 more` / `3 more ▸` above the columns when some are off to that side.
  @ViewBuilder
  private func moreLabel(_ n: Int, leading: Bool) -> some View {
    if n > 0 {
      Text(leading ? "◂ \(n) more" : "\(n) more ▸")
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 8)
        .padding(.vertical, 2)
        .background(Capsule().fill(Color.primary.opacity(0.08)))
    }
  }

  /// First run: nothing is grouped yet (a filter can hide groups, so not while filtering).
  private func showFirstRunHint(_ columns: [Column], _ mode: OverlayMode) -> Bool {
    if case .filter = mode { return false }
    return !columns.isEmpty && !columns.contains { !$0.isOther }
  }

  private func emptyText(_ mode: OverlayMode) -> String {
    if case .filter = mode { return "No matches" }
    return "No apps running"
  }
}

private struct ColumnView: View {
  let column: Column
  let isCurrent: Bool
  let selectedRow: Int?
  let focusedKey: WindowKey?
  let width: CGFloat
  /// The rows drawn (the panel moves it to keep the selection inside).
  let rows: RowWindow
  let showLabels: Bool
  let showHeader: Bool
  let drag: OverlayDrag?

  var body: some View {
    let selectedKey = selectedRow.flatMap { column.items.indices.contains($0) ? column.items[$0].key : nil }
    let range = rows.range.clamped(to: column.items.indices)
    VStack(alignment: .leading, spacing: 2) {
      if showHeader { header }
      VStack(alignment: .leading, spacing: OverlayMetrics.rowSpacing) {
        if rows.hiddenAbove > 0 { more("▴ \(rows.hiddenAbove) more") }
        let shown = column.items[range].map(\.key)
        ForEach(column.items[range], id: \.key) { item in
          RowView(
            item: item, isSelected: item.key == selectedKey, isFocused: item.key == focusedKey,
            showLabel: showLabels)
          .reportsFrame(of: item.key)
          .dragDecoration(item, in: column, shown: shown, drag: drag, axis: .vertical)
        }
        if rows.hiddenBelow > 0 { more("\(rows.hiddenBelow) more ▾") }
      }
    }
    .padding(6)
    .frame(width: width, alignment: .topLeading)
    .background(
      RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.04))
    )
    .overlay(
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .strokeBorder(isCurrent ? accent.opacity(0.8) : Color.clear, lineWidth: 1.5)
    )
  }

  /// `3  WEB ··· · 4`: number, name, count on the right, all secondary; `other` has no number.
  private var header: some View {
    HStack(spacing: 6) {
      if let n = column.number {
        Text("\(n)")
          .font(.system(size: 10, weight: .semibold, design: .monospaced))
          .foregroundStyle(.tertiary)
      }
      Text(column.name.uppercased())
        .font(.system(size: 10, weight: .semibold))
        .tracking(0.8)
        .foregroundStyle(isCurrent && !column.isOther ? AnyShapeStyle(Color.accentText) : AnyShapeStyle(.secondary))
        .lineLimit(1)
      Spacer(minLength: 4)
      Text("· \(column.items.count)")
        .font(.system(size: 10, weight: .medium, design: .monospaced))
        .foregroundStyle(.tertiary)
    }
    .padding(.horizontal, 8)
    .padding(.bottom, 4)
  }

  /// `12 more ▾` / `▴ 3 more`: rows of a long column that are out of view.
  private func more(_ text: String) -> some View {
    Text(text)
      .font(.system(size: 11))
      .foregroundStyle(.secondary)
      .frame(maxWidth: .infinity)
      .frame(height: OverlayMetrics.moreHeight)
  }
}

/// One window row (columns and list layouts).
struct RowView: View {
  let item: Item
  let isSelected: Bool
  let isFocused: Bool
  let showLabel: Bool

  var body: some View {
    HStack(spacing: 8) {
      if showLabel { chip }
      Image(nsImage: AppIcons.icon(for: item.pid))
        .resizable()
        .interpolation(.high)
        .frame(width: OverlayMetrics.iconSize, height: OverlayMetrics.iconSize)
      line
        .font(.system(size: 13))
        .lineLimit(1)
        .truncationMode(.tail)
        .layoutPriority(-1)
      ForEach(flagGlyphs(item), id: \.self) { name in
        Image(systemName: name)
          .font(.system(size: 10, weight: .medium))
          .foregroundStyle(isSelected ? AnyShapeStyle(Color.white.opacity(0.85)) : AnyShapeStyle(.secondary))
      }
      Spacer(minLength: 0)
    }
    .opacity(item.flags.isEmpty ? 1 : 0.6)
    .padding(.horizontal, 8)
    .frame(height: OverlayMetrics.rowHeight)
    .background(
      RoundedRectangle(cornerRadius: 7, style: .continuous)
        .fill(isSelected ? accent : Color.clear)
    )
    .overlay(alignment: .leading) {
      if isFocused {
        RoundedRectangle(cornerRadius: 1.5)
          .fill(isSelected ? Color.white : accent)
          .frame(width: 3, height: OverlayMetrics.rowHeight - 10)
      }
    }
  }

  /// The jump label: accent letters on a faint accent chip; white on the selected row. A row
  /// without a label (they ran out) keeps the space so icons line up.
  private var chip: some View {
    Text(item.label ?? "")
      .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
      .foregroundStyle(isSelected ? Color.white : Color.accentText)
      .frame(width: OverlayMetrics.chipWidth, height: 16)
      .background(
        RoundedRectangle(cornerRadius: 4, style: .continuous)
          .fill(item.label == nil ? Color.clear : (isSelected ? Color.white.opacity(0.25) : accent.opacity(0.18)))
      )
  }

  /// `App · subtitle`, the subtitle in secondary colour.
  private var line: Text {
    let name = Text(item.title).fontWeight(.medium)
      .foregroundStyle(isSelected ? AnyShapeStyle(Color.white) : AnyShapeStyle(.primary))
    guard let subtitle = item.subtitle, !subtitle.isEmpty else { return name }
    let rest = Text(" · " + subtitle)
      .foregroundStyle(isSelected ? AnyShapeStyle(Color.white.opacity(0.8)) : AnyShapeStyle(.secondary))
    return Text("\(name)\(rest)")
  }
}

/// SF Symbols for an item's flags: minimized, hidden, windowless, unresolved.
func flagGlyphs(_ item: Item) -> [String] {
  var out: [String] = []
  if item.flags.contains(.minimized) { out.append("minus.circle") }
  if item.flags.contains(.hidden) { out.append("eye.slash") }
  if item.flags.contains(.windowless) { out.append("macwindow.badge.plus") }
  if item.flags.contains(.unresolved) { out.append("questionmark.circle") }
  return out
}

struct ModeLine: View {
  let state: OverlayState
  let groupNames: [String]
  let showHints: Bool
  let showBadge: Bool

  /// Normal mode with no badge, hints, count or label prefix: the line is dropped (no empty gap).
  static func hasContent(_ state: OverlayState, showHints: Bool, showBadge: Bool) -> Bool {
    guard case .normal = state.mode else { return true }
    return showBadge || showHints || state.pendingCount != nil || state.labelPrefix != nil
  }

  var body: some View {
    switch state.mode {
    case .normal:
      HStack(spacing: 6) {
        if showBadge { modeBadge("NORMAL") }
        if let n = state.pendingCount {
          Text("\(n)").font(.system(size: 11, weight: .semibold, design: .monospaced))
            .foregroundStyle(Color.accentText)
        }
        if let prefix = state.labelPrefix {
          Text(String(prefix)).font(.system(size: 11, weight: .semibold, design: .monospaced))
            .foregroundStyle(Color.accentText)
        }
        if showHints {
          hintText(
            (state.selectedKey.map { $0.windowID == nil } ?? false ? "⇧⏎ open window · " : "")
              + (state.jumpLabels ? "a–p jump · " : "")
              + "⏎ switch · esc close · / filter · t tag · x untag · " + (state.layout == .list ? "J K" : "H L") + " move · ? help")
        }
      }
    case .filter(let query):
      HStack(spacing: 6) {
        modeBadge("FILTER")
        Text("/" + query + "▏")
          .font(.system(size: 12, design: .monospaced))
          .foregroundStyle(.primary)
        Spacer(minLength: 12)
        if showHints { hintText("↑ ↓ ⇥ item · ← → group · ⏎ switch · esc back") }
      }
    case .tag(let prompt):
      TagLine(state: state, prompt: prompt, groupNames: groupNames, showHints: showHints)
    case .help:
      HStack(spacing: 6) {
        modeBadge("HELP")
        if showHints { hintText("? q or esc close help") }
      }
    case .rename(let prompt):
      HStack(spacing: 8) {
        modeBadge("RENAME")
        Text(prompt.group).font(.system(size: 12, weight: .medium)).foregroundStyle(.primary)
        promptField("group", prompt.input, active: true, selected: prompt.selected)
        Spacer(minLength: 12)
        if showHints { hintText("⏎ rename · esc cancel") }
      }
    }
  }
}

private struct TagLine: View {
  let state: OverlayState
  let prompt: TagPrompt
  let groupNames: [String]
  let showHints: Bool

  var body: some View {
    let options = tagOptions(for: prompt, groupNames: groupNames)
    let highlighted = options.isEmpty ? nil : min(max(prompt.highlighted, 0), options.count - 1)
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 8) {
        modeBadge("TAG")
        if let title = appTitle() {
          Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(.primary)
            .lineLimit(1).fixedSize()
        }
        promptField(
          "group", prompt.groupInput, active: !prompt.editingAlias,
          selected: prompt.groupSelected && !prompt.editingAlias)
        promptField("alias", prompt.aliasInput, active: prompt.editingAlias, selected: false)
      }
      if options.isEmpty {
        hintText(groupNames.isEmpty ? "type a new group name" : "no matching group")
      } else {
        VStack(alignment: .leading, spacing: 1) {
          ForEach(Array(options.enumerated()), id: \.offset) { i, option in
            Text(label(option))
              .font(.system(size: 12))
              .foregroundStyle(i == highlighted ? AnyShapeStyle(Color.white) : AnyShapeStyle(.primary))
              .padding(.horizontal, 8)
              .padding(.vertical, 3)
              .frame(width: 240, alignment: .leading)
              .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                  .fill(i == highlighted ? accent : Color.clear))
          }
        }
      }
      if showHints {
        hintText("⇥ group/alias · ↑ ↓ choose · ⌃D delete group · ⏎ apply · ⇧⏎ as typed · esc cancel")
      }
    }
  }

  private func appTitle() -> String? {
    state.visibleColumns.lazy.flatMap(\.items).first { $0.key == prompt.key }?.title
  }

  private func label(_ option: TagOption) -> String {
    switch option {
    case .untag: return "no group (other)"
    case .existing(let name): return name
    case .create(let name): return "create “\(name)”"
    }
  }
}

/// A labelled text field; `selected` draws the value with a selection background (a prefill
/// the next keystroke replaces).
private func promptField(_ name: String, _ value: String, active: Bool, selected: Bool) -> some View {
  HStack(spacing: 4) {
    // Never squeezed: next to the min-width value it would otherwise wrap letter by letter.
    Text(name).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary).fixedSize()
    HStack(spacing: 0) {
      Text(value)
        .font(.system(size: 12, design: .monospaced))
        .foregroundStyle(selected && !value.isEmpty ? AnyShapeStyle(Color.white) : AnyShapeStyle(.primary))
        .padding(.horizontal, selected ? 2 : 0)
        .background(
          RoundedRectangle(cornerRadius: 3).fill(selected && !value.isEmpty ? accent : Color.clear))
      if active && !selected {
        Text("▏").font(.system(size: 12, design: .monospaced)).foregroundStyle(.primary)
      }
    }
    .frame(minWidth: 70, alignment: .leading)
  }
  .padding(.horizontal, 6)
  .padding(.vertical, 3)
  .background(
    RoundedRectangle(cornerRadius: 5, style: .continuous)
      .fill(Color.primary.opacity(active ? 0.10 : 0.05))
  )
  .overlay(
    RoundedRectangle(cornerRadius: 5, style: .continuous)
      .strokeBorder(active ? accent.opacity(0.8) : Color.clear, lineWidth: 1)
  )
}

/// Every overlay key, in two columns: Navigate + Act, Groups + Text fields.
private struct HelpSheet: View {
  typealias Entry = (keys: String, text: String)
  let jumpLabels: Bool
  let layout: OverlayLayout

  /// The strip lays groups side by side, so its axes are swapped.
  var navigate: [Entry] {
    let axes: [Entry] = layout == .strip
      ? [("h l  ← →", "previous / next item, across groups"), ("j k", "group on the left / right"), ("↓ ↑", "next / previous group")]
      : [("h l  ← →", "previous / next group"), ("j k  ↓ ↑", "next / previous item")]
    return axes + Self.navigateRest
  }
  static let navigateRest: [Entry] = [
    ("⌃N ⌃P  ⌃J ⌃K", "next / previous item"),
    ("3j  2l", "a count repeats a move"),
    ("gg  G  {n}G", "first / last / nth item"),
    ("0  $", "first / last group"),
    ("g{n}  go", "group n / other"),
    ("⇥  ⇧⇥  ⌥⇥  ⌥⇧⇥", "next / previous item, across groups"),
  ]
  static let act: [Entry] = [
    ("⏎", "switch to the window"),
    ("a s d f …", "jump to a window (z y b: two-key labels)"),
    ("⇧⏎", "switch, and open a window if the app has none"),
    ("esc  ⌃[  ⌃C  q", "close (esc first cancels a count or label prefix)"),
    ("/", "filter"),
    ("?", "this help"),
  ]
  var groups: [Entry] {
    // Shift + a motion key moves the window the way the motion key moves the selection.
    let moves: [Entry]
    switch layout {
    case .columns:
      moves = [("H  L", "move window to previous / next group"), ("J  K", "move window down / up in its group")]
    case .list:
      moves = [("J  K", "move window down / up, across groups"), ("H  L", "move window to previous / next group's start")]
    case .strip:
      moves = [("H  L", "move window left / right, across groups"), ("J  K", "move window to the left / right group's start")]
    }
    return [("t", "tag into a group (with alias)"), ("x", "untag (back to other)")] + moves + Self.groupsRest
  }
  static let groupsRest: [Entry] = [
    ("R", "rename the group"),
    ("<  >", "move the group left / right"),
    ("D", "delete the group"),
    ("u", "undo"),
  ]
  static let text: [Entry] = [
    ("↓ ↑  ⌃N ⌃P  ⌃J ⌃K", "next / previous match"),
    ("← →  ⇥ ⇧⇥", "filter: group / item"),
    ("⇥  ⇧⇥", "tag: switch group / alias field"),
    ("⌃D", "tag: delete highlighted group"),
    ("⌃W  ⌥⌫", "delete word"),
    ("⌃H  ⌫", "delete character"),
    ("⌃U", "clear the field"),
    ("⏎", "apply (filter: switch; ⇧⏎ also opens a window)"),
    ("⇧⏎", "tag: use the name as typed"),
    ("esc", "cancel"),
  ]

  var body: some View {
    HStack(alignment: .top, spacing: 28) {
      VStack(alignment: .leading, spacing: 14) {
        section("Navigate", navigate)
        section("Act", jumpLabels ? Self.act : Self.act.filter { !$0.keys.hasPrefix("a s d f") })
      }
      VStack(alignment: .leading, spacing: 14) {
        section("Groups", groups)
        section("Text fields", Self.text)
      }
    }
    .padding(10)
    .fixedSize()
  }

  private func section(_ title: String, _ entries: [Entry]) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(title.uppercased())
        .font(.system(size: 10, weight: .semibold))
        .tracking(0.8)
        .foregroundStyle(Color.accentText)
        .padding(.bottom, 2)
      ForEach(Array(entries.enumerated()), id: \.offset) { _, e in
        HStack(alignment: .firstTextBaseline, spacing: 10) {
          Text(e.keys)
            .font(.system(size: 13, weight: .medium, design: .monospaced))
            .foregroundStyle(.primary)
            .frame(width: 190, alignment: .leading)
          Text(e.text)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
        }
      }
    }
  }
}

private func modeBadge(_ text: String) -> some View {
  Text(text)
    .font(.system(size: 10, weight: .bold))
    .tracking(0.6)
    .foregroundStyle(Color.white)
    .padding(.horizontal, 6)
    .padding(.vertical, 2)
    .background(RoundedRectangle(cornerRadius: 4).fill(accent))
}

private func hintText(_ text: String) -> some View {
  Text(text)
    .font(.system(size: 11))
    .foregroundStyle(.secondary)
}
