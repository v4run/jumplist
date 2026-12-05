import AppKit
import JumplistCore
import SwiftUI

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

  func show(_ state: OverlayState, groupNames: [String]) {
    let mouse = NSEvent.mouseLocation
    screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
    render(state, groupNames: groupNames)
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
    if case .tag = state.mode { reserve += 150 }
    model.maxListHeight = max(cap - reserve, 3 * OverlayMetrics.rowHeight)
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
