import Foundation
import JumplistCore

@MainActor
final class ConfigFile {
  static let url: URL = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent(".config/jumplist/config.toml")

  private(set) var config: Config = .defaults
  private(set) var warnings: [String] = []
  var onChange: ((Config) -> Void)?

  private var source: DispatchSourceFileSystemObject?
  private var debounce: DispatchWorkItem?
  private var suppressUntil: Date = .distantPast

  private func readText() -> String {
    (try? String(contentsOf: Self.url, encoding: .utf8)) ?? ""
  }

  /// Reads the file (creating it with defaults if missing) and updates `config`/`warnings`.
  func load() {
    let fm = FileManager.default
    let dir = Self.url.deletingLastPathComponent()
    try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
    if !fm.fileExists(atPath: Self.url.path) {
      try? defaultConfigText().write(to: Self.url, atomically: true, encoding: .utf8)
    }
    let parsed = parseConfig(readText())
    config = parsed.config
    warnings = parsed.warnings
  }

  /// Watches the parent directory (editors save atomically via rename), debounced 200 ms.
  func startWatching() {
    guard source == nil else { return }
    let dir = Self.url.deletingLastPathComponent()
    let fd = open(dir.path, O_EVTONLY)
    guard fd >= 0 else { return }
    let src = DispatchSource.makeFileSystemObjectSource(
      fileDescriptor: fd, eventMask: .write, queue: .main)
    src.setEventHandler { [weak self] in
      MainActor.assumeIsolated { self?.directoryChanged() }
    }
    src.setCancelHandler { close(fd) }
    src.resume()
    source = src
  }

  private func directoryChanged() {
    debounce?.cancel()
    let item = DispatchWorkItem { [weak self] in
      MainActor.assumeIsolated { self?.reloadFromWatcher() }
    }
    debounce = item
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: item)
  }

  private func reloadFromWatcher() {
    if Date() < suppressUntil { return }
    reload()
  }

  /// Reloads and notifies listeners.
  func reload() {
    load()
    onChange?(config)
  }

  /// Rewrites the `groups` line to `names`, suppressing the self-triggered reload.
  func appendGroup(names: [String]) {
    let updated = updatingGroups(in: readText(), to: names)
    suppressUntil = Date().addingTimeInterval(0.6)
    try? updated.write(to: Self.url, atomically: true, encoding: .utf8)
    let parsed = parseConfig(updated)
    config = parsed.config
    warnings = parsed.warnings
  }
}
