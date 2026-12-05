import AppKit

MainActor.assumeIsolated {
  let app = NSApplication.shared
  #if DEBUG
    Snapshot.runIfRequested()
    SettingsSnapshot.runIfRequested()
    WindowDump.runIfRequested()
    WindowDump.runFocusTestIfRequested()
  #endif
  let delegate = AppDelegate()
  app.delegate = delegate
  app.setActivationPolicy(.accessory)
  app.run()
}
