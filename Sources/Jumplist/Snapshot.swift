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
    func pid(_ i: Int) -> Int32 { pids.indices.contains(i) ? pids[i] : Int32(90000 + i) }
    func key(_ i: Int, _ window: UInt32) -> WindowKey { WindowKey(pid: pid(i), windowID: window) }
    let chrome = 0
    // 40-item "other": one app's windows cycling over a few real PIDs for icons.
    let apps = ["Slack", "Finder", "Notes", "Preview", "Terminal", "Mail", "Calendar", "Maps"]
    let otherItems = (0..<40).map { n in
      Item(
        key: key(1 + n % 6, UInt32(2000 + n)), title: apps[n % apps.count],
        subtitle: "Window \(n + 1) with a deliberately long title that must truncate at the tail")
    }
    let columns = [
      Column(name: "api", isOther: false, items: [
        Item(key: key(chrome, 101), title: "Google Chrome", subtitle: "New Tab #1", alias: "a"),
        Item(key: key(chrome, 102), title: "Google Chrome", subtitle: "New Tab #2"),
        Item(key: key(1, 103), title: "Ghostty", subtitle: "~/src/api"),
      ]),
      Column(name: "web", isOther: false, items: [
        Item(key: key(chrome, 104), title: "Google Chrome", subtitle: "staging", alias: "staging"),
      ]),
      Column(name: "other", isOther: true, items: otherItems),
    ]
    let groups = ["api", "web"]
    let normal = OverlayState(columns: columns, groupNames: groups, selecting: otherItems[35].key)
    var filter = OverlayState(columns: columns, groupNames: groups, selecting: nil)
    for ch in "/new" { _ = filter.handle(.char(ch)) }
    var tag = OverlayState(columns: columns, groupNames: groups, selecting: key(chrome, 101))
    for ch in "ta" { _ = tag.handle(.char(ch)) }

    // ImageRenderer draws ScrollView content as empty, so render through the real panel: the
    // hosting view is laid out and scrolled on the run loop, then captured with cacheDisplay.
    let base = URL(fileURLWithPath: path)
    let stem = base.deletingPathExtension().path
    let panel = OverlayPanel()
    func spin(_ seconds: Double) {
      RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
    }
    func capture(_ url: URL) {
      spin(0.4)
      guard let view = panel.contentView,
        let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)
      else { return print("snapshot: render failed for \(url.path)") }
      view.cacheDisplay(in: view.bounds, to: rep)
      guard let data = rep.representation(using: .png, properties: [:]) else {
        return print("snapshot: encode failed for \(url.path)")
      }
      try? data.write(to: url)
      let screenH = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame.height
      print("snapshot: wrote \(url.path) (\(rep.pixelsWide)x\(rep.pixelsHigh)); panel \(panel.frame.size), 80% of screen = \(screenH * 0.8)")
    }
    panel.show(normal, groupNames: groups)
    capture(base)
    panel.update(filter, groupNames: groups)
    capture(URL(fileURLWithPath: stem + "-filter.png"))
    panel.update(tag, groupNames: groups)
    capture(URL(fileURLWithPath: stem + "-tag.png"))
    panel.hide()
    exit(0)
  }
}
#endif
