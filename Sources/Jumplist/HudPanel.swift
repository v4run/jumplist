import AppKit
import JumplistCore
import SwiftUI

@MainActor
@Observable
final class HudModel {
  var message: HudMessage = .noTarget("")
}

private let hudAccentLight = Color(red: 0x6E / 255, green: 0x9B / 255, blue: 0xEA / 255)

private struct HudView: View {
  let model: HudModel

  var body: some View {
    content
      .font(.system(size: 15, weight: .medium))
      .lineLimit(1)
      .truncationMode(.tail)
      .padding(.horizontal, 18)
      .padding(.vertical, 10)
      .frame(maxWidth: 560)
      .background(
        RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(white: 0.11).opacity(0.97))
      )
      .overlay(
        RoundedRectangle(cornerRadius: 12, style: .continuous)
          .strokeBorder(Color.white.opacity(0.1), lineWidth: 1)
      )
      .environment(\.colorScheme, .dark)
      .fixedSize()
  }

  @ViewBuilder private var content: some View {
    switch model.message {
    case let .strip(strip):
      let item = strip.items[strip.selected]
      let group = strip.group, title = item.title, subtitle = item.subtitle
      let position = strip.hiddenBefore + strip.selected + 1
      let total = strip.hiddenBefore + strip.items.count + strip.hiddenAfter
      HStack(spacing: 8) {
        Text(group).foregroundStyle(hudAccentLight)
        Text("·").foregroundStyle(Color.white.opacity(0.35))
        Text("\(position)/\(total)").foregroundStyle(Color.white.opacity(0.6))
        Text("·").foregroundStyle(Color.white.opacity(0.35))
        Text(subtitle.map { "\(title) — \($0)" } ?? title).foregroundStyle(Color.white)
      }
    case let .noTarget(text):
      Text(text).foregroundStyle(Color.white.opacity(0.5))
    }
  }
}

/// Brief confirmation shown after a global hotkey switch: borderless, non-activating, ignores
/// the mouse, never key. Stays 0.7 s, fades over 0.15 s; a repeated `show` restarts the timer.
@MainActor
final class HudPanel {
  private let panel: NSPanel
  private let model = HudModel()
  private let hosting: NSHostingView<HudView>
  private var hideTask: Task<Void, Never>?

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
    panel.contentView = hosting
    self.panel = panel
    self.hosting = hosting
  }

  /// `frame` (AppKit coordinates) picks the screen; nil falls back to the mouse's screen.
  func show(_ message: HudMessage, frame: CGRect?, hold: Double = 0.7) {
    hideTask?.cancel()
    model.message = message
    hosting.layoutSubtreeIfNeeded()
    let size = hosting.fittingSize
    let visible = screenForFrame(frame)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    panel.setFrame(
      NSRect(
        x: (visible.midX - size.width / 2).rounded(),
        y: (visible.minY + visible.height / 6 - size.height / 2).rounded(),
        width: size.width, height: size.height),
      display: true)
    // Cancel any in-flight fade animation (a plain `alphaValue = 1` can lose to it).
    NSAnimationContext.runAnimationGroup { ctx in
      ctx.duration = 0
      panel.animator().alphaValue = 1
    }
    panel.alphaValue = 1
    // A hidden app's windows stay off screen (e.g. after a hide fallback on closing Settings).
    if NSApp.isHidden { NSApp.unhideWithoutActivation() }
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
}
