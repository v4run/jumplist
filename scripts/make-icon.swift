// Usage: swift scripts/make-icon.swift <outdir>
// Writes light-1024.png and dark-1024.png: the "flick" icon. Geometry is a 128-unit canvas.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
  CGColor(
    colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
    components: [CGFloat((hex >> 16) & 255) / 255, CGFloat((hex >> 8) & 255) / 255, CGFloat(hex & 255) / 255, a])!
}

struct Palette {
  let bg0, bg1, back, mid, front, titlebar: UInt32
  let line: UInt32
  let lineAlpha: CGFloat
}
let light = Palette(bg0: 0xffffff, bg1: 0xdde2ec, back: 0xb9c0cf, mid: 0x8d95a8, front: 0x262a35, titlebar: 0x3a3f4d, line: 0x262a35, lineAlpha: 0.35)
let dark = Palette(bg0: 0x2c2f3a, bg1: 0x121318, back: 0x3a3f50, mid: 0x9aa1b3, front: 0xe9ecf3, titlebar: 0xc9cfdc, line: 0xe9ecf3, lineAlpha: 0.5)

func roundRect(_ c: CGContext, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat, _ color: CGColor) {
  c.setFillColor(color)
  c.addPath(CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: r, cornerHeight: r, transform: nil))
  c.fillPath()
}

func render(_ p: Palette, classic: Bool = false, to url: URL) {
  let size = 1024
  let cs = CGColorSpace(name: CGColorSpace.sRGB)!
  let c = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  if classic {
    // Classic (pre-macOS 26) icon grid: 824x824 rounded tile centred in the 1024 canvas, transparent margin.
    c.addPath(CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 185, cornerHeight: 185, transform: nil))
    c.clip()
    c.translateBy(x: 100, y: 100)
    c.scaleBy(x: 824.0 / 1024, y: 824.0 / 1024)
  }
  // SVG-style space: origin top-left, y down, 128 units.
  c.translateBy(x: 0, y: CGFloat(size))
  c.scaleBy(x: CGFloat(size) / 128, y: -CGFloat(size) / 128)

  let g = CGGradient(colorsSpace: cs, colors: [rgb(p.bg0), rgb(p.bg1)] as CFArray, locations: [0, 1])!
  c.drawLinearGradient(g, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 128, y: 128), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])

  roundRect(c, 18, 44, 80, 62, 9, rgb(p.back))
  roundRect(c, 22, 40, 80, 62, 9, rgb(p.mid))

  c.saveGState()
  c.translateBy(x: 40, y: 24)
  c.rotate(by: 14 * .pi / 180)
  roundRect(c, 0, 0, 80, 62, 9, rgb(p.front))
  // Titlebar: top corners rounded 9, flat bottom at y=15.
  c.setFillColor(rgb(p.titlebar))
  c.move(to: CGPoint(x: 9, y: 0))
  c.addLine(to: CGPoint(x: 71, y: 0))
  c.addArc(tangent1End: CGPoint(x: 80, y: 0), tangent2End: CGPoint(x: 80, y: 9), radius: 9)
  c.addLine(to: CGPoint(x: 80, y: 15))
  c.addLine(to: CGPoint(x: 0, y: 15))
  c.addLine(to: CGPoint(x: 0, y: 9))
  c.addArc(tangent1End: CGPoint(x: 0, y: 0), tangent2End: CGPoint(x: 9, y: 0), radius: 9)
  c.closePath()
  c.fillPath()
  for (cx, hex) in [(10.0, 0xff5f57), (18.0, 0xfebc2e), (26.0, 0x28c840)] as [(CGFloat, UInt32)] {
    c.setFillColor(rgb(hex))
    c.fillEllipse(in: CGRect(x: cx - 2.8, y: 7.5 - 2.8, width: 5.6, height: 5.6))
  }
  c.restoreGState()

  // Motion lines.
  c.setStrokeColor(rgb(p.line, p.lineAlpha))
  c.setLineWidth(3)
  c.setLineCap(.round)
  c.move(to: CGPoint(x: 22, y: 30)); c.addLine(to: CGPoint(x: 32, y: 30))
  c.move(to: CGPoint(x: 18, y: 38)); c.addLine(to: CGPoint(x: 30, y: 38))
  c.strokePath()

  let img = c.makeImage()!
  let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
  CGImageDestinationAddImage(dest, img, nil)
  guard CGImageDestinationFinalize(dest) else { fatalError("write failed: \(url.path)") }
}

guard CommandLine.arguments.count == 2 else {
  FileHandle.standardError.write(Data("usage: swift scripts/make-icon.swift <outdir>\n".utf8))
  exit(2)
}
let out = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
render(light, to: out.appendingPathComponent("light-1024.png"))
render(dark, to: out.appendingPathComponent("dark-1024.png"))
render(light, classic: true, to: out.appendingPathComponent("light-classic-1024.png"))
