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
  private let hosting: NSHostingView<OverlayView>
  /// Screen chosen at `show`; updates re-center on it rather than chasing the mouse.
  private var screen: NSScreen?
  /// First column shown when the columns don't all fit; reset on each `show`.
  private var firstColumn = 0
  /// `[ui] key_hints`: false drops the hint line and first-run banner (and their height reserve).
  var showHints = true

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

    let hosting = NSHostingView(rootView: OverlayView(model: model))
    hosting.sizingOptions = [.intrinsicContentSize]  // `render` sizes the panel to fit
    panel.contentView = hosting
    self.panel = panel
    self.model = model
    self.hosting = hosting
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
    firstColumn = 0
    render(state, groupNames: groupNames)
    // A hidden app's windows stay off screen (e.g. after a hide fallback on closing Settings).
    if NSApp.isHidden { NSApp.unhideWithoutActivation() }
    panel.orderFrontRegardless()
  }

  func update(_ state: OverlayState, groupNames: [String]) {
    guard isVisible else { return }
    render(state, groupNames: groupNames)
  }

  func hide() {
    panel.orderOut(nil)
  }

  private func render(_ state: OverlayState, groupNames: [String]) {
    let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    // Panel is capped at 80% of the screen; header, padding and mode line take ~130 pt,
    // the tag prompt (field row, completions, hint) roughly 150 more.
    let cap = (visible.height * 0.8).rounded(.down)
    var reserve: CGFloat = 130
    if case .tag = state.mode { reserve += showHints ? 150 : 130 }  // the hint line is ~20 pt
    let columns = state.visibleColumns
    if showHints, !columns.isEmpty, !columns.contains(where: { !$0.isOther }) { reserve += 40 }  // first-run hint
    // Columns share 90% of the screen width (each 180...280 pt); past that a window of them is
    // shown around the current column.
    let n = CGFloat(max(columns.count, 1))
    let maxContent = (visible.width * 0.9).rounded(.down) - 2 * OverlayMetrics.panelPadding
    let spacing = OverlayMetrics.columnSpacing * (n - 1)
    let width = min(max(((maxContent - spacing) / n).rounded(.down), OverlayMetrics.minColumnWidth),
                    OverlayMetrics.maxColumnWidth)
    model.columnWidth = width
    // Too many to fit: show the window of `fit` columns holding the current one, moved minimally
    // (computed here, so the first frame drawn is already in place and no scroll can lag).
    if n * width + spacing > maxContent {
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
    model.maxListHeight = max(cap - reserve, 3 * OverlayMetrics.rowHeight)
    model.showHints = showHints
    model.state = state
    model.groupNames = groupNames
    AppIcons.prune(keeping: Set(state.visibleColumns.flatMap { $0.items.map(\.key.pid) }))
    hosting.layoutSubtreeIfNeeded()
    var size = hosting.fittingSize
    size.height = min(size.height, (visible.height * 0.8).rounded(.down))
    let origin = NSPoint(
      x: (visible.midX - size.width / 2).rounded(),
      y: (visible.midY - size.height / 2 + visible.height * 0.08).rounded())
    panel.setFrame(NSRect(origin: origin, size: size), display: true)
  }

  var contentView: NSView? { panel.contentView }

  /// Current frame (for the debug snapshot path).
  var frame: NSRect { panel.frame }
}
