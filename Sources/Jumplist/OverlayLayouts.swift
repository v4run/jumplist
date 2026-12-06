import AppKit
import JumplistCore
import SwiftUI

/// Selection and marks use the system accent colour.
private let accent = Color.accentColor

/// The visible slice `first..<first + count` of `total` entries laid out in a line (rows of the
/// list, icons of the strip). Like `RowWindow`, but entries have their own sizes.
struct SliceWindow: Equatable {
  var first: Int
  var count: Int
  var total: Int

  var range: Range<Int> { first..<(first + count) }

  static func all(_ total: Int) -> SliceWindow { SliceWindow(first: 0, count: total, total: total) }

  /// The slice of entries (`sizes`) that fits `budget`, starting at `first` and moved minimally
  /// so `keep` is inside. When not everything fits, `reserve` (the "n more" indicators) comes off
  /// the budget first.
  static func fitting(sizes: [CGFloat], keep: Range<Int>?, first: Int, budget: CGFloat, reserve: CGFloat)
    -> SliceWindow
  {
    let total = sizes.count
    if total == 0 || sizes.reduce(0, +) <= budget { return .all(total) }
    let room = budget - reserve
    /// End of the window starting at `f`: as many entries as fit (at least one).
    func end(_ f: Int) -> Int {
      var used: CGFloat = 0
      var e = f
      while e < total, used + sizes[e] <= room || e == f {
        used += sizes[e]
        e += 1
      }
      return e
    }
    func fits(_ r: Range<Int>) -> Bool { sizes[r].reduce(0, +) <= room }
    var f = min(max(first, 0), total - 1)
    if let keep = keep?.clamped(to: 0..<total), !keep.isEmpty {
      if keep.lowerBound < f { f = keep.lowerBound }
      while end(f) < keep.upperBound, f < keep.lowerBound { f += 1 }
    }
    if end(f) == total {
      while f > 0, fits((f - 1)..<total) { f -= 1 }  // spare room at the end: show more before
    }
    return SliceWindow(first: f, count: end(f) - f, total: total)
  }
}

enum LayoutMetrics {
  /// The list layout's width (capped at 90% of the screen).
  static let listWidth: CGFloat = 560
  /// A section header in the list.
  static let listHeaderHeight: CGFloat = 24
  /// A row in the list (the row plus its spacing).
  static let listRowHeight: CGFloat = OverlayMetrics.rowHeight + OverlayMetrics.rowSpacing
  /// Strip: icon size (⌘⇥'s), one icon cell (tile padding included) and the gap between cells.
  static let stripIcon: CGFloat = 96
  static let stripCellWidth: CGFloat = stripIcon + 16
  static let stripCellSpacing: CGFloat = 6
  /// Strip: gap on each side of the divider between clusters.
  static let stripClusterSpacing: CGFloat = 16
  static let stripHeaderHeight: CGFloat = 16
  /// Strip: a cluster's narrowest width (so short headers like "2 COMMS" fit over one icon).
  static let stripMinCluster: CGFloat = 112
  /// Strip: an edge "◂ n more" label and its gap.
  static let stripMoreWidth: CGFloat = 84

  /// Padding, icon, chip (20 + 4 spacing), focus dot (4 + 4 spacing), padding.
  static func stripCellHeight(chips: Bool) -> CGFloat { 8 + stripIcon + (chips ? 24 : 0) + 8 + 8 }
}

/// One line of the list layout: a section header (column index) or an item (column, row).
enum ListEntry: Hashable {
  case header(Int)
  case item(Int, Int)

  static func entries(_ columns: [Column], headers: Bool = true) -> [ListEntry] {
    columns.indices.flatMap { c in
      (headers ? [ListEntry.header(c)] : []) + columns[c].items.indices.map { .item(c, $0) }
    }
  }

  var height: CGFloat {
    switch self {
    case .header: return LayoutMetrics.listHeaderHeight
    case .item: return LayoutMetrics.listRowHeight
    }
  }

  var isItem: Bool { if case .item = self { return true } else { return false } }
}

/// The flat item positions of the strip, cluster by cluster.
func stripPositions(_ columns: [Column]) -> [(col: Int, row: Int)] {
  columns.indices.flatMap { c in columns[c].items.indices.map { (c, $0) } }
}

/// Jump-label chips show in normal mode only.
func showsChips(_ state: OverlayState) -> Bool {
  guard state.jumpLabels, case .normal = state.mode else { return false }
  return true
}

/// Mockup B: one list, groups as sections ("1 API", "OTHER"). Rows are the columns layout's.
struct ListLayout: View {
  let model: OverlayModel

  var body: some View {
    let state = model.state
    let columns = state.visibleColumns
    let entries = ListEntry.entries(columns, headers: !model.hideGroupHeaders)
    let window = model.listWindow ?? .all(entries.count)
    let range = window.range.clamped(to: entries.indices)
    let selectedKey = state.selectedKey
    let chips = showsChips(state)
    let above = entries[..<range.lowerBound].filter(\.isItem).count
    let below = entries[range.upperBound...].filter(\.isItem).count
    VStack(alignment: .leading, spacing: 0) {
      if above > 0 { more("▴ \(above) more") }
      // Scrolled into a section: its header stays on top.
      if !model.hideGroupHeaders, let first = range.first, case .item(let c, _) = entries[first] {
        header(columns[c], isCurrent: c == state.col).reportsGroupFrame(columns[c])
      }
      ForEach(entries[range], id: \.self) { entry in
        switch entry {
        case .header(let c):
          header(columns[c], isCurrent: c == state.col).reportsGroupFrame(columns[c])
        case .item(let c, let r):
          let item = columns[c].items[r]
          let shown = entries[range].compactMap { e -> WindowKey? in
            if case .item(let ec, let er) = e, ec == c { return columns[c].items[er].key } else { return nil }
          }
          RowView(
            item: item, isSelected: item.key == selectedKey, isFocused: item.key == model.focusedKey,
            showLabel: chips
          )
          .reportsFrame(of: item.key)
          .dragDecoration(item, in: columns[c], shown: shown, drag: model.drag, axis: .vertical)
          .padding(.bottom, OverlayMetrics.rowSpacing)
        }
      }
      if below > 0 { more("\(below) more ▾") }
    }
    .frame(width: model.listWidth, alignment: .topLeading)
  }

  /// `1  API ··· · 3`: number (none on "other"), name, count on the right.
  private func header(_ column: Column, isCurrent: Bool) -> some View {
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
    .frame(height: LayoutMetrics.listHeaderHeight, alignment: .bottom)
  }

  private func more(_ text: String) -> some View {
    Text(text)
      .font(.system(size: 11))
      .foregroundStyle(.secondary)
      .frame(maxWidth: .infinity)
      .frame(height: OverlayMetrics.moreHeight)
  }
}

/// Mockup C: clusters of big icons per group, the selected window's `app — title` underneath.
struct StripLayout: View {
  let model: OverlayModel

  var body: some View {
    let state = model.state
    let columns = state.visibleColumns
    let positions = stripPositions(columns)
    let window = model.stripWindow ?? .all(positions.count)
    let range = window.range.clamped(to: positions.indices)
    let shown = positions[range]
    let clusters = columns.indices.filter { c in
      model.stripWindow == nil || shown.contains { $0.col == c }
    }
    let chips = showsChips(state)
    HStack(alignment: .center, spacing: 10) {
      moreLabel(range.lowerBound, leading: true)
      HStack(alignment: .top, spacing: LayoutMetrics.stripClusterSpacing) {
        ForEach(Array(clusters.enumerated()), id: \.element) { i, c in
          if i > 0 {
            Rectangle()
              .fill(Color.primary.opacity(0.12))
              .frame(width: 1, height: (model.hideGroupHeaders ? 0 : LayoutMetrics.stripHeaderHeight + 6) + LayoutMetrics.stripCellHeight(chips: chips))
          }
          cluster(
            columns[c], index: c, rows: shown.filter { $0.col == c }.map(\.row), state: state, chips: chips,
            header: !model.hideGroupHeaders)
        }
      }
      moreLabel(positions.count - range.upperBound, leading: false)
    }
    .frame(minWidth: 360)
    .padding(.bottom, 30)
    .overlay(alignment: .bottom) { caption(state.selectedKey, columns) }
  }

  private func cluster(
    _ column: Column, index: Int, rows: [Int], state: OverlayState, chips: Bool, header: Bool
  ) -> some View {
    let isCurrent = index == state.col
    return VStack(spacing: 6) {
      if header { HStack(spacing: 5) {
        if let n = column.number {
          Text("\(n)")
            .font(.system(size: 11, weight: .semibold, design: .monospaced))
            .foregroundStyle(.tertiary)
        }
        Text(column.name.uppercased())
          .font(.system(size: 11, weight: .semibold))
          .tracking(0.8)
          .foregroundStyle(isCurrent && !column.isOther ? AnyShapeStyle(Color.accentText) : AnyShapeStyle(.secondary))
          .lineLimit(1)
      }
      .frame(height: LayoutMetrics.stripHeaderHeight) }
      HStack(spacing: LayoutMetrics.stripCellSpacing) {
        let shown = rows.map { column.items[$0].key }
        ForEach(rows, id: \.self) { r in
          let item = column.items[r]
          IconCell(
            item: item, isSelected: isCurrent && r == state.row, isFocused: item.key == model.focusedKey,
            showLabel: chips)
          .reportsFrame(of: item.key)
          .dragDecoration(item, in: column, shown: shown, drag: model.drag, axis: .horizontal)
        }
      }
    }
    .frame(minWidth: LayoutMetrics.stripMinCluster)
    .reportsGroupFrame(column)
  }

  /// `Ghostty — ~/src/api`, centred; never widens the panel (it sits in an overlay).
  @ViewBuilder
  private func caption(_ key: WindowKey?, _ columns: [Column]) -> some View {
    if let key, let item = columns.lazy.flatMap(\.items).first(where: { $0.key == key }) {
      let name = Text(item.title).fontWeight(.medium).foregroundStyle(.primary)
      let rest = (item.subtitle?.isEmpty ?? true)
        ? Text("") : Text(" — " + item.subtitle!).foregroundStyle(.secondary)
      Text("\(name)\(rest)")
        .font(.system(size: 15))
        .lineLimit(1)
        .truncationMode(.tail)
        .frame(maxWidth: .infinity)
        .frame(height: 20)
    }
  }

  /// `◂ 12 more` / `5 more ▸`: icons scrolled off that side.
  @ViewBuilder
  private func moreLabel(_ n: Int, leading: Bool) -> some View {
    if n > 0 {
      Text(leading ? "◂ \(n) more" : "\(n) more ▸")
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(.secondary)
        .fixedSize()
        .padding(.horizontal, 8)
        .padding(.vertical, 2)
        .background(Capsule().fill(Color.primary.opacity(0.08)))
    }
  }
}

/// One strip icon: the app icon on a grey ⌘⇥-style tile when selected, its jump label under it, a dot
/// under that for the focused window, a small glyph for minimized/hidden/windowless/unresolved.
private struct IconCell: View {
  let item: Item
  let isSelected: Bool
  let isFocused: Bool
  let showLabel: Bool
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    VStack(spacing: 4) {
      Image(nsImage: AppIcons.icon(for: item.pid))
        .resizable()
        .interpolation(.high)
        .frame(width: LayoutMetrics.stripIcon, height: LayoutMetrics.stripIcon)
        .overlay(alignment: .bottomTrailing) {
          if let glyph = flagGlyphs(item).first {
            Image(systemName: glyph)
              .font(.system(size: 14, weight: .semibold))
              .foregroundStyle(.primary)
              .padding(3)
              .background(Circle().fill(.regularMaterial))
          }
        }
        .opacity(item.flags.isEmpty ? 1 : 0.6)
      if showLabel {
        Text(item.label ?? "")
          .font(.system(size: 13, weight: .semibold, design: .monospaced))
          .foregroundStyle(isSelected ? Color.white : Color.accentText)
          .frame(width: OverlayMetrics.chipWidth + 6, height: 20)
          .background(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
              // Selected: an opaque accent chip, so white text reads on the translucent tile in
              // light mode too.
              .fill(item.label == nil ? Color.clear : (isSelected ? accent : accent.opacity(0.18)))
          )
      }
      Circle()
        .fill(isFocused ? (isSelected ? Color.primary : accent) : Color.clear)
        .frame(width: 4, height: 4)
    }
    .padding(8)
    .frame(width: LayoutMetrics.stripCellWidth, height: LayoutMetrics.stripCellHeight(chips: showLabel))
    .background(
      // ⌘⇥'s selection: a neutral grey tile (white in dark, black in light), not the accent.
      RoundedRectangle(cornerRadius: 18, style: .continuous)
        .fill(isSelected ? Color.primary.opacity(scheme == .dark ? 0.16 : 0.10) : Color.clear)
    )
  }
}
