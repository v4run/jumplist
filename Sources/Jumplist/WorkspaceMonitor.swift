import AppKit

/// What the tracker needs to know about a running regular-policy app.
struct AppInfo: Sendable {
  var pid: Int32
  var name: String
  var bundleID: String?
  var launchDate: Date?
  var isHidden: Bool

  init(_ app: NSRunningApplication) {
    pid = app.processIdentifier
    name = app.localizedName ?? app.bundleIdentifier ?? "pid \(app.processIdentifier)"
    bundleID = app.bundleIdentifier
    launchDate = app.launchDate
    isHidden = app.isHidden
  }
}

/// Reports regular-policy apps (excluding Jumplist itself) launching, terminating and activating,
/// and Space changes, via NSWorkspace notifications. No AX calls.
@MainActor
final class WorkspaceMonitor {
  var onLaunch: ((AppInfo) -> Void)?
  var onTerminate: ((Int32) -> Void)?
  /// A tracked app became frontmost.
  var onActivate: ((AppInfo) -> Void)?
  var onSpaceChange: (() -> Void)?
  /// A tracked app was hidden (true) or unhidden (false).
  var onHiddenChange: ((Int32, Bool) -> Void)?

  private let ownPID = ProcessInfo.processInfo.processIdentifier
  private var observers: [NSObjectProtocol] = []

  func start() {
    guard observers.isEmpty else { return }
    let center = NSWorkspace.shared.notificationCenter
    observe(center, NSWorkspace.didLaunchApplicationNotification) { $0.onLaunch?($1) }
    observe(center, NSWorkspace.didActivateApplicationNotification) { $0.onActivate?($1) }
    // Terminate is reported whatever the app's policy: removing an untracked PID is a no-op.
    observers.append(center.addObserver(
      forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
    ) { [weak self] note in
      let pid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?
        .processIdentifier
      MainActor.assumeIsolated {
        guard let self, let pid, pid != self.ownPID else { return }
        self.onTerminate?(pid)
      }
    })
    observe(center, NSWorkspace.didHideApplicationNotification) { $0.onHiddenChange?($1.pid, true) }
    observe(center, NSWorkspace.didUnhideApplicationNotification) { $0.onHiddenChange?($1.pid, false) }
    observers.append(center.addObserver(
      forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated { self?.onSpaceChange?() }
    })
  }

  /// Delivers `AppInfo` for regular-policy apps other than Jumplist.
  private func observe(
    _ center: NotificationCenter, _ name: Notification.Name,
    _ handler: @escaping @MainActor (WorkspaceMonitor, AppInfo) -> Void
  ) {
    observers.append(center.addObserver(forName: name, object: nil, queue: .main) {
      [weak self] note in
      let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
      let info = app.flatMap { $0.activationPolicy == .regular ? AppInfo($0) : nil }
      MainActor.assumeIsolated {
        guard let self, let info, info.pid != self.ownPID else { return }
        handler(self, info)
      }
    })
  }

  /// Running regular-policy apps other than Jumplist.
  func regularApps() -> [AppInfo] {
    NSWorkspace.shared.runningApplications.filter {
      $0.activationPolicy == .regular && $0.processIdentifier != ownPID && !$0.isTerminated
    }.map(AppInfo.init)
  }

  /// The frontmost app if it is a tracked (regular, not Jumplist) app.
  func frontmostApp() -> AppInfo? {
    guard let app = NSWorkspace.shared.frontmostApplication,
      app.activationPolicy == .regular, app.processIdentifier != ownPID
    else { return nil }
    return AppInfo(app)
  }
}
