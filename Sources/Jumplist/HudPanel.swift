import AppKit
import JumplistCore
import SwiftUI

@MainActor
@Observable
final class HudModel {
  var message: HudMessage = .noTarget("")
  /// `[ui] jump_labels`: label chips under the strip's icons.
  var showLabels = true
  var reduceTransparency = false
  #if DEBUG
    var forceReduceTransparency = false
  #endif
}

enum HudMetrics {
  static let cornerRadius: CGFloat = 18
  static let iconSize: CGFloat = 36
  static let selectedIconSize: CGFloat = 48
  /// Padding around each icon (the selected one's accent tile fills it).
  static let tilePadding: CGFloat = 6
  static let maxTitleWidth: CGFloat = 460
}

/// The switch popup: the landed-on window's group as a strip of icons (the target lifted on an
/// accent tile, with its title below), or a one-line message when there was nowhere to go.
struct HudView: View {
  let model: HudModel

  var body: some View {
    content
      .panelChrome(cornerRadius: HudMetrics.cornerRadius, reduceTransparency: model.reduceTransparency)
      .fixedSize()
  }

  @ViewBuilder private var content: some View {
    switch model.message {
    case let .strip(strip):
      StripView(strip: strip, showLabels: model.showLabels)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    case let .noTarget(text):
      Text(text)
        .font(.system(size: 15, weight: .medium))
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .truncationMode(.tail)
        .frame(maxWidth: 560)
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
    }
  }
}

private struct StripView: View {
  let strip: HudStrip
  let showLabels: Bool

  var body: some View {
    VStack(spacing: 8) {
      Text(header)
        .font(.system(size: 10.5, weight: .semibold))
        .tracking(0.7)
        .textCase(.uppercase)
        .foregroundStyle(.secondary)
      HStack(alignment: .bottom, spacing: 0) {
        more(strip.hiddenBefore)
        ForEach(Array(strip.items.enumerated()), id: \.offset) { index, item in
          tile(item, selected: index == strip.selected)
        }
        more(strip.hiddenAfter)
      }
      if strip.items.indices.contains(strip.selected) {
        title(strip.items[strip.selected])
      }
    }
  }

  private var header: String {
    strip.number.map { "\($0) · \(strip.group)" } ?? strip.group
  }

  /// "+n" for the group's items outside the strip, vertically centred on the icons.
  @ViewBuilder private func more(_ count: Int) -> some View {
    if count > 0 {
      Text("+\(count)")
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 6)
        .frame(height: HudMetrics.iconSize + 2 * HudMetrics.tilePadding + (showLabels ? 20 : 0))
    }
  }

  private func tile(_ item: Item, selected: Bool) -> some View {
    let size = selected ? HudMetrics.selectedIconSize : HudMetrics.iconSize
    return VStack(spacing: 4) {
      Image(nsImage: AppIcons.icon(for: item.pid))
        .resizable()
        .interpolation(.high)
        .frame(width: size, height: size)
      if showLabels { chip(item, selected: selected) }
    }
    .padding(HudMetrics.tilePadding)
    .background(
      RoundedRectangle(cornerRadius: 12, style: .continuous)
        .fill(selected ? Color.accentColor.opacity(0.35) : Color.clear)
    )
    .opacity(selected ? 1 : 0.6)
  }

  /// The item's jump label, as in the overlay; an item without one keeps the space.
  private func chip(_ item: Item, selected: Bool) -> some View {
    Text(item.label ?? " ")
      .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
      .foregroundStyle(selected ? Color.white : Color.accentText)
      .padding(.horizontal, 4)
      .frame(minWidth: 16, minHeight: 16)
      .background(
        RoundedRectangle(cornerRadius: 4, style: .continuous)
          // Selected: an opaque accent chip, so white text reads on the translucent tile in
          // light mode too.
          .fill(item.label == nil ? Color.clear : (selected ? Color.accentColor : Color.accentColor.opacity(0.18)))
      )
  }

  private func title(_ item: Item) -> some View {
    (Text(item.title).foregroundColor(.primary)
      + Text(item.subtitle.map { " — \($0)" } ?? "").foregroundColor(.secondary))
      .font(.system(size: 13))
      .lineLimit(1)
      .truncationMode(.tail)
      .frame(maxWidth: HudMetrics.maxTitleWidth)
  }
}

/// Brief confirmation shown after a global hotkey switch, on the overlay's frosted material:
/// borderless, non-activating, ignores the mouse, never key. Fades and scales in over 0.12 s
/// like the overlay, stays 0.7 s, fades out over 0.15 s; a repeated `show` while visible
/// restarts the timer without re-animating.
@MainActor
final class HudPanel {
  private let panel: NSPanel
  private let model = HudModel()
  private let hosting: NSHostingView<HudView>
  private var hideTask: Task<Void, Never>?
  /// `[ui] jump_labels`: label chips under the strip's icons.
  var showLabels: Bool {
    get { model.showLabels }
    set { model.showLabels = newValue }
  }

  var contentView: NSView? { panel.contentView }
  var isVisible: Bool { panel.isVisible }

  init() {
    let panel = NSPanel(
      contentRect: NSRect(x: 0, y: 0, width: 300, height: 40),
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
    panel.ignoresMouseEvents = true
    let hosting = NSHostingView(rootView: HudView(model: model))
    hosting.sizingOptions = [.intrinsicContentSize]
    panel.contentView = PanelMaterial.host(hosting, cornerRadius: HudMetrics.cornerRadius)
    self.panel = panel
    self.hosting = hosting
  }

  /// `frame` (AppKit coordinates) picks the screen; nil falls back to the mouse's screen.
  func show(_ message: HudMessage, frame: CGRect?, hold: Double = 0.7) {
    hideTask?.cancel()
    model.message = message
    model.reduceTransparency = PanelMaterial.reduceTransparency
    #if DEBUG
      if model.forceReduceTransparency { model.reduceTransparency = true }
    #endif
    hosting.layoutSubtreeIfNeeded()
    let size = hosting.fittingSize
    let visible = screenForFrame(frame)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    panel.setFrame(
      NSRect(
        x: (visible.midX - size.width / 2).rounded(),
        y: (visible.minY + visible.height / 6 - size.height / 2).rounded(),
        width: size.width, height: size.height),
      display: true)
    panel.invalidateShadow()
    // A hidden app's windows stay off screen (e.g. after a hide fallback on closing Settings).
    if NSApp.isHidden { NSApp.unhideWithoutActivation() }
    if panel.isVisible {
      // Already up (or fading out): snap back to opaque without re-animating. Cancel any
      // in-flight fade animation (a plain `alphaValue = 1` can lose to it).
      NSAnimationContext.runAnimationGroup { ctx in
        ctx.duration = 0
        panel.animator().alphaValue = 1
      }
      panel.alphaValue = 1
    } else {
      // Same entrance as the overlay: ~120 ms fade and scale (fade only under Reduce Motion).
      if let view = panel.contentView { PanelMaterial.animateIn(panel, view: view) }
    }
    panel.orderFrontRegardless()
    hideTask = Task { [weak self] in
      try? await Task.sleep(for: .seconds(hold))
      guard !Task.isCancelled, let self else { return }
      await NSAnimationContext.runAnimationGroup { ctx in
        ctx.duration = 0.15
        self.panel.animator().alphaValue = 0
      }
      guard !Task.isCancelled else { return }
      self.panel.orderOut(nil)
    }
  }

  func hide() {
    hideTask?.cancel()
    panel.orderOut(nil)
  }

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
