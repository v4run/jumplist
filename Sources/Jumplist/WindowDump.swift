#if DEBUG
import AppKit
import Foundation
import JumplistCore

/// Debug-only: `JUMPLIST_DUMP_WINDOWS=/path/out.json` enumerates the windows of every regular app
/// with `WindowTracker.enumerate` and writes `[{pid, app, windowID, title, minimized, fullScreen,
/// hasAX}]` to `out.json`, then exits.
@MainActor
enum WindowDump {
  private struct Entry: Encodable {
    var pid: Int32
    var app: String
    var windowID: UInt32?
    var title: String?
    var minimized: Bool
    var fullScreen: Bool
    var hasAX: Bool

    func encode(to encoder: Encoder) throws {  // explicit nulls so every key is always present
      var c = encoder.container(keyedBy: CodingKeys.self)
      try c.encode(pid, forKey: .pid)
      try c.encode(app, forKey: .app)
      try c.encode(windowID, forKey: .windowID)
      try c.encode(title, forKey: .title)
      try c.encode(minimized, forKey: .minimized)
      try c.encode(fullScreen, forKey: .fullScreen)
      try c.encode(hasAX, forKey: .hasAX)
    }

    enum CodingKeys: String, CodingKey { case pid, app, windowID, title, minimized, fullScreen, hasAX }
  }

  static func runIfRequested() {
    guard let path = ProcessInfo.processInfo.environment["JUMPLIST_DUMP_WINDOWS"] else { return }
    print("dump: AXIsProcessTrusted = \(AXIsProcessTrusted())")
    var entries: [Entry] = []
    for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
      let name = app.localizedName ?? app.bundleIdentifier ?? "?"
      let windows = WindowTracker.enumerate(pid: app.processIdentifier)
      print("dump: \(name) (\(app.processIdentifier)): \(windows.count) window(s)")
      for w in windows {
        entries.append(
          Entry(
            pid: w.key.pid, app: name, windowID: w.key.windowID, title: w.title,
            minimized: w.isMinimized, fullScreen: w.isFullScreen, hasAX: w.element != nil))
      }
    }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    do {
      try encoder.encode(entries).write(to: URL(fileURLWithPath: path))
      print("dump: wrote \(entries.count) window(s) to \(path)")
    } catch {
      print("dump: write failed: \(error)")
      exit(1)
    }
    exit(0)
  }

  /// `JUMPLIST_FOCUS_TEST=<windowID>` (or `<pid>:0` for a windowless app item) focuses that
  /// item with `Focus.activate`, then prints the frontmost app's focused window via AX and exits.
  static func runFocusTestIfRequested() {
    guard let spec = ProcessInfo.processInfo.environment["JUMPLIST_FOCUS_TEST"] else { return }
    let parts = spec.split(separator: ":").compactMap { UInt32($0) }
    var key: WindowKey?
    var window: TrackedWindow?
    if parts.count == 2 {
      key = WindowKey(pid: Int32(parts[0]), windowID: nil)
    } else if let wid = parts.first {
      for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
        if let w = WindowTracker.enumerate(pid: app.processIdentifier).first(where: {
          $0.key.windowID == wid
        }) {
          key = w.key
          window = w
          break
        }
      }
    }
    guard let key else {
      print("focus-test: \(spec) not found")
      exit(1)
    }
    print(
      "focus-test: target pid=\(key.pid) wid=\(key.windowID ?? 0) title=\(window?.title ?? "-")"
        + " minimized=\(window?.isMinimized ?? false) fullScreen=\(window?.isFullScreen ?? false)"
        + " hasAX=\(window?.element != nil)")
    Focus.activate(key, window: window)
    RunLoop.current.run(until: Date().addingTimeInterval(1.5))
    let front = NSWorkspace.shared.frontmostApplication
    let pid = front?.processIdentifier ?? 0
    let axApp = AXUIElementCreateApplication(pid)
    var v: CFTypeRef?
    var wid: CGWindowID = 0
    var title = "-"
    if AXUIElementCopyAttributeValue(axApp, kAXFocusedWindowAttribute as CFString, &v) == .success,
      let v, CFGetTypeID(v) == AXUIElementGetTypeID()
    {
      let el = v as! AXUIElement
      _ = PrivateAPI.axGetWindow?(el, &wid)
      var t: CFTypeRef?
      if AXUIElementCopyAttributeValue(el, kAXTitleAttribute as CFString, &t) == .success {
        title = (t as? String) ?? "-"
      }
    }
    var min = "-"
    if let el = window?.element {
      var m: CFTypeRef?
      if AXUIElementCopyAttributeValue(el, kAXMinimizedAttribute as CFString, &m) == .success {
        min = "\((m as? Bool) ?? false)"
      }
    }
    print(
      "focus-test: frontmost app=\(front?.localizedName ?? "-") pid=\(pid) focusedWindow=\(wid)"
        + " title=\(title) targetMinimizedNow=\(min)")
    exit(wid == (key.windowID ?? wid) && pid == key.pid ? 0 : 2)
  }
}
#endif
