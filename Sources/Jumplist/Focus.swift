import AppKit
import ApplicationServices
import os

/// Brings a specific instance (and one of its windows) to the front using private SkyLight calls,
/// following AltTab's approach. Falls back to `NSRunningApplication.activate()`.
enum Focus {
  private typealias SetFrontFn = @convention(c) (
    UnsafeMutablePointer<ProcessSerialNumber>, CGWindowID, UInt32
  ) -> CGError
  private typealias PostEventFn = @convention(c) (
    UnsafeMutablePointer<ProcessSerialNumber>, UnsafeMutablePointer<UInt8>
  ) -> CGError
  private typealias GetWindowFn = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
  // Resolved via dlsym to avoid the deprecation warning on the public declaration.
  private typealias GetProcessForPIDFn = @convention(c) (
    pid_t, UnsafeMutablePointer<ProcessSerialNumber>
  ) -> OSStatus

  private struct Symbols {
    let setFront: SetFrontFn
    let postEvent: PostEventFn
    let getWindow: GetWindowFn
    let getPSN: GetProcessForPIDFn
  }

  private static let log = Logger(subsystem: "local.jumplist.Jumplist", category: "focus")

  @MainActor private static let symbols: Symbols? = {
    let rtldDefault = UnsafeMutableRawPointer(bitPattern: -2)  // RTLD_DEFAULT
    guard let sky = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
      let sf = dlsym(sky, "_SLPSSetFrontProcessWithOptions"),
      let pe = dlsym(sky, "SLPSPostEventRecordTo"),
      let gw = dlsym(rtldDefault, "_AXUIElementGetWindow"),
      let gp = dlsym(rtldDefault, "GetProcessForPID")
    else {
      log.error("SkyLight/AX symbols unavailable; using NSRunningApplication.activate fallback")
      return nil
    }
    return Symbols(
      setFront: unsafeBitCast(sf, to: SetFrontFn.self),
      postEvent: unsafeBitCast(pe, to: PostEventFn.self),
      getWindow: unsafeBitCast(gw, to: GetWindowFn.self),
      getPSN: unsafeBitCast(gp, to: GetProcessForPIDFn.self))
  }()

  @MainActor
  static func activate(pid: Int32) {
    var psn = ProcessSerialNumber()
    guard let s = symbols, s.getPSN(pid, &psn) == noErr else {
      fallback(pid)
      return
    }
    var wid: CGWindowID = 0
    guard let window = targetWindow(pid: pid), s.getWindow(window, &wid) == .success, wid != 0
    else {
      // No AX window (windowless app, or AX unresponsive): bring the process forward without
      // a window (kCPSNoWindows), falling back to NSRunningApplication.activate().
      if s.setFront(&psn, 0, 0x400) != .success { fallback(pid) }
      return
    }
    _ = s.setFront(&psn, wid, 0x200)  // kCPSUserGenerated
    var bytes = [UInt8](repeating: 0, count: 0xf8)
    bytes[0x04] = 0xf8
    bytes[0x3a] = 0x10
    withUnsafeBytes(of: wid) { for i in 0..<4 { bytes[0x3c + i] = $0[i] } }
    for i in 0x20..<0x30 { bytes[i] = 0xff }
    bytes[0x08] = 0x01
    _ = s.postEvent(&psn, &bytes)
    bytes[0x08] = 0x02
    _ = s.postEvent(&psn, &bytes)
    AXUIElementPerformAction(window, kAXRaiseAction as CFString)
  }

  @MainActor
  private static func fallback(_ pid: Int32) {
    NSRunningApplication(processIdentifier: pid)?.activate()
  }

  private static func element(_ el: AXUIElement, _ attr: String) -> AXUIElement? {
    var v: CFTypeRef?
    guard AXUIElementCopyAttributeValue(el, attr as CFString, &v) == .success, let v,
      CFGetTypeID(v) == AXUIElementGetTypeID()
    else { return nil }
    return (v as! AXUIElement)
  }

  private static func isMinimized(_ w: AXUIElement) -> Bool {
    var v: CFTypeRef?
    guard AXUIElementCopyAttributeValue(w, kAXMinimizedAttribute as CFString, &v) == .success else {
      return false
    }
    return (v as? Bool) ?? false
  }

  /// Focused window, else main window, else first window; un-minimizes the first window
  /// when every window is minimized.
  private static func targetWindow(pid: Int32) -> AXUIElement? {
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 0.5)
    var v: CFTypeRef?
    var windows: [AXUIElement] = []
    if AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &v) == .success,
      let arr = v as? [AXUIElement]
    {
      windows = arr
    }
    // Window elements carry their own messaging timeout; bound them too so a hung app cannot
    // stall the main thread for long.
    for w in windows { AXUIElementSetMessagingTimeout(w, 0.5) }
    if let first = windows.first, windows.allSatisfy(isMinimized) {
      AXUIElementSetAttributeValue(first, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
      return first
    }
    let window =
      element(app, kAXFocusedWindowAttribute as String)
      ?? element(app, kAXMainWindowAttribute as String)
      ?? windows.first
    if let window { AXUIElementSetMessagingTimeout(window, 0.5) }
    return window
  }
}
