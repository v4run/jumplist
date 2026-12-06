import AppKit
import SwiftUI

/// Shared look for the floating panels (the overlay and the switch popup): a frosted
/// `.hudWindow` material clipped to a continuous rounded rectangle, a hairline border, an
/// opaque fallback under Reduce Transparency, and a short fade-and-scale entrance.
@MainActor
enum PanelMaterial {
  /// Wraps `content` in a frosted material view masked to a continuous rounded rectangle.
  /// Use the result as the panel's `contentView`; `content` fills it.
  static func host(_ content: NSView, cornerRadius: CGFloat) -> NSVisualEffectView {
    let effect = NSVisualEffectView()
    effect.material = .hudWindow
    effect.blendingMode = .behindWindow
    effect.state = .active
    effect.maskImage = roundedMask(radius: cornerRadius)
    effect.wantsLayer = true
    content.frame = effect.bounds
    content.autoresizingMask = [.width, .height]
    effect.addSubview(content)
    return effect
  }

  /// Like `host`, but Liquid Glass (`NSGlassEffectView`, regular style) on macOS 26 and later,
  /// the frosted material before that. Change the corners later with `setCornerRadius`.
  static func hostGlass(_ content: NSView, cornerRadius: CGFloat) -> NSView {
    if #available(macOS 26.0, *), useGlass {
      let glass = NSGlassEffectView()
      glass.style = .regular
      glass.cornerRadius = cornerRadius
      glass.wantsLayer = true
      glass.contentView = content
      return glass
    }
    return host(content, cornerRadius: cornerRadius)
  }

  /// False makes `hostGlass` use the frosted material: debug snapshots render the view offscreen,
  /// where Liquid Glass (drawn by the WindowServer) comes out blank.
  nonisolated(unsafe) static var useGlass = true

  /// Updates the corners of a view made by `hostGlass` (or `host`).
  static func setCornerRadius(_ view: NSView, _ radius: CGFloat) {
    if #available(macOS 26.0, *), let glass = view as? NSGlassEffectView {
      if glass.cornerRadius != radius { glass.cornerRadius = radius }
      return
    }
    if let effect = view as? NSVisualEffectView { effect.maskImage = roundedMask(radius: radius) }
  }

  /// A stretchable mask: the corners are drawn once with SwiftUI's continuous curve, the middle
  /// stretches (`capInsets` cover the whole curve, which reaches past `radius`).
  static func roundedMask(radius: CGFloat) -> NSImage {
    let cap = (radius * 1.6).rounded(.up)
    let side = cap * 2 + 1
    let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
      let path = RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: rect).cgPath
      guard let cg = NSGraphicsContext.current?.cgContext else { return false }
      cg.setFillColor(NSColor.black.cgColor)
      cg.addPath(path)
      cg.fillPath()
      return true
    }
    image.capInsets = NSEdgeInsets(top: cap, left: cap, bottom: cap, right: cap)
    image.resizingMode = .stretch
    return image
  }

  /// System Reduce Transparency setting.
  static var reduceTransparency: Bool {
    NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
  }

  /// Fades `panel` in from 0 and scales `view` from 0.97 to 1 about its centre over 0.12 s
  /// (fade only under Reduce Motion). Call after the panel is sized, before ordering it front.
  static func animateIn(_ panel: NSPanel, view: NSView) {
    panel.alphaValue = 0
    NSAnimationContext.runAnimationGroup { context in
      context.duration = 0.12
      context.timingFunction = CAMediaTimingFunction(name: .easeOut)
      panel.animator().alphaValue = 1
    }
    guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let layer = view.layer else { return }
    let b = view.bounds
    var from = CATransform3DMakeTranslation(b.midX, b.midY, 0)
    from = CATransform3DScale(from, 0.97, 0.97, 1)
    from = CATransform3DTranslate(from, -b.midX, -b.midY, 0)
    let scale = CABasicAnimation(keyPath: "transform")
    scale.fromValue = NSValue(caTransform3D: from)
    scale.toValue = NSValue(caTransform3D: CATransform3DIdentity)
    scale.duration = 0.12
    scale.timingFunction = CAMediaTimingFunction(name: .easeOut)
    layer.add(scale, forKey: "jumplist.scaleIn")
  }
}

/// The panel chrome drawn in SwiftUI on top of the material: an opaque window background under
/// Reduce Transparency, and a hairline border.
struct PanelChrome: ViewModifier {
  let cornerRadius: CGFloat
  let reduceTransparency: Bool

  func body(content: Content) -> some View {
    let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    content
      .background {
        if reduceTransparency { shape.fill(Color(nsColor: .windowBackgroundColor)) }
      }
      .overlay(shape.strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))
  }
}

extension View {
  func panelChrome(cornerRadius: CGFloat, reduceTransparency: Bool) -> some View {
    modifier(PanelChrome(cornerRadius: cornerRadius, reduceTransparency: reduceTransparency))
  }
}

extension Color {
  /// Accent-coloured text and marks on the panel material: the system accent in light mode,
  /// lifted toward white in dark mode so small text (label chips, the current group's name)
  /// stays readable on the dark material.
  static let accentText = Color(
    nsColor: NSColor(name: nil) { appearance in
      let accent = NSColor.controlAccentColor
      guard appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua else { return accent }
      return accent.blended(withFraction: 0.45, of: .white) ?? accent
    })
}
