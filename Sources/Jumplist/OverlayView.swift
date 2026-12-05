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
  /// Tallest a column's row list may be before it scrolls.
  var maxListHeight: CGFloat
  /// The focused window's key: its row gets a focus bar.
  var focusedKey: WindowKey?
  /// Width of one column (`clamp(available / columns, 180, 280)`).
  var columnWidth: CGFloat = OverlayMetrics.maxColumnWidth
  /// When the columns don't all fit in 90% of the screen width: the indices shown (the rest are
  /// summarised as "n more" at the edges).
  var columnWindow: Range<Int>?
  /// `[ui] key_hints`: false hides the bottom hint line in every mode and the first-run banner.
  var showHints = true

  init(state: OverlayState, groupNames: [String], maxListHeight: CGFloat = 520) {
    self.state = state
    self.groupNames = groupNames
    self.maxListHeight = maxListHeight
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
}

/// Mockup A's fixed selection blue (independent of the system accent colour).
private let accent = Color(red: 0x2F / 255, green: 0x5F / 255, blue: 0xB3 / 255)
/// Lighter blue for marks drawn on the dark background (focus bar, current header).
private let accentLight = Color(red: 0x6E / 255, green: 0x9B / 255, blue: 0xEA / 255)
private let muted = Color.white.opacity(0.45)

/// Mockup A: one column per visible group, a mode line at the bottom.
struct OverlayView: View {
  let model: OverlayModel

  var body: some View {
    let state = model.state
    let columns = state.visibleColumns
    VStack(alignment: .leading, spacing: 10) {
      if case .help = state.mode {
        HelpSheet()
      } else {
        if model.showHints, showFirstRunHint(columns, state.mode) {
          HStack(spacing: 6) {
            Image(systemName: "lightbulb").foregroundStyle(accentLight)
            Text("Press ") + Text("t").fontWeight(.bold).foregroundColor(.white)
              + Text(" to tag this window into a group")
          }
          .font(.system(size: 12))
          .foregroundStyle(Color.white.opacity(0.75))
          .padding(.horizontal, 10)
          .padding(.vertical, 6)
          .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(accent.opacity(0.25)))
        }
        if columns.isEmpty {
          Text(emptyText(state.mode))
            .font(.system(size: 13))
            .foregroundStyle(.secondary)
            .frame(width: model.columnWidth, height: OverlayMetrics.rowHeight)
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
      ModeLine(state: state, groupNames: model.groupNames, showHints: model.showHints)
    }
    .padding(OverlayMetrics.panelPadding)
    .background(
      RoundedRectangle(cornerRadius: 14, style: .continuous)
        .fill(Color(white: 0.11).opacity(0.97))
    )
    .overlay(
      RoundedRectangle(cornerRadius: 14, style: .continuous)
        .strokeBorder(Color.white.opacity(0.1), lineWidth: 1)
    )
    .environment(\.colorScheme, .dark)
    .fixedSize()
  }

  /// Columns `window` (absolute indices), so `isCurrent` compares against `state.col`.
  private func columnStack(_ columns: [Column], _ state: OverlayState, window: Range<Int>) -> some View {
    HStack(alignment: .top, spacing: OverlayMetrics.columnSpacing) {
      ForEach(Array(window), id: \.self) { index in
        ColumnView(
          column: columns[index], isCurrent: index == state.col,
          selectedRow: index == state.col ? state.row : nil, focusedKey: model.focusedKey,
          width: model.columnWidth, maxListHeight: model.maxListHeight
        )
      }
    }
  }

  /// `◂ 2 more` / `3 more ▸` above the columns when some are off to that side.
  @ViewBuilder
  private func moreLabel(_ n: Int, leading: Bool) -> some View {
    if n > 0 {
      Text(leading ? "◂ \(n) more" : "\(n) more ▸")
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(Color.white.opacity(0.75))
        .padding(.horizontal, 8)
        .padding(.vertical, 2)
        .background(Capsule().fill(Color.white.opacity(0.08)))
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
  let maxListHeight: CGFloat

  var body: some View {
    let selectedKey = selectedRow.flatMap { column.items.indices.contains($0) ? column.items[$0].key : nil }
    let naturalHeight =
      CGFloat(column.items.count) * (OverlayMetrics.rowHeight + OverlayMetrics.rowSpacing)
      - OverlayMetrics.rowSpacing
    VStack(alignment: .leading, spacing: 2) {
      header
      ScrollViewReader { proxy in
        ScrollView(.vertical, showsIndicators: false) {
          VStack(alignment: .leading, spacing: OverlayMetrics.rowSpacing) {
            ForEach(column.items, id: \.key) { item in
              RowView(item: item, isSelected: item.key == selectedKey, isFocused: item.key == focusedKey)
                .id(item.key)
            }
          }
        }
        .frame(height: min(naturalHeight, maxListHeight))
        .onAppear { reveal(selectedKey, proxy) }
        .onChange(of: selectedKey) { _, key in reveal(key, proxy) }
        .onChange(of: column.items.count) { _, _ in reveal(selectedKey, proxy) }
      }
    }
    .padding(6)
    .frame(width: width, alignment: .topLeading)
    .background(
      RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.04))
    )
    .overlay(
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .strokeBorder(isCurrent ? accentLight.opacity(0.8) : Color.clear, lineWidth: 1.5)
    )
  }

  /// `3  WEB ··· · 4`: muted number, name, count on the right; `other` muted with no number.
  private var header: some View {
    HStack(spacing: 6) {
      if let n = column.number {
        Text("\(n)")
          .font(.system(size: 10, weight: .semibold, design: .monospaced))
          .foregroundStyle(muted)
      }
      Text(column.name.uppercased())
        .font(.system(size: 10, weight: .semibold))
        .tracking(0.8)
        .foregroundStyle(column.isOther ? muted : (isCurrent ? accentLight : Color.white.opacity(0.85)))
        .lineLimit(1)
      Spacer(minLength: 4)
      Text("· \(column.items.count)")
        .font(.system(size: 10, weight: .medium, design: .monospaced))
        .foregroundStyle(muted)
    }
    .padding(.horizontal, 8)
    .padding(.bottom, 4)
  }

  /// Minimal scroll (no animation) that keeps the selected row visible.
  private func reveal(_ key: WindowKey?, _ proxy: ScrollViewProxy) {
    guard let key else { return }
    proxy.scrollTo(key, anchor: nil)
  }
}

private struct RowView: View {
  let item: Item
  let isSelected: Bool
  let isFocused: Bool

  var body: some View {
    HStack(spacing: 8) {
      Image(nsImage: AppIcons.icon(for: item.pid))
        .resizable()
        .interpolation(.high)
        .frame(width: OverlayMetrics.iconSize, height: OverlayMetrics.iconSize)
      line
        .font(.system(size: 13))
        .lineLimit(1)
        .truncationMode(.tail)
        .layoutPriority(-1)
      ForEach(glyphs, id: \.self) { name in
        Image(systemName: name)
          .font(.system(size: 10, weight: .medium))
          .foregroundStyle(Color.white.opacity(0.85))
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
          .fill(isSelected ? Color.white : accentLight)
          .frame(width: 3, height: OverlayMetrics.rowHeight - 10)
      }
    }
  }

  private var glyphs: [String] {
    var out: [String] = []
    if item.flags.contains(.minimized) { out.append("minus.circle") }
    if item.flags.contains(.hidden) { out.append("eye.slash") }
    if item.flags.contains(.windowless) { out.append("macwindow.badge.plus") }
    if item.flags.contains(.unresolved) { out.append("questionmark.circle") }
    return out
  }

  /// `App · subtitle`, the subtitle in secondary colour.
  private var line: Text {
    let name = Text(item.title).fontWeight(.medium).foregroundStyle(Color.white)
    guard let subtitle = item.subtitle, !subtitle.isEmpty else { return name }
    let rest = Text(" · " + subtitle)
      .foregroundStyle(isSelected ? Color.white.opacity(0.8) : Color.white.opacity(0.5))
    return Text("\(name)\(rest)")
  }
}

private struct ModeLine: View {
  let state: OverlayState
  let groupNames: [String]
  let showHints: Bool

  var body: some View {
    switch state.mode {
    case .normal:
      HStack(spacing: 6) {
        modeBadge("NORMAL")
        if let n = state.pendingCount {
          Text("\(n)").font(.system(size: 11, weight: .semibold, design: .monospaced))
            .foregroundStyle(accentLight)
        }
        if showHints {
          hintText(
            (state.selectedKey.map { $0.windowID == nil } ?? false ? "⇧⏎ open window · " : "")
              + "⏎ switch · esc close · / filter · t tag · x untag · H L move · ? help")
        }
      }
    case .filter(let query):
      HStack(spacing: 6) {
        modeBadge("FILTER")
        Text("/" + query + "▏")
          .font(.system(size: 12, design: .monospaced))
          .foregroundStyle(Color.white)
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
        Text(prompt.group).font(.system(size: 12, weight: .medium)).foregroundStyle(Color.white)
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
          Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(Color.white)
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
              .foregroundStyle(Color.white)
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
    Text(name).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
    HStack(spacing: 0) {
      Text(value)
        .font(.system(size: 12, design: .monospaced))
        .foregroundStyle(Color.white)
        .padding(.horizontal, selected ? 2 : 0)
        .background(
          RoundedRectangle(cornerRadius: 3).fill(selected && !value.isEmpty ? accent : Color.clear))
      if active && !selected {
        Text("▏").font(.system(size: 12, design: .monospaced)).foregroundStyle(Color.white)
      }
    }
    .frame(minWidth: 70, alignment: .leading)
  }
  .padding(.horizontal, 6)
  .padding(.vertical, 3)
  .background(
    RoundedRectangle(cornerRadius: 5, style: .continuous)
      .fill(Color.white.opacity(active ? 0.12 : 0.05))
  )
  .overlay(
    RoundedRectangle(cornerRadius: 5, style: .continuous)
      .strokeBorder(active ? accentLight.opacity(0.8) : Color.clear, lineWidth: 1)
  )
}

/// Every overlay key, in two columns: Navigate + Act, Groups + Text fields.
private struct HelpSheet: View {
  typealias Entry = (keys: String, text: String)

  static let navigate: [Entry] = [
    ("h l  ← →", "previous / next group"),
    ("j k  ↓ ↑", "next / previous item"),
    ("⌃N ⌃P  ⌃J ⌃K", "next / previous item"),
    ("3j  2l", "a count repeats a move"),
    ("gg  G  {n}G", "first / last / nth item"),
    ("0  $", "first / last group"),
    ("g{n}  go", "group n / other"),
    ("⇥  ⇧⇥  ⌥⇥  ⌥⇧⇥", "next / previous item, across groups"),
  ]
  static let act: [Entry] = [
    ("⏎", "switch to the window"),
    ("⇧⏎", "switch, and open a window if the app has none"),
    ("esc  ⌃[  ⌃C  q", "close (esc first cancels a count)"),
    ("/", "filter"),
    ("?", "this help"),
  ]
  static let groups: [Entry] = [
    ("t", "tag into a group (with alias)"),
    ("x", "untag (back to other)"),
    ("H  L", "move window to previous / next group"),
    ("J  K", "move window down / up in its group"),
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
        section("Navigate", Self.navigate)
        section("Act", Self.act)
      }
      VStack(alignment: .leading, spacing: 14) {
        section("Groups", Self.groups)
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
        .foregroundStyle(accentLight)
        .padding(.bottom, 2)
      ForEach(Array(entries.enumerated()), id: \.offset) { _, e in
        HStack(alignment: .firstTextBaseline, spacing: 10) {
          Text(e.keys)
            .font(.system(size: 13, weight: .medium, design: .monospaced))
            .foregroundStyle(Color.white)
            .frame(width: 190, alignment: .leading)
          Text(e.text)
            .font(.system(size: 12))
            .foregroundStyle(Color.white.opacity(0.7))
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
