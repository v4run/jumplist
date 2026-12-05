import AppKit
import ApplicationServices
import JumplistCore
import os

/// Brings one exact window (or a windowless app) to the front using private SkyLight calls,
/// following AltTab's approach. Works across Spaces, including full-screen Spaces: SkyLight
/// switches to the window's Space. Falls back to `NSRunningApplication.activate()`.
enum Focus {
  private struct Symbols {
    let setFront: PrivateAPI.SetFrontProcessFn
    let postEvent: PrivateAPI.PostEventRecordToFn
    let getPSN: PrivateAPI.GetProcessForPIDFn
  }

  private static let log = Logger(subsystem: "local.jumplist.Jumplist", category: "focus")

  /// Bound on each AX write so a hung app cannot stall the (user-initiated) switch for long.
  private static let axTimeout: Float = 0.5

  @MainActor private static let symbols: Symbols? = {
    guard let sf = PrivateAPI.setFrontProcess,
      let pe = PrivateAPI.postEventRecordTo,
      let gp = PrivateAPI.getProcessForPID
    else {
      log.error("SkyLight symbols unavailable; using NSRunningApplication.activate fallback")
      return nil
    }
    return Symbols(setFront: sf, postEvent: pe, getPSN: gp)
  }()

  /// Switches to `key`: the window with `key.windowID`, or the app itself when it is nil.
  /// `window` is the tracker's cached entry; its AX element (if resolved) is un-minimized and
  /// raised. A window without an element (unresolved, e.g. on a full-screen Space) is switched
  /// to by SkyLight alone.
  /// Sends the app a reopen request, as clicking its Dock icon does, by asking LaunchServices to
  /// open the already-running app; most apps answer by showing their main window. Only done when
  /// this is the bundle's sole running instance: LaunchServices can't target one of several
  /// (e.g. Chrome profiles run as separate processes), and an Apple Event aimed at one pid would
  /// need the Automation permission. Returns false when it didn't try, so the caller activates.
  @MainActor
  private static func reopen(_ app: NSRunningApplication) -> Bool {
    guard let id = app.bundleIdentifier, let url = app.bundleURL,
      NSRunningApplication.runningApplications(withBundleIdentifier: id).count == 1
    else { return false }
    if app.isHidden { app.unhide() }
    let config = NSWorkspace.OpenConfiguration()
    config.activates = true
    NSWorkspace.shared.openApplication(at: url, configuration: config) { _, error in
      if let error { log.error("reopen failed: \(error.localizedDescription)") }
    }
    return true
  }

  /// `reopen` (windowless items only) also asks the app to show a window: see `reopen(_:)`.
  @MainActor
  static func activate(_ key: WindowKey, window: TrackedWindow?, reopen: Bool = false) {
    if reopen, key.windowID == nil, let app = NSRunningApplication(processIdentifier: key.pid),
      Self.reopen(app)
    {
      return
    }
    let app = NSRunningApplication(processIdentifier: key.pid)
    if let app, app.isHidden { app.unhide() }
    let element = window?.element
    if let element { AXUIElementSetMessagingTimeout(element, axTimeout) }

    var psn = ProcessSerialNumber()
    guard let s = symbols, s.getPSN(key.pid, &psn) == noErr else {
      app?.activate()
      if let element { restore(element) }
      return
    }
    guard let wid = key.windowID else {
      // Windowless app item: bring the process forward without a window (kCPSNoWindows).
      if s.setFront(&psn, 0, 0x400) != .success { app?.activate() }
      return
    }
    if s.setFront(&psn, wid, 0x200) != .success {  // kCPSUserGenerated
      log.error("setFront failed for window \(wid); falling back")
      app?.activate()
    }
    postKeyWindowEvents(s, &psn, wid)
    if let element { restore(element) }
  }

  /// The two key-window event records (byte layout from AltTab) that make `wid` the key window.
  @MainActor
  private static func postKeyWindowEvents(
    _ s: Symbols, _ psn: inout ProcessSerialNumber, _ wid: CGWindowID
  ) {
    var bytes = [UInt8](repeating: 0, count: 0xf8)
    bytes[0x04] = 0xf8
    bytes[0x3a] = 0x10
    withUnsafeBytes(of: wid) { for i in 0..<4 { bytes[0x3c + i] = $0[i] } }
    for i in 0x20..<0x30 { bytes[i] = 0xff }
    bytes[0x08] = 0x01
    _ = s.postEvent(&psn, &bytes)
    bytes[0x08] = 0x02
    _ = s.postEvent(&psn, &bytes)
  }

  /// Un-minimizes `element` (read live: the cached flag may be stale) and raises it.
  private static func restore(_ element: AXUIElement) {
    var v: CFTypeRef?
    if AXUIElementCopyAttributeValue(element, kAXMinimizedAttribute as CFString, &v) == .success,
      (v as? Bool) == true
    {
      AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
    }
    AXUIElementPerformAction(element, kAXRaiseAction as CFString)
  }
}
