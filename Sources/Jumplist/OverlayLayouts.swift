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
  /// Strip, after Tahoe's ⌘⇥ (Dock.app's constants at a 128 pt icon): the largest icon, the
  /// smallest it narrows to before icons scroll, the widest row before they narrow, the gap
  /// between icons and the padding around the row.
  static let stripMaxIcon: CGFloat = 128
  static let stripMinIcon: CGFloat = 56
  static let stripMaxRow: CGFloat = 1280
  static let stripGap: CGFloat = 6
  static let stripPadding: CGFloat = 24
  /// Corner radii at a 128 pt icon, scaled by icon / 128: the panel's and the selection square's.
  static let stripPanelRadius: CGFloat = 58
  static let stripSelectionRadius: CGFloat = 33.28
  /// The selection square: the icon's rect inset by ceil(icon / 32).
  static func stripSelectionInset(_ icon: CGFloat) -> CGFloat { (icon / 32).rounded(.up) }
  /// The app's name under the selected icon, as ⌘⇥ draws it: a 16 pt line directly under the
  /// icon, inside the bottom padding (8 pt below it), at most 280 pt wide.
  static let stripNameLine: CGFloat = 16
  static let stripNameWidth: CGFloat = 280
  /// The top padding with group names over the clusters (else `stripPadding`).
  static let stripTopWithNames: CGFloat = 40
  /// How far the name under the selected icon stays inside the row's edges (clear of the panel's
  /// rounded ends, whose curve reaches into the bottom padding). A long name under an end icon
  /// shifts inward by as much as it needs.
  static let stripNameInset: CGFloat = 6
  /// Padding added inside the panel's own (`OverlayMetrics.panelPadding`) at the sides.
  static let stripExtraInset: CGFloat = stripPadding - OverlayMetrics.panelPadding
  /// The gap on each side of the divider between clusters.
  static let stripDividerGap: CGFloat = 12
  /// Strip: an edge "◂ n more" label and its gap.
  static let stripMoreWidth: CGFloat = 84
  /// Everything in the row but the icons and their gaps: the dividers and their gaps.
  static func stripDividers(_ clusters: Int) -> CGFloat {
    CGFloat(max(clusters - 1, 0)) * (2 * stripDividerGap + 1)
  }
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

/// The selected strip cell's bounds, for placing its name under it.
private struct SelectedCellKey: PreferenceKey {
  static let defaultValue: Anchor<CGRect>? = nil
  static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
    value = value ?? nextValue()
  }
}

/// Places its one subview at its ideal width (at most `stripNameWidth`), centred on `centerX`
/// but kept `inset` inside the container's edges.
private struct ClampedCenter: Layout {
  let centerX: CGFloat
  let inset: CGFloat

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    proposal.replacingUnspecifiedDimensions()
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    guard let view = subviews.first else { return }
    let room = max(0, min(LayoutMetrics.stripNameWidth, bounds.width - 2 * inset))
    let size = view.sizeThatFits(ProposedViewSize(width: room, height: nil))
    let x = min(max(bounds.minX + centerX - size.width / 2, bounds.minX + inset), bounds.maxX - inset - size.width)
    view.place(at: CGPoint(x: x, y: bounds.minY), proposal: ProposedViewSize(width: size.width, height: size.height))
  }
}

/// The window's name (`displayName`), as ⌘⇥ shows the app's: 13 pt semibold on one line.
private struct StripName: View {
  let name: String

  var body: some View {
    Text(name)
      .font(.system(size: 13, weight: .semibold))
      .foregroundStyle(.primary)
      .lineLimit(1)
      .truncationMode(.tail)
      .frame(height: LayoutMetrics.stripNameLine)
  }
}

/// The strip, like Tahoe's ⌘⇥: one row of icons on glass, the selected window's name (app,
/// alias or title) under its icon, group names centred over their groups, short dividers between them. Icons
/// narrow to fit the screen before they scroll.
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
    let icon = model.stripIcon
    let chips = showsChips(state)
    let names = !model.hideGroupHeaders
    let inner = OverlayMetrics.panelPadding
    HStack(alignment: .center, spacing: 10) {
      moreLabel(range.lowerBound, leading: true)
      HStack(alignment: .center, spacing: LayoutMetrics.stripDividerGap) {
        ForEach(Array(clusters.enumerated()), id: \.element) { i, c in
          if i > 0 {
            Rectangle()
              .fill(Color.primary.opacity(0.18))
              .frame(width: 1, height: (icon * 0.45).rounded())
          }
          let column = columns[c]
          let rows = shown.filter { $0.col == c }.map(\.row)
          let keys = rows.map { column.items[$0].key }
          HStack(alignment: .center, spacing: LayoutMetrics.stripGap) {
            ForEach(rows, id: \.self) { r in
              let item = column.items[r]
              IconCell(
                item: item, icon: icon, isSelected: c == state.col && r == state.row, showLabel: chips)
              .anchorPreference(key: SelectedCellKey.self, value: .bounds) {
                c == state.col && r == state.row ? $0 : nil
              }
              .reportsFrame(of: item.key)
              .dragDecoration(item, in: column, shown: keys, drag: model.drag, axis: .horizontal)
            }
          }
          .overlay(alignment: .top) {
            if names { groupName(column, isCurrent: c == state.col) }
          }
          .reportsGroupFrame(column)
        }
      }
      moreLabel(positions.count - range.upperBound, leading: false)
    }
    .frame(minWidth: shown.count <= 1 ? LayoutMetrics.stripNameWidth : 0)
    .overlayPreferenceValue(SelectedCellKey.self) { anchor in
      // The selected window's name, centred under its icon like ⌘⇥'s and shifted only as far as
      // needed to stay clear of the panel's rounded ends.
      GeometryReader { g in
        if let anchor, let item = state.selectedKey.flatMap({ key in
          columns.lazy.flatMap(\.items).first { $0.key == key }
        }) {
          let cell = g[anchor]
          ClampedCenter(centerX: cell.midX, inset: LayoutMetrics.stripNameInset) {
            StripName(name: displayName(of: item, among: columns.flatMap(\.items)))
          }
          .frame(width: g.size.width, height: LayoutMetrics.stripNameLine, alignment: .top)
          .offset(y: cell.maxY)
        }
      }
    }
    .padding(.horizontal, LayoutMetrics.stripExtraInset)
    .padding(.top, (names ? LayoutMetrics.stripTopWithNames : LayoutMetrics.stripPadding) - inner)
    .padding(.bottom, LayoutMetrics.stripPadding - inner)
  }

  /// The group's name centred over its icons, in the top padding; the current group's brighter.
  private func groupName(_ column: Column, isCurrent: Bool) -> some View {
    Text(column.name.uppercased())
      .font(.system(size: 10, weight: .semibold))
      .tracking(1.0)
      .foregroundStyle(isCurrent ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
      .lineLimit(1)
      .fixedSize()
      .frame(height: 12)
      .offset(y: -25)  // in the top padding, 13 pt above the icons (the mockup's spacing)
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

/// One strip icon: the app icon on Tahoe's flat selection square when selected (its name is drawn
/// by `StripLayout`); the jump label as a keycap badge on the icon's corner; a glyph
/// for minimized/hidden/windowless/unresolved on the other corner.
private struct IconCell: View {
  let item: Item
  let icon: CGFloat
  let isSelected: Bool
  let showLabel: Bool
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    let scale = icon / LayoutMetrics.stripMaxIcon
    Image(nsImage: AppIcons.icon(for: item.pid))
      .resizable()
      .interpolation(.high)
      .frame(width: icon, height: icon)
      .opacity(item.flags.isEmpty ? 1 : 0.6)
      .overlay(alignment: .bottomLeading) {
        if let glyph = flagGlyphs(item).first {
          Image(systemName: glyph)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.primary)
            .padding(4)
            .background(Circle().fill(.regularMaterial))
        }
      }
      .overlay(alignment: .bottomTrailing) {
        if showLabel, let label = item.label {
          Text(label)
            .font(.system(size: 12, weight: .semibold, design: .monospaced))
            .foregroundStyle(Color.white)
            .padding(.horizontal, 5)
            .frame(minWidth: 20, minHeight: 18)
            .background(
              // Selected: the accent; otherwise a dark keycap that reads on any icon.
              RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(isSelected ? accent : Color.black.opacity(0.72))
            )
            .overlay(
              RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.5)
            )
            .shadow(color: .black.opacity(0.3), radius: 1.5, y: 1)
        }
      }
      .background {
        // Tahoe's selection: a flat square just inside the icon's rect, white 30/255 in Dark,
        // black 36/255 in Light.
        RoundedRectangle(cornerRadius: LayoutMetrics.stripSelectionRadius * scale, style: .continuous)
          .fill(isSelected ? (scheme == .dark ? Color.white.opacity(30 / 255) : Color.black.opacity(36 / 255)) : Color.clear)
          .padding(LayoutMetrics.stripSelectionInset(icon))
      }
  }
}
