import CoreGraphics
import Foundation
import os

/// A keyDown (plus any extra event types in `mask`) event tap on the session, serviced by a dedicated thread with its own run loop so
/// that slow work on the main thread (AX calls in `Focus.activate`, window-title fetches) can
/// never delay system-wide key delivery.
///
/// The handler runs synchronously on the tap thread inside the callback: it must only match and
/// return (no AX/IPC, no AppKit), hopping to main for any work. Returning true swallows a keyDown;
/// every other event type (e.g. `flagsChanged`) is always passed through, whatever it returns.
///
/// The tap thread is created on the first `start()` and lives for the rest of the process; the
/// thread's closure keeps this object alive, so the callback's unretained `refcon` stays valid.
final class EventTap: @unchecked Sendable {
  private let handler: @Sendable (CGEvent) -> Bool
  private let onDisabled: @Sendable () -> Void
  private let mask: CGEventMask
  private static let log = Logger(subsystem: "local.jumplist.Jumplist", category: "eventtap")

  // Guarded by `lock`. `tap` is read by the callback (tap thread) and written by start/stop.
  private let lock = NSLock()
  /// Serializes start/stop so only one tap thread and one tap are ever created.
  private let lifecycle = NSLock()
  private var runLoop: CFRunLoop?
  private var tap: CFMachPort?
  private var source: CFRunLoopSource?

  /// `onDisabled` runs on the tap thread whenever the system disabled the tap; keys typed while
  /// it was off reached other apps, so callers should drop any key-capturing UI (on main).
  /// `mask` selects the event types delivered to `handler` (keyDown by default).
  init(
    mask: CGEventMask = CGEventMask(1 << CGEventType.keyDown.rawValue),
    handler: @escaping @Sendable (CGEvent) -> Bool,
    onDisabled: @escaping @Sendable () -> Void = {}
  ) {
    self.mask = mask
    self.handler = handler
    self.onDisabled = onDisabled
  }

  /// Creates the tap and attaches it to the tap thread's run loop. Synchronous: returns false if
  /// the tap could not be created (e.g. Accessibility not granted). Safe to call again to retry.
  func start() -> Bool {
    lifecycle.lock()
    defer { lifecycle.unlock() }
    let loop = tapRunLoop()
    lock.lock()
    defer { lock.unlock() }
    if tap != nil { return true }
    guard
      let port = CGEvent.tapCreate(
        tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
        eventsOfInterest: mask, callback: EventTap.callback,
        userInfo: Unmanaged.passUnretained(self).toOpaque())
    else {
      Self.log.error("CGEvent.tapCreate failed")
      return false
    }
    let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
    CFRunLoopAddSource(loop, src, .commonModes)
    CGEvent.tapEnable(tap: port, enable: true)
    CFRunLoopWakeUp(loop)
    tap = port
    source = src
    return true
  }

  /// Removes the tap. The tap thread keeps running (idle) for a later `start()`.
  func stop() {
    lifecycle.lock()
    defer { lifecycle.unlock() }
    lock.lock()
    defer { lock.unlock() }
    guard let port = tap else { return }
    CGEvent.tapEnable(tap: port, enable: false)
    if let source, let runLoop { CFRunLoopRemoveSource(runLoop, source, .commonModes) }
    CFMachPortInvalidate(port)
    tap = nil
    source = nil
  }

  /// The tap thread's run loop, starting the thread on first use. Called under `lifecycle`.
  private func tapRunLoop() -> CFRunLoop {
    lock.lock()
    if let runLoop {
      lock.unlock()
      return runLoop
    }
    lock.unlock()
    let ready = DispatchSemaphore(value: 0)
    let thread = Thread { [self] in
      // A port keeps the run loop alive while no tap source is attached.
      RunLoop.current.add(NSMachPort(), forMode: .default)
      lock.lock()
      runLoop = CFRunLoopGetCurrent()
      lock.unlock()
      ready.signal()
      while true { CFRunLoopRun() }
    }
    thread.name = "Jumplist event tap"
    thread.qualityOfService = .userInteractive
    thread.start()
    ready.wait()
    lock.lock()
    defer { lock.unlock() }
    return runLoop!
  }

  private func currentTap() -> CFMachPort? {
    lock.lock()
    defer { lock.unlock() }
    return tap
  }

  private static let callback: CGEventTapCallBack = { _, type, event, refcon in
    guard let refcon else { return Unmanaged.passUnretained(event) }
    let me = Unmanaged<EventTap>.fromOpaque(refcon).takeUnretainedValue()
    switch type {
    case .tapDisabledByTimeout, .tapDisabledByUserInput:
      if let tap = me.currentTap() { CGEvent.tapEnable(tap: tap, enable: true) }
      me.onDisabled()
      EventTap.log.notice("tap re-enabled after \(type == .tapDisabledByTimeout ? "timeout" : "user input")")
      return Unmanaged.passUnretained(event)
    case .keyDown:
      return me.handler(event) ? nil : Unmanaged.passUnretained(event)
    case .flagsChanged:
      _ = me.handler(event)  // modifier changes are observed, never swallowed
      return Unmanaged.passUnretained(event)
    default:
      return Unmanaged.passUnretained(event)
    }
  }
}
