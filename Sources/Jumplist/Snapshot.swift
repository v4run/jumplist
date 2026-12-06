#if DEBUG
import AppKit
import JumplistCore
import SwiftUI

/// Debug-only: `JUMPLIST_SNAPSHOT=/path/out.png` renders the overlay with fake windows into
/// `out.png` (numbers skip a hidden empty group; one row per flag; focus mark), `out-filter.png`,
/// `out-tag.png` (selected prefill), `out-rename.png`, `out-help.png`, `out-help-nolabels.png` (no jump row), `out-empty.png` (no named
/// groups: first-run hint) `out-wide.png` (8 groups: horizontal scroll), `out-nohints.png` (`key_hints = false`),
/// `out-light.png` / `out-dark.png` (forced appearance), `out-reduced.png` (Reduce Transparency
/// look), `out-prefix.png` (pending `z` label prefix), the switch popup as `out-hud.png` ("other",
/// "+n" both ends, long title, a missing label), `out-hud-strip.png` / `out-hud-strip-light.png`
/// (forced dark / light), `out-hud-strip-nolabels.png`, `out-hud-strip-reduced.png` and
/// `out-hud-none.png`, the list and strip layouts as `out-list.png` / `out-strip.png` (selection deep
/// in "other": scrolled), `out-list-light.png` / `out-strip-light.png` (forced light, selection
/// near the top), `out-strip-tag.png` (prompt in the footer), then exits. Unless named, shots follow the system appearance.
@MainActor
enum Snapshot {
  static func runIfRequested() {
    guard let path = ProcessInfo.processInfo.environment["JUMPLIST_SNAPSHOT"] else { return }
    // Real PIDs (where available) so rows show real icons; titles are fake.
    let pids = NSWorkspace.shared.runningApplications
      .filter { $0.activationPolicy == .regular }.map(\.processIdentifier)
    func pid(_ i: Int) -> Int32 { pids.indices.contains(i) ? pids[i] : Int32(90000 + i) }
    func key(_ i: Int, _ window: UInt32?) -> WindowKey { WindowKey(pid: pid(i), windowID: window) }
    func instance(
      _ i: Int, _ window: UInt32?, _ app: String, _ title: String? = nil, minimized: Bool = false,
      hidden: Bool = false, resolved: Bool = true
    ) -> Instance {
      Instance(
        key: key(i, window), appName: app, launchDate: Date(timeIntervalSince1970: Double(i)),
        windowTitle: title, isMinimized: minimized, isAppHidden: hidden, isResolved: resolved)
    }
    let apps = ["Slack", "Finder", "Notes", "Preview", "Terminal", "Mail", "Calendar", "Maps"]
    let otherInstances = (0..<40).map { n in
      instance(
        1 + n % 6, UInt32(2000 + n), apps[n % apps.count],
        "Window \(n + 1) with a deliberately long title that must truncate at the tail")
    }
    let instances =
      [
        instance(0, 101, "Google Chrome", "New Tab"),
        instance(0, 102, "Google Chrome", "Docs", minimized: true),
        instance(1, 103, "Ghostty", "~/src/api"),
        instance(2, 104, "Slack", "general", hidden: true),
        instance(3, nil, "Xcode"),
        instance(4, 105, "Zoom", "Meeting", resolved: false),
      ] + otherInstances
    var store = GroupStore(groupNames: ["api", "web", "comms"])  // `web` is empty: hidden
    store.tag(key(0, 101), into: "api", alias: "a")
    store.tag(key(0, 102), into: "api", alias: nil)
    store.tag(key(1, 103), into: "api", alias: nil)
    store.tag(key(2, 104), into: "comms", alias: "chat")
    store.tag(key(3, nil), into: "comms", alias: nil)
    store.tag(key(4, 105), into: "comms", alias: nil)
    var book = LabelBook()
    book.sync(store.columns(for: instances).flatMap { $0.items.map(\.key) })
    let columns = labeled(store.columns(for: instances), with: book)
    let groups = store.groupNames
    let focused = key(1, 103)

    let normal = OverlayState(
      columns: columns, groupNames: groups, selecting: otherInstances[35].key, jumpLabels: true)
    var prefix = OverlayState(columns: columns, groupNames: groups, selecting: key(1, 103), jumpLabels: true)
    _ = prefix.handle(.char("z"))
    var filter = OverlayState(columns: columns, groupNames: groups, selecting: nil)
    for ch in "/term" { _ = filter.handle(.char(ch)) }
    var tag = OverlayState(columns: columns, groupNames: groups, selecting: key(0, 101))
    _ = tag.handle(.char("t"))
    // Only "other" visible (no tagged windows): the panel is one column wide, narrower than the
    // tag prompt row. Regression shot for the prompt fields wrapping letter by letter.
    let narrowInstances = Array(instances.prefix(5))
    let narrowColumns = GroupStore(groupNames: []).columns(for: narrowInstances)
    var tagNarrow = OverlayState(
      columns: labeled(narrowColumns, with: book), groupNames: [], selecting: key(1, 103), jumpLabels: true)
    _ = tagNarrow.handle(.char("t"))
    var rename = OverlayState(columns: columns, groupNames: groups, selecting: key(2, 104))
    _ = rename.handle(.char("R"))
    var help = normal
    _ = help.handle(.char("?"))
    var helpNoLabels = OverlayState(columns: columns, groupNames: groups, selecting: key(1, 103), jumpLabels: false)
    _ = helpNoLabels.handle(.char("?"))
    let emptyColumns = GroupStore(groupNames: []).columns(for: Array(instances.prefix(8)))
    let empty = OverlayState(columns: emptyColumns, groupNames: [], selecting: focused)
    var wideStore = GroupStore(groupNames: (1...8).map { "group\($0)" })
    for (n, inst) in otherInstances.prefix(24).enumerated() {
      wideStore.tag(inst.key, into: "group\(n % 8 + 1)", alias: nil)
    }
    let wideColumns = wideStore.columns(for: instances)
    let wide = OverlayState(
      columns: labeled(wideColumns, with: book), groupNames: wideStore.groupNames,
      selecting: otherInstances[7].key, jumpLabels: true)

    // Render through the real panel, so sizing, row windows (`n more`) and the material match
    // the app: the hosting view is laid out on the run loop, then captured with cacheDisplay.
    let base = URL(fileURLWithPath: path)
    let stem = base.deletingPathExtension().path
    // Offscreen renders can't draw Liquid Glass; JUMPLIST_SNAPSHOT_LIVE=<seconds> instead keeps
    // the real (glass) strip on screen that long, for a screen capture, and exits.
    if let live = ProcessInfo.processInfo.environment["JUMPLIST_SNAPSHOT_LIVE"].flatMap(Double.init) {
      let panel = OverlayPanel()
      panel.layout = .strip
      var strip = normal
      strip.layout = .strip
      panel.show(strip, groupNames: groups, focusedKey: focused)
      RunLoop.main.run(until: Date(timeIntervalSinceNow: live))
      exit(0)
    }
    PanelMaterial.useGlass = false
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
      let visible = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
      print(
        "snapshot: wrote \(url.path) (\(rep.pixelsWide)x\(rep.pixelsHigh)); panel \(panel.frame.size), 90% width = \(visible.width * 0.9), 70% height = \(visible.height * 0.7)"
      )
    }
    func shot(_ state: OverlayState, _ groups: [String], _ suffix: String) {
      panel.hide()
      panel.show(state, groupNames: groups, focusedKey: focused)
      capture(URL(fileURLWithPath: suffix.isEmpty ? base.path : stem + "-" + suffix + ".png"))
    }
    shot(normal, groups, "")
    shot(filter, groups, "filter")
    shot(tag, groups, "tag")
    shot(tagNarrow, [], "tag-narrow")
    panel.showHints = false
    shot(tagNarrow, [], "tag-narrow-nohints")
    panel.showHints = true
    shot(rename, groups, "rename")
    shot(help, groups, "help")
    shot(helpNoLabels, groups, "help-nolabels")
    shot(empty, [], "empty")
    shot(wide, wideStore.groupNames, "wide")
    panel.showHints = false
    shot(normal, groups, "nohints")
    panel.showHints = true
    shot(prefix, groups, "prefix")
    panel.appearance = NSAppearance(named: .aqua)
    shot(prefix, groups, "light")
    panel.appearance = NSAppearance(named: .darkAqua)
    shot(prefix, groups, "dark")
    panel.forceReduceTransparency = true
    shot(prefix, groups, "reduced")
    panel.forceReduceTransparency = false
    panel.appearance = nil
    let top = OverlayState(columns: columns, groupNames: groups, selecting: key(1, 103), jumpLabels: true)
    for layout in [OverlayLayout.list, .strip] {
      panel.layout = layout
      var listNormal = normal
      listNormal.layout = layout
      shot(listNormal, groups, layout.rawValue)
      panel.appearance = NSAppearance(named: .aqua)
      var topLayout = top
      topLayout.layout = layout
      shot(topLayout, groups, layout.rawValue + "-light")
      panel.appearance = nil
    }
    shot(tag, groups, "strip-tag")
    // The everyday setup: a few windows, only `other`, no hints, badge or letters, so the icons
    // are full size; then its filter, tag and help states.
    panel.layout = .strip
    panel.showHints = false
    panel.showModeBadge = false
    panel.singleGroupName = false
    var mine = OverlayState(columns: narrowColumns, groupNames: [], selecting: key(1, 103), jumpLabels: false)
    mine.layout = .strip
    shot(mine, [], "mine")
    var mineFilter = mine
    for ch in "/go" { _ = mineFilter.handle(.char(ch)) }
    shot(mineFilter, [], "mine-filter")
    var mineTag = mine
    _ = mineTag.handle(.char("t"))
    shot(mineTag, [], "mine-tag")
    var mineHelp = mine
    _ = mineHelp.handle(.char("?"))
    shot(mineHelp, [], "mine-help")
    panel.showHints = true
    panel.showModeBadge = true
    panel.singleGroupName = true
    // Drag and drop through synthetic mouse events: mid-drag (marker + ghost), then the drop.
    func dragShots(_ layout: OverlayLayout, _ state: OverlayState, _ dragStore: GroupStore, _ insts: [Instance], from: WindowKey,
                   to: WindowKey, firstHalf: Bool, _ suffix: String) {
      var dropped = dragStore
      panel.layout = layout
      var st = state
      st.layout = layout
      panel.onDrop = { key, target in
        let shownKeys = dropped.columns(for: insts).first { dropGroup($0) == target.group }?.items.map(\.key) ?? []
        dropped.place(key, inGroup: target.group, before: target.before, shown: shownKeys)
        print("snapshot: drop \(key.pid)/\(key.windowID ?? 0) into \(target.group ?? "other") before \(target.before.map { "\($0.pid)/\($0.windowID ?? 0)" } ?? "end")")
      }
      panel.hide()
      panel.show(st, groupNames: dragStore.groupNames, focusedKey: focused)
      spin(0.4)
      guard let a = panel.itemFrame(from), let b = panel.itemFrame(to) else {
        return print("snapshot: no frames for drag \(suffix)")
      }
      let target = layout == .strip
        ? CGPoint(x: firstHalf ? b.minX + 6 : b.maxX - 6, y: b.midY)
        : CGPoint(x: b.midX, y: firstHalf ? b.minY + 4 : b.maxY - 4)
      panel.simulateMouse(.leftMouseDown, at: CGPoint(x: a.midX, y: a.midY))
      panel.simulateMouse(.leftMouseDragged, at: CGPoint(x: a.midX + 10, y: a.midY + 10))
      panel.simulateMouse(.leftMouseDragged, at: target)
      capture(URL(fileURLWithPath: stem + "-drag-" + suffix + ".png"))
      panel.simulateMouse(.leftMouseUp, at: target)
      var after = OverlayState(
        columns: labeled(dropped.columns(for: insts), with: book), groupNames: dropped.groupNames,
        selecting: from, jumpLabels: true)
      after.layout = layout
      panel.hide()
      panel.show(after, groupNames: dropped.groupNames, focusedKey: focused)
      capture(URL(fileURLWithPath: stem + "-drop-" + suffix + ".png"))
      panel.onDrop = nil
    }
    let dragBase = OverlayState(columns: columns, groupNames: groups, selecting: key(1, 103), jumpLabels: true)
    // Chrome "New Tab" (api, first) dropped before Slack (comms, first).
    dragShots(.strip, dragBase, store, instances, from: key(0, 101), to: key(2, 104), firstHalf: true, "strip")
    dragShots(.columns, dragBase, store, instances, from: key(0, 101), to: key(2, 104), firstHalf: true, "columns")
    dragShots(.list, dragBase, store, instances, from: key(0, 101), to: key(2, 104), firstHalf: false, "list")
    // The user's setup: one group (other), reorder the first icon to after the third.
    let narrowStore = GroupStore(groupNames: [])
    let narrowState = OverlayState(
      columns: labeled(narrowStore.columns(for: narrowInstances), with: book), groupNames: [], selecting: key(1, 103),
      jumpLabels: true)
    panel.showHints = false
    dragShots(.strip, narrowState, narrowStore, narrowInstances, from: key(0, 101), to: key(2, 104), firstHalf: false, "strip-narrow")
    panel.showHints = true
    panel.layout = .strip
    // The user's setup: strip, only "other", key hints off.
    var stripNarrow = OverlayState(
      columns: labeled(narrowColumns, with: book), groupNames: [], selecting: key(1, 103), jumpLabels: true)
    stripNarrow.layout = .strip
    panel.showHints = false
    shot(stripNarrow, [], "strip-narrow-nohints")
    panel.appearance = NSAppearance(named: .aqua)
    shot(stripNarrow, [], "strip-narrow-light")
    panel.appearance = nil
    // single_group_name = false, mode_badge = false: no header, no bottom line.
    panel.singleGroupName = false
    panel.showModeBadge = false
    shot(stripNarrow, [], "strip-bare")
    panel.layout = .columns
    shot(stripNarrow, [], "columns-bare")
    panel.layout = .list
    shot(stripNarrow, [], "list-bare")
    panel.layout = .strip
    var counting = stripNarrow
    _ = counting.handle(.char("3"))
    shot(counting, [], "strip-bare-count")
    panel.singleGroupName = true
    panel.showModeBadge = true
    var stripHelp = stripNarrow
    _ = stripHelp.handle(.char("?"))
    shot(stripHelp, [], "strip-help")
    panel.showHints = true
    panel.layout = .columns
    panel.hide()
    let hud = HudPanel()
    func hudShot(_ message: HudMessage, _ suffix: String) {
      hud.show(message, frame: nil, hold: 30)
      spin(0.4)
      if let view = hud.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
        view.cacheDisplay(in: view.bounds, to: rep)
        let url = URL(fileURLWithPath: stem + "-" + suffix + ".png")
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        print("snapshot: wrote \(url.path) (\(rep.pixelsWide)x\(rep.pixelsHigh))")
      }
    }
    let stripApps = ["Google Chrome", "Ghostty", "Xcode", "Slack", "Finder", "Notes", "Preview", "Terminal", "Mail"]
    let stripItems = (0..<9).map { n in
      Item(key: key(n % 6, UInt32(3000 + n)), title: stripApps[n], subtitle: n == 1 ? "~/src/api" : "window \(n + 1)",
           label: ["a", "s", "d", "f", "g", "h", "j", "k", "l"][n])
    }
    let short = HudStrip(group: "api", number: 1, items: Array(stripItems.prefix(3)), selected: 1, hiddenBefore: 0, hiddenAfter: 0)
    var long = HudStrip(group: "other", number: nil, items: stripItems, selected: 4, hiddenBefore: 3, hiddenAfter: 5)
    long.items[4].subtitle = "a deliberately long window title that must truncate at the tail of the popup line"
    long.items[6].label = nil
    hudShot(.strip(long), "hud")
    hud.appearance = NSAppearance(named: .darkAqua)
    hudShot(.strip(short), "hud-strip")
    hud.appearance = NSAppearance(named: .aqua)
    hudShot(.strip(short), "hud-strip-light")
    hud.showLabels = false
    hudShot(.strip(short), "hud-strip-nolabels")
    hud.showLabels = true
    hud.forceReduceTransparency = true
    hudShot(.strip(short), "hud-strip-reduced")
    hud.forceReduceTransparency = false
    hud.appearance = nil
    hudShot(.noTarget("No other window in web"), "hud-none")
    hud.hide()
    exit(0)
  }
}
#endif
