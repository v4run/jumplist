import AppKit

/// The menu-bar glyph: two windows, the front one flicked forward. A template image, so the menu bar tints it.
enum MenuBarIcon {
  @MainActor static func image(unavailable: Bool) -> NSImage {
    let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
      // Flipped: origin top-left, y down, matching the 18-unit design grid.
      NSColor.black.withAlphaComponent(0.45).setFill()
      NSBezierPath(roundedRect: NSRect(x: 1, y: 7, width: 10.5, height: 8), xRadius: 1.8, yRadius: 1.8).fill()

      NSGraphicsContext.saveGraphicsState()
      let t = NSAffineTransform()
      t.translateX(by: 11, yBy: 7)
      t.rotate(byDegrees: 16)
      t.translateX(by: -11, yBy: -7)
      t.concat()
      NSColor.black.setFill()
      NSBezierPath(roundedRect: NSRect(x: 6, y: 2.5, width: 10.5, height: 8), xRadius: 1.8, yRadius: 1.8).fill()
      NSGraphicsContext.restoreGraphicsState()

      if unavailable {
        // Clear a thin channel under the slash so it reads over the windows, then draw it.
        let slash = NSBezierPath()
        slash.move(to: NSPoint(x: 2, y: 16))
        slash.line(to: NSPoint(x: 16, y: 2))
        slash.lineCapStyle = .round
        NSGraphicsContext.current?.compositingOperation = .clear
        slash.lineWidth = 3.6
        slash.stroke()
        NSGraphicsContext.current?.compositingOperation = .sourceOver
        NSColor.black.setStroke()
        slash.lineWidth = 1.6
        slash.stroke()
      }
      return true
    }
    image.isTemplate = true
    image.accessibilityDescription = unavailable ? "Jumplist: hotkeys unavailable" : "Jumplist"
    return image
  }
}
