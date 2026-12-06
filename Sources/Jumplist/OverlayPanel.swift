import AppKit
import JumplistCore
import SwiftUI

/// The screen holding the center of `frame` (AppKit coordinates), or the mouse's screen when the
/// frame is unknown or off every screen.
@MainActor
func screenForFrame(_ frame: CGRect?) -> NSScreen? {
  if let f = frame,
    let s = NSScreen.screens.first(where: { NSPointInRect(NSPoint(x: f.midX, y: f.midY), $0.frame) })
  {
    return s
  }
  let mouse = NSEvent.mouseLocation
  return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
}

/// The overlay window: a borderless, non-activating panel that never becomes key. Keys reach the
/// overlay through the event tap, so the frontmost app keeps focus (Esc changes nothing).
/// Created once and kept ordered out between uses.
@MainActor
final class OverlayPanel {
  private let panel: NSPanel
  private let model: OverlayModel
  private let hosting: OverlayHostingView
  /// The frosted material the hosting view sits in (the panel's content view).
  private let material: NSView
  /// Screen chosen at `show`; updates re-center on it rather than chasing the mouse.
  private var screen: NSScreen?
  /// First column shown when the columns don't all fit; reset on each `show`.
  private var firstColumn = 0
  /// First row shown per column (by name) when a column has more rows than fit; reset on `show`.
  private var firstRows: [String: Int] = [:]
  /// The panel's top edge after the first render of a `show`: later renders keep it, so height
  /// changes grow or shrink the panel downward instead of re-centring it.
  private var anchoredTop: CGFloat?
  /// List layout: first entry shown when they don't all fit; strip: first icon shown. Reset on `show`.
  private var firstListEntry = 0
  private var firstStripItem = 0
  /// `[ui] layout`. Changing it while open re-renders in the new layout (`update`).
  var layout: OverlayLayout = .columns {
    didSet {
      if layout != oldValue { resetScroll() }
    }
  }
  /// `[ui] key_hints`: false drops the hint line and first-run banner (and their height reserve).
  var showHints = true
  /// `[ui] single_group_name`: false hides the group header when only one group is shown.
  var singleGroupName = true
  /// `[ui] mode_badge`: false hides the NORMAL badge.
  var showModeBadge = true

  var isVisible: Bool { panel.isVisible }

  init() {
    let model = OverlayModel(
      state: OverlayState(columns: [], groupNames: [], selecting: nil), groupNames: [])
    let panel = NSPanel(
      contentRect: NSRect(x: 0, y: 0, width: 300, height: 100),
      styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
    panel.level = .popUpMenu
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = true
    panel.hidesOnDeactivate = false
    panel.isReleasedWhenClosed = false
    panel.becomesKeyOnlyIfNeeded = true
    panel.animationBehavior = .none

    let hosting = OverlayHostingView(rootView: OverlayView(model: model))
    hosting.model = model
    hosting.sizingOptions = [.intrinsicContentSize]  // `render` sizes the panel to fit
    let material = PanelMaterial.hostGlass(hosting, cornerRadius: OverlayMetrics.cornerRadius)
    panel.contentView = material
    self.panel = panel
    self.model = model
    self.hosting = hosting
    self.material = material
    // Warm up the SwiftUI graph now so the first `show` is cheap.
    hosting.layoutSubtreeIfNeeded()
  }

  /// Shows the overlay on the screen holding the center of `focusedFrame` (AppKit coordinates),
  /// or the mouse's screen when the frame is unknown or off every screen.
  func show(
    _ state: OverlayState, groupNames: [String], focusedKey: WindowKey? = nil,
    focusedFrame: CGRect? = nil
  ) {
    screen = screenForFrame(focusedFrame)
    model.focusedKey = focusedKey
    resetScroll()
    anchoredTop = nil
    render(state, groupNames: groupNames)
    // A hidden app's windows stay off screen (e.g. after a hide fallback on closing Settings).
    if NSApp.isHidden { NSApp.unhideWithoutActivation() }
    PanelMaterial.animateIn(panel, view: material)
    panel.orderFrontRegardless()
  }

  func update(_ state: OverlayState, groupNames: [String]) {
    guard isVisible else { return }
    render(state, groupNames: groupNames)
  }

  private func resetScroll() {
    firstColumn = 0
    firstRows = [:]
    firstListEntry = 0
    firstStripItem = 0
  }

  func hide() {
    hosting.cancelDrag()
    panel.orderOut(nil)
  }

  /// Mouse: a press anywhere in the overlay, a click on a window, a drop.
  var onPress: (() -> Void)? {
    get { hosting.onPress }
    set { hosting.onPress = newValue }
  }
  var onClick: ((WindowKey) -> Void)? {
    get { hosting.onClick }
    set { hosting.onClick = newValue }
  }
  var onDrop: ((WindowKey, DropTarget) -> Void)? {
    get { hosting.onDrop }
    set { hosting.onDrop = newValue }
  }
  var isDragging: Bool { hosting.isDragging }
  #if DEBUG
    var hostingForSnapshots: OverlayHostingView { hosting }
  #endif
  func cancelDrag() { hosting.cancelDrag() }

  private func render(_ state: OverlayState, groupNames: [String]) {
    let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    // Panel is capped at 70% of the screen; header, padding and mode line take ~130 pt,
    // the tag prompt (field row, completions, hint) roughly 150 more.
    let cap = (visible.height * 0.7).rounded(.down)
    var reserve: CGFloat = 130
    if case .tag = state.mode { reserve += showHints ? 150 : 130 }  // the hint line is ~20 pt
    let columns = state.visibleColumns
    if showHints, !columns.isEmpty, !columns.contains(where: { !$0.isOther }) { reserve += 40 }  // first-run hint
    // Columns share 90% of the screen width (each 180...280 pt); past that a window of them is
    // shown around the current column.
    let n = CGFloat(max(columns.count, 1))
    let maxContent = (visible.width * 0.9).rounded(.down) - 2 * OverlayMetrics.panelPadding
    model.layout = layout
    model.hideGroupHeaders = !singleGroupName && columns.count == 1
    model.showModeBadge = showModeBadge
    model.listWindow = nil
    model.stripWindow = nil
    let spacing = OverlayMetrics.columnSpacing * (n - 1)
    let width = min(max(((maxContent - spacing) / n).rounded(.down), OverlayMetrics.minColumnWidth),
                    OverlayMetrics.maxColumnWidth)
    model.columnWidth = width
    // Too many to fit: show the window of `fit` columns holding the current one, moved minimally
    // (computed here, so the first frame drawn is already in place and no scroll can lag).
    if layout == .columns, n * width + spacing > maxContent {
      let count = columns.count
      let fit = max(1, Int((maxContent + OverlayMetrics.columnSpacing) / (width + OverlayMetrics.columnSpacing)))
      let col = min(max(state.col, 0), count - 1)
      if col < firstColumn { firstColumn = col }
      if col >= firstColumn + fit { firstColumn = col - fit + 1 }
      firstColumn = min(max(firstColumn, 0), count - fit)
      model.columnWindow = firstColumn..<(firstColumn + fit)
    } else {
      model.columnWindow = nil
    }
    if model.columnWindow != nil { reserve += 26 }  // "n more" row
    let maxList = max(cap - reserve, 3 * OverlayMetrics.rowHeight)
    switch layout {
    case .columns:
      model.rowWindows = rowWindows(columns, state: state, maxList: maxList)
    case .list:
      model.rowWindows = [:]
      model.listWidth = min(LayoutMetrics.listWidth, maxContent)
      model.listWindow = listWindow(columns, state: state, maxList: maxList)
    case .strip:
      model.rowWindows = [:]
      model.stripWindow = stripWindow(columns, state: state, maxWidth: maxContent)
    }
    model.showHints = showHints
    model.reduceTransparency = PanelMaterial.reduceTransparency
    #if DEBUG
      if model.forceReduceTransparency { model.reduceTransparency = true }
    #endif
    // The strip's corners follow its icon size, like ⌘⇥'s, while it shows only its icons. Help, a
    // prompt or a mode line sit in the panel's corners, which the large curve would cut, so those
    // (and the other layouts) keep the standard corners.
    let stripOnly = layout == .strip && {
      if case .help = state.mode { return false }
      return !ModeLine.hasContent(state, showHints: showHints, showBadge: model.showModeBadge)
    }()
    let radius = stripOnly
      ? max(OverlayMetrics.cornerRadius, (LayoutMetrics.stripPanelRadius * model.stripIcon / LayoutMetrics.stripMaxIcon).rounded())
      : OverlayMetrics.cornerRadius
    if model.cornerRadius != radius {
      model.cornerRadius = radius
      PanelMaterial.setCornerRadius(material, radius)
    }
    model.state = state
    model.groupNames = groupNames
    AppIcons.prune(keeping: Set(state.visibleColumns.flatMap { $0.items.map(\.key.pid) }))
    hosting.layoutSubtreeIfNeeded()
    var size = hosting.fittingSize
    size.height = min(size.height, cap)
    // The first render of a `show` centres the panel (a little above the middle); later ones
    // keep its top edge where it is.
    let top =
      anchoredTop ?? (visible.midY + size.height / 2 + visible.height * 0.08).rounded()
    anchoredTop = top
    let origin = NSPoint(
      x: (visible.midX - size.width / 2).rounded(),
      y: max(top - size.height, visible.minY))
    panel.setFrame(NSRect(origin: origin, size: size), display: true)
    panel.invalidateShadow()
  }

  /// Rows shown per shown column. A column taller than `maxList` shows a window of rows around
  /// its selection (moved minimally). "other" never makes the panel taller than the tallest
  /// group (or six rows, whichever is more): it shows what fits, then "n more ▾".
  private func rowWindows(_ columns: [Column], state: OverlayState, maxList: CGFloat) -> [String: RowWindow] {
    let shown = model.columnWindow?.clamped(to: columns.indices) ?? columns.indices
    let groupNeed = shown.filter { !columns[$0].isOther }
      .map { OverlayMetrics.listHeight(rows: columns[$0].items.count) }.max()
    let otherHeight = groupNeed.map { min(max($0, OverlayMetrics.listHeight(rows: 6)), maxList) } ?? maxList
    var out: [String: RowWindow] = [:]
    for index in shown {
      let column = columns[index]
      let height = column.isOther ? otherHeight : maxList
      let window = RowWindow.fitting(
        count: column.items.count, selected: index == state.col ? state.row : nil,
        first: firstRows[column.name] ?? 0, height: height)
      firstRows[column.name] = window.first
      out[column.name] = window
    }
    return out
  }

  /// List entries shown: a window around the selection (its section header too, on a section's
  /// first item) moved minimally; room is kept for "n more" lines and a pinned header.
  private func listWindow(_ columns: [Column], state: OverlayState, maxList: CGFloat) -> SliceWindow {
    let headers = !model.hideGroupHeaders
    let entries = ListEntry.entries(columns, headers: headers)
    var keep: Range<Int>?
    if let i = entries.firstIndex(of: .item(state.col, state.row)) {
      keep = (state.row == 0 && headers ? i - 1 : i)..<(i + 1)
    }
    let reserve = 2 * OverlayMetrics.moreHeight + LayoutMetrics.listHeaderHeight
    let window = SliceWindow.fitting(
      sizes: entries.map(\.height), keep: keep, first: firstListEntry, budget: maxList, reserve: reserve)
    firstListEntry = window.first
    return window
  }

  /// The strip's icon size and the icons shown: like ⌘⇥, icons shrink from 128 pt (down to
  /// `stripMinIcon`) so the row fits min(1280 pt, `maxWidth`); past that, a window around the
  /// selection, moved minimally. A cluster's first icon also pays for the divider before it.
  private func stripWindow(_ columns: [Column], state: OverlayState, maxWidth: CGFloat) -> SliceWindow {
    let positions = stripPositions(columns)
    let clusters = columns.filter { !$0.items.isEmpty }.count
    let budget = maxWidth - 2 * LayoutMetrics.stripExtraInset
    let room = min(LayoutMetrics.stripMaxRow, budget) - LayoutMetrics.stripDividers(clusters)
    let n = CGFloat(max(positions.count, 1))
    let fit = ((room - (n - 1) * LayoutMetrics.stripGap) / n).rounded(.down)
    let icon = min(max(fit, LayoutMetrics.stripMinIcon), LayoutMetrics.stripMaxIcon)
    model.stripIcon = icon
    let cell = icon + LayoutMetrics.stripGap
    let divider = 2 * LayoutMetrics.stripDividerGap + 1
    let sizes = positions.map { p -> CGFloat in p.row == 0 && p.col > 0 ? cell + divider : cell }
    let selected = positions.firstIndex { $0 == (state.col, state.row) }
    let window = SliceWindow.fitting(
      sizes: sizes, keep: selected.map { $0..<($0 + 1) }, first: firstStripItem, budget: budget,
      reserve: 2 * LayoutMetrics.stripMoreWidth)
    firstStripItem = window.first
    return window
  }

  var contentView: NSView? { panel.contentView }

  /// Current frame (for the debug snapshot path).
  var frame: NSRect { panel.frame }

  #if DEBUG
    /// Snapshots: light or dark rendering regardless of the system appearance.
    var appearance: NSAppearance? {
      get { panel.appearance }
      set { panel.appearance = newValue }
    }
    /// Snapshots: render as if Reduce Transparency were on.
    var forceReduceTransparency: Bool {
      get { model.forceReduceTransparency }
      set { model.forceReduceTransparency = newValue }
    }
  #endif
}

/// The rows of a column that are drawn: `first..<first + count`, with "n more" lines for the
/// rows hidden above and below.
struct RowWindow: Equatable {
  var first: Int
  var count: Int
  var total: Int

  var range: Range<Int> { first..<(first + count) }
  var hiddenAbove: Int { first }
  var hiddenBelow: Int { total - first - count }

  static func all(_ total: Int) -> RowWindow { RowWindow(first: 0, count: total, total: total) }

  /// The window of `total` rows that fits `height` (indicator lines included), starting at
  /// `first` and moved minimally so `selected` is inside.
  static func fitting(count total: Int, selected: Int?, first: Int, height: CGFloat) -> RowWindow {
    let step = OverlayMetrics.rowHeight + OverlayMetrics.rowSpacing
    let moreStep = OverlayMetrics.moreHeight + OverlayMetrics.rowSpacing
    func fits(_ h: CGFloat) -> Int { max(1, Int((h + OverlayMetrics.rowSpacing) / step)) }
    if total == 0 || fits(height) >= total { return .all(total) }
    var f = first
    var k = 1
    for _ in 0..<4 {
      f = min(max(f, 0), total - 1)
      let above = f > 0 ? moreStep : 0
      k = fits(height - above)
      if f + k < total { k = fits(height - above - moreStep) }  // room for "n more ▾"
      if f + k > total, f > 0 {  // spare room at the end: show more of the rows above
        f = max(0, total - k)
        continue
      }
      if let s = selected, s >= 0, s < total {
        if s < f { f = s; continue }
        if s >= f + k { f = s - k + 1; continue }
      }
      break
    }
    f = min(max(f, 0), total - 1)
    // Didn't settle (never seen): fall back to the worst case, both indicator lines shown.
    if let s = selected, s >= 0, s < total, s < f || s >= f + k {
      k = fits(height - 2 * moreStep)
      f = s < f ? s : s - k + 1
    }
    return RowWindow(first: f, count: min(k, total - f), total: total)
  }
}

#if DEBUG
  extension OverlayPanel {
    /// Snapshots: an item's drawn frame (overlay space).
    func itemFrame(_ key: WindowKey) -> CGRect? { hostingForSnapshots.model.frames.items[key] }

    /// Snapshots: feeds a synthetic left-mouse event at `p` (overlay space) to the hosting view.
    func simulateMouse(_ type: NSEvent.EventType, at p: CGPoint) {
      let view = hostingForSnapshots
      let local = view.isFlipped ? p : CGPoint(x: p.x, y: view.bounds.height - p.y)
      guard let event = NSEvent.mouseEvent(
        with: type, location: view.convert(local, to: nil), modifierFlags: [], timestamp: 0,
        windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
      else { return }
      switch type {
      case .leftMouseDown: view.mouseDown(with: event)
      case .leftMouseDragged: view.mouseDragged(with: event)
      default: view.mouseUp(with: event)
      }
    }
  }
#endif
