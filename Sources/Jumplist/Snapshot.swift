#if DEBUG
import AppKit
import JumplistCore
import SwiftUI

/// Debug-only: `JUMPLIST_SNAPSHOT=/path/out.png` renders the overlay with fake columns into
/// `out.png`, `out-filter.png` and `out-tag.png`, exercises panel sizing, then exits.
@MainActor
enum Snapshot {
  static func runIfRequested() {
    guard let path = ProcessInfo.processInfo.environment["JUMPLIST_SNAPSHOT"] else { return }
    // Real PIDs (where available) so rows show real icons; titles are fake.
    let pids = NSWorkspace.shared.runningApplications
      .filter { $0.activationPolicy == .regular }.map(\.processIdentifier)
    func pid(_ i: Int) -> WindowKey { WindowKey(pid: pids.indices.contains(i) ? pids[i] : Int32(90000 + i)) }
    let columns = [
      Column(name: "api", isOther: false, items: [
        Item(key: pid(0), title: "Google Chrome", subtitle: "a", alias: "a"),
        Item(key: pid(1), title: "Ghostty", subtitle: "~/src/api"),
      ]),
      Column(name: "web", isOther: false, items: [
        Item(key: pid(2), title: "Google Chrome", subtitle: "staging", alias: "staging"),
      ]),
      Column(name: "other", isOther: true, items: [
        Item(key: pid(3), title: "Slack"),
        Item(key: pid(4), title: "Finder"),
        Item(key: pid(5), title: "Notes"),
      ]),
    ]
    let groups = ["api", "web"]
    var normal = OverlayState(columns: columns, groupNames: groups, selecting: pid(4))
    _ = normal.handle(.char("3"))
    var filter = OverlayState(columns: columns, groupNames: groups, selecting: nil)
    for ch in "/stag" { _ = filter.handle(.char(ch)) }
    var tag = OverlayState(columns: columns, groupNames: groups, selecting: pid(3))
    for ch in "ta" { _ = tag.handle(.char(ch)) }

    let base = URL(fileURLWithPath: path)
    let stem = base.deletingPathExtension().path
    for (state, url) in [
      (normal, base), (filter, URL(fileURLWithPath: stem + "-filter.png")),
      (tag, URL(fileURLWithPath: stem + "-tag.png")),
    ] {
      let renderer = ImageRenderer(
        content: OverlayView(model: OverlayModel(state: state, groupNames: groups)))
      renderer.scale = 2
      guard let cg = renderer.cgImage,
        let data = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
      else {
        print("snapshot: render failed for \(url.path)")
        continue
      }
      try? data.write(to: url)
      print("snapshot: wrote \(url.path) (\(cg.width)x\(cg.height))")
    }

    // Panel sizing: frames should differ between the full and the filtered state.
    let panel = OverlayPanel()
    panel.show(normal, groupNames: groups)
    print("snapshot: panel frame normal \(panel.frame)")
    panel.update(filter, groupNames: groups)
    print("snapshot: panel frame filter \(panel.frame)")
    panel.update(tag, groupNames: groups)
    print("snapshot: panel frame tag \(panel.frame)")
    panel.hide()
    exit(0)
  }
}
#endif
