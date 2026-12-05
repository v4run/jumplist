import AppKit
import ApplicationServices
import JumplistCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
  let configFile = ConfigFile()
  private var statusItem: NSStatusItem?
  private var trustTimer: Timer?
  private var trusted = false
  private let tracker = WindowTracker(workspace: WorkspaceMonitor())
  private var controller: Controller?
  private var settings: SettingsWindowController?

  func applicationDidFinishLaunching(_ notification: Notification) {
    configFile.load()
    configFile.onChange = { [weak self] config, fromDisk in
      self?.rebuildMenu()
      self?.controller?.apply(config: config, fromDisk: fromDisk)
      self?.settings?.configChanged(config)
    }
    configFile.startWatching()

    statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

    let opts = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
    trusted = AXIsProcessTrustedWithOptions(opts)
    rebuildMenu()
    if trusted { startController() } else { startTrustPolling() }
  }

  private func startTrustPolling() {
    trustTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self else { return }
        if AXIsProcessTrusted() {
          self.trusted = true
          self.trustTimer?.invalidate()
          self.trustTimer = nil
          self.rebuildMenu()
          self.startController()
        }
      }
    }
  }

  private func startController() {
    guard controller == nil else { return }
    let c = Controller(tracker: tracker, configFile: configFile)
    c.onHotkeysAvailabilityChange = { [weak self] in self?.rebuildMenu() }
    c.isSettingsKey = { [weak self] in self?.settings?.isKey ?? false }
    if settings?.isKey == true { c.setHotkeysPaused(true, reason: .settingsWindow) }
    controller = c
    rebuildMenu()
  }

  /// Normal icon, or a warning variant while Accessibility is missing or hotkeys are unavailable.
  private func updateIcon() {
    let degraded = !trusted || controller?.hotkeysAvailable == false
    let image =
      degraded
      ? (NSImage(systemSymbolName: "rectangle.split.3x1.slash", accessibilityDescription: "Jumplist: hotkeys unavailable")
        ?? NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: "Jumplist: hotkeys unavailable"))
      : NSImage(systemSymbolName: "rectangle.split.3x1", accessibilityDescription: "Jumplist")
    statusItem?.button?.image = image
  }

  private func rebuildMenu() {
    updateIcon()
    let menu = NSMenu()
    if trusted {
      let i = NSMenuItem(title: "Accessibility: Granted", action: nil, keyEquivalent: "")
      i.isEnabled = false
      menu.addItem(i)
    } else {
      menu.addItem(item("Accessibility: Not granted — Open Settings…", #selector(openAccessibility)))
    }
    if let controller, !controller.hotkeysAvailable {
      menu.addItem(item("Hotkeys: unavailable — check Accessibility", #selector(openAccessibility)))
    }
    let warnings = configFile.warnings
    if !warnings.isEmpty {
      let w = NSMenuItem(title: "Config: \(warnings.count) warnings", action: nil, keyEquivalent: "")
      let sub = NSMenu()
      for text in warnings {
        let s = NSMenuItem(title: text, action: nil, keyEquivalent: "")
        s.isEnabled = false
        sub.addItem(s)
      }
      w.submenu = sub
      menu.addItem(w)
    }
    menu.addItem(.separator())
    menu.addItem(item("Settings…", #selector(openSettings), key: ","))
    menu.addItem(item("Open Config", #selector(openConfig)))
    menu.addItem(item("Reload Config", #selector(reloadConfig)))
    menu.addItem(.separator())
    menu.addItem(item("Quit Jumplist", #selector(quit), key: "q"))
    statusItem?.menu = menu
  }

  private func item(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
    let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
    i.target = self
    return i
  }

  @objc private func openAccessibility() {
    if let url = URL(
      string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    {
      NSWorkspace.shared.open(url)
    }
  }

  @objc private func openConfig() { NSWorkspace.shared.open(ConfigFile.url) }

  @objc private func reloadConfig() {
    configFile.reload()
    rebuildMenu()
  }

  @objc private func openSettings() {
    if settings == nil {
      settings = SettingsWindowController(
        config: configFile.config,
        write: { [weak self] section, values in
          self?.configFile.writeSettings(section: section, values: values) ?? false
        },
        openConfig: { [weak self] in self?.openConfig() },
        setPaused: { [weak self] paused, reason in
          self?.controller?.setHotkeysPaused(paused, reason: reason)
        })
    }
    settings?.configChanged(configFile.config)
    settings?.show()
  }

  @objc private func quit() { NSApp.terminate(nil) }
}
