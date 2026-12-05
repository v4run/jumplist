import AppKit
import JumplistCore

/// Captures key presses for the Settings window's shortcut fields through local `NSEvent`
/// monitors. While active, every keyDown is consumed (so chords such as ⌘Q or ⌘W never reach
/// a key equivalent) and any mouse-down ends recording (the click itself still goes through).
///
/// `stop()` is the single exit: it removes the monitors and runs the `onEnd` given to `start`
/// exactly once, which is where callers undo whatever they did on start (e.g. resume hotkeys).
@MainActor
final class KeyRecorder {
  private var keyMonitor: Any?
  private var mouseMonitor: Any?
  private var onEnd: (() -> Void)?

  var isActive: Bool { keyMonitor != nil }

  /// Starts recording (ending any recording in progress first). `onKey` gets each keyDown and
  /// returns true to end recording.
  func start(onKey: @escaping @MainActor (NSEvent) -> Bool, onEnd: @escaping @MainActor () -> Void) {
    stop()
    self.onEnd = onEnd
    // Local monitors run on main; the event stays there (NSEvent is not Sendable).
    keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
      nonisolated(unsafe) let event = event
      let consumed = MainActor.assumeIsolated { () -> Bool in
        guard let self, self.isActive else { return false }
        if !event.isARepeat, onKey(event) { self.stop() }
        return true
      }
      return consumed ? nil : event
    }
    mouseMonitor = NSEvent.addLocalMonitorForEvents(
      matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
    ) { [weak self] event in
      MainActor.assumeIsolated { self?.stop() }
      return event
    }
  }

  /// Ends recording, if active: removes the monitors and runs `onEnd`. Safe to call repeatedly.
  func stop() {
    if let m = keyMonitor { NSEvent.removeMonitor(m) }
    if let m = mouseMonitor { NSEvent.removeMonitor(m) }
    keyMonitor = nil
    mouseMonitor = nil
    let end = onEnd
    onEnd = nil
    end?()
  }

  /// The chord a keyDown represents (⌘⌥⌃⇧ only; Caps Lock, Fn and the numeric-pad flag are
  /// ignored).
  static func chord(for event: NSEvent) -> KeyChord {
    let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
    var mods: Set<Modifier> = []
    if flags.contains(.command) { mods.insert(.cmd) }
    if flags.contains(.option) { mods.insert(.alt) }
    if flags.contains(.control) { mods.insert(.ctrl) }
    if flags.contains(.shift) { mods.insert(.shift) }
    return KeyChord(keyCode: event.keyCode, modifiers: mods)
  }
}
