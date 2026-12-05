import Foundation
import os
import JumplistCore

@MainActor
final class ConfigFile {
  /// `JUMPLIST_CONFIG_PATH` overrides the location (for testing only).
  static let url: URL = {
    if let p = ProcessInfo.processInfo.environment["JUMPLIST_CONFIG_PATH"] {
      return URL(fileURLWithPath: p)
    }
    return FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent(".config/jumplist/config.toml")
  }()

  private(set) var config: Config = .defaults
  private(set) var warnings: [String] = []
  /// Called with the new config; `fromDisk` is false for an in-app `writeSetting` (whose
  /// groups already match memory, so group state and undo must be left alone).
  var onChange: ((Config, _ fromDisk: Bool) -> Void)?

  private var dirSource: DispatchSourceFileSystemObject?
  private var fileSource: DispatchSourceFileSystemObject?
  private var debounce: DispatchWorkItem?
  private var suppressUntil: Date = .distantPast
  private let log = Logger(subsystem: "local.jumplist.Jumplist", category: "config")

  /// Returns nil when the file exists but cannot be read.
  private func readText() -> String? {
    do {
      return try String(contentsOf: Self.url, encoding: .utf8)
    } catch {
      if !FileManager.default.fileExists(atPath: Self.url.path) { return "" }
      log.error("Failed to read config: \(error.localizedDescription)")
      return nil
    }
  }

  /// Reads the file (creating it with defaults if missing) and updates `config`/`warnings`.
  func load() {
    let fm = FileManager.default
    let dir = Self.url.deletingLastPathComponent()
    try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
    if !fm.fileExists(atPath: Self.url.path) {
      try? defaultConfigText().write(to: Self.url, atomically: true, encoding: .utf8)
    }
    guard let text = readText() else { return }
    let parsed = parseConfig(text)
    config = parsed.config
    warnings = parsed.warnings
  }

  /// Watches the parent directory (atomic saves) and the file itself (in-place saves), debounced 200 ms.
  func startWatching() {
    guard dirSource == nil else { return }
    let dir = Self.url.deletingLastPathComponent()
    let fd = open(dir.path, O_EVTONLY)
    guard fd >= 0 else { return }
    let src = DispatchSource.makeFileSystemObjectSource(
      fileDescriptor: fd, eventMask: .write, queue: .main)
    src.setEventHandler { [weak self] in
      MainActor.assumeIsolated { self?.fsEvent() }
    }
    src.setCancelHandler { close(fd) }
    src.resume()
    dirSource = src
    armFileSource()
  }

  /// (Re)opens a source on the config file itself; the old inode may have been replaced or deleted.
  private func armFileSource() {
    fileSource?.cancel()
    fileSource = nil
    let fd = open(Self.url.path, O_EVTONLY)
    guard fd >= 0 else { return }
    let src = DispatchSource.makeFileSystemObjectSource(
      fileDescriptor: fd, eventMask: [.write, .extend, .delete, .rename], queue: .main)
    src.setEventHandler { [weak self] in
      MainActor.assumeIsolated { self?.fsEvent() }
    }
    src.setCancelHandler { close(fd) }
    src.resume()
    fileSource = src
  }

  private func fsEvent() {
    debounce?.cancel()
    let item = DispatchWorkItem { [weak self] in
      MainActor.assumeIsolated { self?.settled() }
    }
    debounce = item
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: item)
  }

  private func settled() {
    armFileSource()
    if Date() < suppressUntil { return }
    reload()
  }

  /// Reloads and notifies listeners.
  func reload() {
    load()
    log.info("config reloaded: \(self.warnings.count) warnings")
    onChange?(config, true)
  }

  /// Rewrites the `groups` array to `names`, suppressing the self-triggered reload. Leaves the
  /// file untouched (and logs) when the existing array cannot be rewritten safely.
  func writeGroups(names: [String]) {
    guard let text = readText() else {
      log.error("writeGroups skipped: config unreadable; leaving file untouched")
      return
    }
    guard let updated = updatingGroups(in: text, to: names) else {
      // Never add a second `groups` key: the new group stays in memory only until the user
      // fixes the file (the next reload replaces the in-memory group list).
      log.error("writeGroups skipped: cannot safely rewrite the groups array; leaving file untouched")
      return
    }
    suppressUntil = Date().addingTimeInterval(0.6)
    do {
      try updated.write(to: Self.url, atomically: true, encoding: .utf8)
    } catch {
      log.error("Failed to write config: \(error.localizedDescription)")
      return
    }
    let parsed = parseConfig(updated)
    config = parsed.config
    warnings = parsed.warnings
  }

  /// Sets `key = value` (`value` is already TOML-formatted) in `[section]`; see `writeSettings`.
  @discardableResult
  func writeSetting(section: String, key: String, value: String) -> Bool {
    writeSettings(section: section, values: [(key, value)])
  }

  /// Sets each `key = value` (values already TOML-formatted) in `[section]` in one write,
  /// suppressing the self-triggered reload, then applies the result in memory and notifies
  /// listeners (the suppressed file-watch reload would otherwise never deliver it). A missing
  /// or empty file is first seeded with the default text so it stays self-documenting. When
  /// the file's groups differ from the last loaded ones (an external edit landed but its reload
  /// was not seen yet), listeners get it as a disk load so the group store is not left stale.
  @discardableResult
  func writeSettings(section: String, values: [(key: String, value: String)]) -> Bool {
    guard var text = readText() else {
      log.error("writeSetting skipped: config unreadable; leaving file untouched")
      return false
    }
    if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { text = defaultConfigText() }
    var updated = text
    for (key, value) in values {
      updated = updatingSetting(in: updated, section: section, key: key, value: value)
    }
    suppressUntil = Date().addingTimeInterval(0.6)
    do {
      try FileManager.default.createDirectory(
        at: Self.url.deletingLastPathComponent(), withIntermediateDirectories: true)
      try updated.write(to: Self.url, atomically: true, encoding: .utf8)
    } catch {
      log.error("Failed to write config: \(error.localizedDescription)")
      return false
    }
    let parsed = parseConfig(updated)
    let groupsChanged = parsed.config.groups != config.groups
    config = parsed.config
    warnings = parsed.warnings
    onChange?(config, groupsChanged)
    return true
  }
}
