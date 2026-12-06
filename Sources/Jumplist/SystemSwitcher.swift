import AppKit
import os

/// The system app switcher (⌘⇥ and ⌘⇧⇥), turned off while Jumplist's overlay chord is ⌘⇥ or a
/// chord is being recorded, the way AltTab does it. The private switch outlives the process, so
/// it is turned back on at every launch that doesn't need it off, on quit, and on SIGTERM/SIGINT;
/// after a crash it stays off until Jumplist runs again or the user logs out.
@MainActor
enum SystemSwitcher {
  private static let log = Logger(subsystem: "local.jumplist.Jumplist", category: "switcher")
  /// ⌘⇥, ⌘⇧⇥.
  private static let hotKeys = [1, 2]
  private static var signalSources: [DispatchSourceSignal] = []

  /// Turns the system switcher on or off (no-op when the private symbol is missing).
  static func setEnabled(_ on: Bool) {
    guard let set = PrivateAPI.setSymbolicHotKeyEnabled else {
      if !on { log.error("CGSSetSymbolicHotKeyEnabled unavailable; the system ⌘⇥ stays on") }
      return
    }
    for id in hotKeys { _ = set(id, on) }
  }

  /// Restores the system switcher when the app quits or is killed with SIGTERM/SIGINT.
  static func restoreOnExit() {
    NotificationCenter.default.addObserver(
      forName: NSApplication.willTerminateNotification, object: nil, queue: .main
    ) { _ in MainActor.assumeIsolated { setEnabled(true) } }
    for sig in [SIGTERM, SIGINT] {
      signal(sig, SIG_IGN)  // handled by the source below
      let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
      source.setEventHandler {
        MainActor.assumeIsolated { setEnabled(true) }
        exit(0)
      }
      source.resume()
      signalSources.append(source)
    }
  }
}
