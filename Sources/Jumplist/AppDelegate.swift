import AppKit
import ApplicationServices
import ServiceManagement
import JumplistCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
  let configFile = ConfigFile()
  private var statusItem: NSStatusItem?
  private var trustTimer: Timer?
  private var trusted = false
  private let tracker = WindowTracker(workspace: WorkspaceMonitor())
  private var controller: Controller?

  func applicationDidFinishLaunching(_ notification: Notification) {
    configFile.load()
    configFile.onChange = { [weak self] config, fromDisk in
      self?.rebuildMenu()
      self?.controller?.apply(config: config, fromDisk: fromDisk)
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
    menu.addItem(item("Open Config", #selector(openConfig)))
    menu.addItem(item("Reload Config", #selector(reloadConfig)))
    let login = item("Launch at Login", #selector(toggleLogin))
    login.state = SMAppService.mainApp.status == .enabled ? .on : .off
    menu.addItem(login)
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

  @objc private func toggleLogin() {
    let service = SMAppService.mainApp
    do {
      if service.status == .enabled { try service.unregister() } else { try service.register() }
    } catch {
      NSLog("Jumplist: launch-at-login toggle failed: \(error)")
    }
    rebuildMenu()
  }

  @objc private func quit() { NSApp.terminate(nil) }
}
