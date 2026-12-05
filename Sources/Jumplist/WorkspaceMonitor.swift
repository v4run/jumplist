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

  /// Keys of all tracked instances (cheap; no AX calls).
  var runningKeys: [WindowKey] { regularApps().map { WindowKey(pid: $0.processIdentifier) } }

  /// Which instances get their focused-window title fetched (an AX round-trip each).
  enum TitlePolicy {
    /// No AX calls at all (global hotkeys only need PIDs and ordering).
    case none
    /// Only apps with more than one running instance (the overlay's subtitles).
    case duplicates
    /// Every instance.
    case all
  }

  /// Running instances, with window titles fetched according to `titles`.
  func instances(titles: TitlePolicy) -> [Instance] {
    let apps = regularApps()
    func key(_ a: NSRunningApplication) -> String {
      a.bundleIdentifier ?? a.localizedName ?? "pid\(a.processIdentifier)"
    }
    var counts: [String: Int] = [:]
    for a in apps { counts[key(a), default: 0] += 1 }
    return apps.map { a in
      let pid = a.processIdentifier
      let needsTitle: Bool
      switch titles {
      case .none: needsTitle = false
      case .duplicates: needsTitle = (counts[key(a)] ?? 0) > 1
      case .all: needsTitle = true
      }
      return Instance(
        key: WindowKey(pid: pid),
        appName: a.localizedName ?? a.bundleIdentifier ?? "pid \(pid)",
        bundleID: a.bundleIdentifier,
        launchDate: a.launchDate,
        windowTitle: needsTitle ? Self.focusedWindowTitle(pid: pid) : nil)
    }
  }

  /// Frontmost tracked instance, or nil if the frontmost app is Jumplist or non-regular.
  var frontmostKey: WindowKey? {
    guard let app = NSWorkspace.shared.frontmostApplication,
      app.activationPolicy == .regular, app.processIdentifier != ownPID
    else { return nil }
    return WindowKey(pid: app.processIdentifier)
  }

  private static func focusedWindowTitle(pid: Int32) -> String? {
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 0.25)
    var win: CFTypeRef?
    guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &win) == .success,
      let win, CFGetTypeID(win) == AXUIElementGetTypeID()
    else { return nil }
    let window = win as! AXUIElement
    AXUIElementSetMessagingTimeout(window, 0.25)
    var title: CFTypeRef?
    guard AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &title) == .success
    else { return nil }
    return title as? String
  }
}
