import CoreGraphics
import os

/// A keyDown event tap on the session, installed on the main run loop.
/// The handler runs synchronously inside the tap callback: it must only match and return
/// (no AX/IPC). Returning true swallows the event.
final class EventTap {
  private let handler: @Sendable (CGEvent) -> Bool
  private let onDisabled: @Sendable () -> Void
  private var tap: CFMachPort?
  private var source: CFRunLoopSource?
  private static let log = Logger(subsystem: "local.jumplist.Jumplist", category: "eventtap")

  /// `onDisabled` runs (inside the callback) whenever the system disabled the tap; keys typed
  /// while it was off reached other apps, so callers should drop any key-capturing UI.
  init(
    handler: @escaping @Sendable (CGEvent) -> Bool,
    onDisabled: @escaping @Sendable () -> Void = {}
  ) {
    self.handler = handler
    self.onDisabled = onDisabled
  }

  deinit {
    if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
    if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
  }

  /// Returns false if the tap could not be created (e.g. Accessibility not granted).
  func start() -> Bool {
    if tap != nil { return true }
    let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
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
    CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
    CGEvent.tapEnable(tap: port, enable: true)
    tap = port
    source = src
    return true
  }

  private static let callback: CGEventTapCallBack = { _, type, event, refcon in
    guard let refcon else { return Unmanaged.passUnretained(event) }
    let me = Unmanaged<EventTap>.fromOpaque(refcon).takeUnretainedValue()
    switch type {
    case .tapDisabledByTimeout, .tapDisabledByUserInput:
      if let tap = me.tap { CGEvent.tapEnable(tap: tap, enable: true) }
      me.onDisabled()
      EventTap.log.notice("tap re-enabled after \(type == .tapDisabledByTimeout ? "timeout" : "user input")")
      return Unmanaged.passUnretained(event)
    case .keyDown:
      return me.handler(event) ? nil : Unmanaged.passUnretained(event)
    default:
      return Unmanaged.passUnretained(event)
    }
  }
}
