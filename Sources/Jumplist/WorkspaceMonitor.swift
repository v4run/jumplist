import AppKit
import ApplicationServices
import JumplistCore

/// Tracks running regular-policy apps (excluding Jumplist itself) via NSWorkspace notifications.
@MainActor
final class WorkspaceMonitor {
  /// Fired when the set of running instances may have changed (launch, terminate).
  var onChange: (() -> Void)?
  /// Fired when a tracked instance becomes frontmost.
  var onActivate: ((Int32) -> Void)?

  private let ownPID = ProcessInfo.processInfo.processIdentifier
  private var observers: [NSObjectProtocol] = []

  func start() {
    guard observers.isEmpty else { return }
    let center = NSWorkspace.shared.notificationCenter
    for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
      observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
        MainActor.assumeIsolated { self?.onChange?() }
      })
    }
    observers.append(center.addObserver(
      forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
    ) { [weak self] note in
      let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
      let pid = app?.processIdentifier
      let regular = app?.activationPolicy == .regular
      MainActor.assumeIsolated {
        guard let self, let pid, regular, pid != self.ownPID else { return }
        self.onActivate?(pid)
      }
    })
  }

  private func regularApps() -> [NSRunningApplication] {
    NSWorkspace.shared.runningApplications.filter {
      $0.activationPolicy == .regular && $0.processIdentifier != ownPID && !$0.isTerminated
    }
  }

  /// PIDs of all tracked instances (cheap; no AX calls).
  var runningPIDs: Set<Int32> { Set(regularApps().map(\.processIdentifier)) }

  /// Running instances. With `dupesOnly` true, window titles are fetched (via AX) only for apps
  /// that have more than one running instance; with false, titles are fetched for every instance.
  func instances(withTitlesFor dupesOnly: Bool) -> [Instance] {
    let apps = regularApps()
    func key(_ a: NSRunningApplication) -> String {
      a.bundleIdentifier ?? a.localizedName ?? "pid\(a.processIdentifier)"
    }
    var counts: [String: Int] = [:]
    for a in apps { counts[key(a), default: 0] += 1 }
    return apps.map { a in
      let pid = a.processIdentifier
      let needsTitle = !dupesOnly || (counts[key(a)] ?? 0) > 1
      return Instance(
        pid: pid,
        appName: a.localizedName ?? a.bundleIdentifier ?? "pid \(pid)",
        bundleID: a.bundleIdentifier,
        launchDate: a.launchDate,
        windowTitle: needsTitle ? Self.focusedWindowTitle(pid: pid) : nil)
    }
  }

  /// Frontmost tracked instance, or nil if the frontmost app is Jumplist or non-regular.
  var frontmostPID: Int32? {
    guard let app = NSWorkspace.shared.frontmostApplication,
      app.activationPolicy == .regular, app.processIdentifier != ownPID
    else { return nil }
    return app.processIdentifier
  }

  private static func focusedWindowTitle(pid: Int32) -> String? {
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 0.25)
    var win: CFTypeRef?
    guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &win) == .success,
      let win, CFGetTypeID(win) == AXUIElementGetTypeID()
    else { return nil }
    var title: CFTypeRef?
    guard AXUIElementCopyAttributeValue(win as! AXUIElement, kAXTitleAttribute as CFString, &title) == .success
    else { return nil }
    return title as? String
  }
}
