#if DEBUG
import AppKit
import Foundation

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
}
#endif
