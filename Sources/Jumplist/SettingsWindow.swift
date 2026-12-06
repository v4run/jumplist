import AppKit
import JumplistCore
import ServiceManagement
import SwiftUI

/// The Settings window's `NSWindow`: ⌘W closes it (the app has no main menu to provide that).
private final class SettingsNSWindow: NSWindow {
  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
    if mods == .command, event.charactersIgnoringModifiers == "w" {
      performClose(nil)
      return true
    }
    return super.performKeyEquivalent(with: event)
  }
}

/// Owns the single Settings window. Global hotkeys are paused while it is key (so a chord such
/// as ⌥⇥ reaches the window instead of opening the overlay) and while a field is recording;
/// both pauses end when the window resigns key or closes.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
  let model: SettingsModel
  private let window: NSWindow
  private var centred = false
  /// The app that was frontmost when Settings opened; re-activated when it closes.
  private var previousApp: NSRunningApplication?
  /// Pauses/resumes global hotkeys for a reason; set by the app delegate.
  private let setPaused: (Bool, HotkeyPauseReason) -> Void

  var isKey: Bool { window.isKeyWindow }

  init(
    config: Config, write: @escaping (String, [(key: String, value: String)]) -> Bool,
    openConfig: @escaping () -> Void, setPaused: @escaping (Bool, HotkeyPauseReason) -> Void
  ) {
    model = SettingsModel(config: config, write: write, openConfig: openConfig)
    self.setPaused = setPaused
    window = SettingsNSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 520, height: 580),
      styleMask: [.titled, .closable], backing: .buffered, defer: false)
    super.init()
    window.title = "Jumplist Settings"
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: SettingsView(model: model))
    window.delegate = self
    model.setRecordingPaused = { paused in setPaused(paused, .recording) }
    model.canRecord = { [weak self] in self?.window.isKeyWindow ?? false }
  }

  func show() {
    if !window.isVisible, let front = NSWorkspace.shared.frontmostApplication,
      front.processIdentifier != ProcessInfo.processInfo.processIdentifier
    {
      previousApp = front
    }
    if !centred {
      window.center()
      centred = true
    }
    NSApp.activate()
    window.makeKeyAndOrderFront(nil)
  }

  /// Follows the app's current config (in-app writes and external edits).
  func configChanged(_ config: Config) { model.configChanged(config) }

  func windowDidBecomeKey(_ notification: Notification) {
    setPaused(true, .settingsWindow)
    model.refreshLoginStatus()  // e.g. after approving the login item in System Settings
  }

  func windowDidResignKey(_ notification: Notification) {
    model.endRecording()
    setPaused(false, .settingsWindow)
  }

  func windowWillClose(_ notification: Notification) {
    model.endRecording()
    setPaused(false, .settingsWindow)
    // Hand focus back to the app that was frontmost on open, unless another Jumplist window is
    // still up. Hiding is only the fallback (that app quit): a hidden app's overlay and HUD
    // panels would not show until it is unhidden (they unhide it themselves, just in case).
    let previous = previousApp
    previousApp = nil
    let others = NSApp.windows.contains {
      $0 !== window && $0.isVisible && $0.styleMask.contains(.titled) && !($0 is NSPanel)
    }
    guard !others else { return }
    if let previous, !previous.isTerminated, previous.activate() { return }
    DispatchQueue.main.async { NSApp.hide(nil) }
  }

  #if DEBUG
    /// Renders the window (frame view: title bar and content) into a PNG; it must be on screen.
    /// Glass controls (the tab picker on macOS 26) do not draw through `cacheDisplay`.
    fileprivate func capture(to url: URL) {
      RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))
      guard let view = window.contentView?.superview ?? window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)
      else { return print("settings snapshot: render failed for \(url.path)") }
      view.cacheDisplay(in: view.bounds, to: rep)
      try? rep.representation(using: .png, properties: [:])?.write(to: url)
      print("settings snapshot: wrote \(url.path) (\(rep.pixelsWide)x\(rep.pixelsHigh))")
    }
  #endif
}

#if DEBUG
  /// Debug-only: `JUMPLIST_SETTINGS_SNAPSHOT=/path/out.png` renders the Settings window's
  /// General tab to `out.png`, the same with launch at login awaiting approval and an error
  /// to `out-approval.png`, the Keys tab with a conflict error and a recording field to
  /// `out-keys.png`, direct group keys set to ⌃ (with its warning) to `out-keys-group.png`,
  /// the General tab with a ⇧⇥ overlay chord (hold-to-switch disabled) to `out-nohold.png`,
  /// then exits. Nothing is written to the config.
  @MainActor
  enum SettingsSnapshot {
    static func runIfRequested() {
      guard let path = ProcessInfo.processInfo.environment["JUMPLIST_SETTINGS_SNAPSHOT"] else { return }
      let base = URL(fileURLWithPath: path)
      let stem = base.deletingPathExtension().path
      var config = Config.defaults
      config.ui.keyHints = false
      config.ui.overlayScreen = .mouse
      config.keys[.last] = KeyChord(keyCode: 40, modifiers: [.cmd, .alt])  // non-default: ⟲ enabled
      let settings = SettingsWindowController(
        config: config, write: { _, _ in true }, openConfig: {}, setPaused: { _, _ in })
      settings.show()
      let model = settings.model
      model.recorder.stop()
      settings.capture(to: base)

      model.loginStatus = .requiresApproval
      model.loginError = "The operation couldn’t be completed. (Example error)"
      model.saveError = "Couldn't save to config.toml"
      settings.capture(to: URL(fileURLWithPath: stem + "-approval.png"))

      model.tab = .keys
      model.errors[.nextInGroup] = chordProblem(
        KeyChord(keyCode: 48, modifiers: [.alt]), for: .nextInGroup, in: config.keys)
      model.recording = .prevGroup  // the field's recording look, without a live monitor
      settings.capture(to: URL(fileURLWithPath: stem + "-keys.png"))

      model.recording = nil
      model.errors = [:]
      model.config.groupJump = [.ctrl]  // saved, with the ⌃1–9 warning under the row
      settings.capture(to: URL(fileURLWithPath: stem + "-keys-group.png"))

      model.config.groupJump = nil
      model.tab = .general
      model.loginStatus = .notRegistered
      model.loginError = nil
      model.saveError = nil
      model.config.keys[.overlay] = KeyChord(keyCode: 48, modifiers: [.shift])
      settings.capture(to: URL(fileURLWithPath: stem + "-nohold.png"))
      exit(0)
    }
  }
#endif
