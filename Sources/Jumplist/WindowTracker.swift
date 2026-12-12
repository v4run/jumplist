import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import JumplistCore
import os

/// One switchable window of a process.
struct TrackedWindow: @unchecked Sendable {  // AXUIElement is an immutable CF handle
  var key: WindowKey
  var element: AXUIElement?
  var title: String?
  var isMinimized: Bool
  var isFullScreen: Bool
  /// WindowServer bounds in CG global coordinates (top-left origin of the primary display).
  var cgBounds: CGRect?
}

/// Live per-window cache of every tracked app, kept current by per-app AX observers
/// (`WindowObservers`) and NSWorkspace events (`WorkspaceMonitor`). Readers on main (overlay,
/// hotkeys) only ever see the cached snapshot; all AX and WindowServer work runs on background
/// queues and results are published back to main.
@MainActor
final class WindowTracker {
  /// The cached snapshot. Apps with no switchable windows appear as one `(pid, nil)` instance.
  private(set) var instances: [Instance] = []
  /// The focused window of the frontmost tracked app (`(pid, nil)` if unknown).
  private(set) var focusedKey: WindowKey?
  /// Fires after the snapshot (window keys or titles) changes.
  var onChange: (() -> Void)?
  /// Fires when the focused window changes system-wide (after an off-main AX read).
  var onFocus: ((WindowKey) -> Void)?
  /// Fires synchronously when a tracked app is activated (NSWorkspace), before focus resolves.
  var onActivate: ((Int32) -> Void)?

  private let workspace: WorkspaceMonitor
  private var apps: [Int32: AppInfo] = [:]
  private var windows: [Int32: [TrackedWindow]] = [:]
  /// Every window ID the WindowServer listed per app at its last enumeration.
  private var windowServerIDs: [Int32: Set<UInt32>] = [:]
  private var frontmostPID: Int32?
  /// PIDs of hidden (⌘H) apps, from NSWorkspace hide/unhide notifications.
  private var hiddenPIDs = Set<Int32>()
  private var started = false
  private let observers = WindowObservers()
  private let enumerator = DebouncedEnumerator()
  private let focusQueue = DispatchQueue(label: "local.jumplist.focus", qos: .userInitiated)
  private let log = Logger(subsystem: "local.jumplist.Jumplist", category: "tracker")

  init(workspace: WorkspaceMonitor) {
    self.workspace = workspace
  }

  func start() {
    guard !started else { return }
    started = true
    enumerator.setPublisher { [weak self] results, elapsed in
      DispatchQueue.main.async { MainActor.assumeIsolated { self?.publish(results, elapsed: elapsed) } }
    }
    let enumerator = enumerator
    let focusQueue = focusQueue
    observers.start { [weak self] pid, event in
      // Observer thread: hand off without AX work.
      switch event {
      case .windows:
        enumerator.request([pid])
      case .windowCreated:
        enumerator.request([pid], followUps: true)
      case .attached:
        enumerator.request([pid], followUps: true)
        DispatchQueue.main.async { MainActor.assumeIsolated { self?.reattached(pid) } }
      case .focus(let box):
        // Focus usually moves because a window closed or opened: re-check the list too.
        enumerator.request([pid])
        focusQueue.async { [weak self] in
          let key = WindowKey(pid: pid, windowID: Self.windowID(of: box.element))
          DispatchQueue.main.async { MainActor.assumeIsolated { self?.focusResolved(key) } }
        }
      }
    }

    workspace.onLaunch = { [weak self] app in self?.track(app) }
    workspace.onTerminate = { [weak self] pid in
      self?.untrack(pid)
      self?.dropExitedApps()  // the notice can carry no usable PID for a short-lived app
    }
    workspace.onActivate = { [weak self] app in self?.activated(app) }
    workspace.onSpaceChange = { [weak self] in self?.resyncAll() }
    workspace.onHiddenChange = { [weak self] pid, hidden in self?.hiddenChanged(pid, hidden) }
    workspace.start()

    for app in workspace.regularApps() {
      apps[app.pid] = app
      if app.isHidden { hiddenPIDs.insert(app.pid) }
      observers.add(pid: app.pid)
    }
    rebuild()
    onChange?()
    enumerator.request(Array(apps.keys), delay: .milliseconds(0))
    if let app = workspace.frontmostApp() { activated(app) }
  }

  /// CG global coordinates have a top-left origin on the primary display; AppKit's is bottom-left.
  static func appKitFrame(_ cg: CGRect?) -> CGRect? {
    guard let cg, let h = NSScreen.screens.first?.frame.height else { return nil }
    return CGRect(x: cg.minX, y: h - cg.maxY, width: cg.width, height: cg.height)
  }

  /// The window's current bounds in AppKit coordinates, read from the WindowServer right now
  /// (one `CGWindowListCreateDescriptionFromArray` call, no AX), or the cached frame when that
  /// fails. The cache only refreshes on a publish, so it can lag a move to another display.
  func currentFrame(of key: WindowKey?) -> CGRect? {
    guard let key, let wid = key.windowID else { return nil }
    var pointers = [UnsafeRawPointer(bitPattern: UInt(wid))]
    let array = pointers.withUnsafeMutableBufferPointer {
      CFArrayCreate(nil, $0.baseAddress, $0.count, nil)
    }
    if let array, let descriptions = CGWindowListCreateDescriptionFromArray(array) as? [[CFString: Any]],
      let d = descriptions.first(where: { ($0[kCGWindowNumber] as? NSNumber)?.uint32Value == wid }),
      let bdict = d[kCGWindowBounds] as? NSDictionary,
      let bounds = CGRect(dictionaryRepresentation: bdict),
      let frame = Self.appKitFrame(bounds)
    {
      return frame
    }
    return instances.first { $0.key == key }?.frame
  }

  /// The cached window for `key` (its AX element is used by Focus).
  func trackedWindow(_ key: WindowKey) -> TrackedWindow? {
    windows[key.pid]?.first { $0.key == key }
  }

  /// Keys that still exist, listed or not: `(pid, nil)` for every tracked app plus every window
  /// ID the WindowServer listed for it at its last enumeration. Tags on these survive pruning.
  var aliveKeys: Set<WindowKey> {
    var out = Set<WindowKey>()
    for pid in apps.keys {
      out.insert(WindowKey(pid: pid))
      for id in windowServerIDs[pid] ?? [] { out.insert(WindowKey(pid: pid, windowID: id)) }
      for w in windows[pid] ?? [] { out.insert(w.key) }
    }
    return out
  }

  /// Re-enumerates `pid` soon (e.g. a switch target turned out to be gone).
  func refresh(_ pid: Int32) {
    enumerator.request([pid])
  }

  // MARK: Workspace events

  private func track(_ app: AppInfo) {
    // A late notice (e.g. activation) for an app that has already quit must not bring it back.
    guard apps[app.pid] == nil, Self.isRunning(app.pid) else { return }
    apps[app.pid] = app
    if app.isHidden { hiddenPIDs.insert(app.pid) }
    observers.add(pid: app.pid)
    enumerator.request([app.pid], followUps: true)
    log.debug("track pid \(app.pid) \(app.name, privacy: .public)")
    rebuild()
    onChange?()
  }

  private func untrack(_ pid: Int32) {
    guard apps.removeValue(forKey: pid) != nil else { return }
    windows[pid] = nil
    windowServerIDs[pid] = nil
    hiddenPIDs.remove(pid)
    observers.remove(pid: pid)
    if frontmostPID == pid { frontmostPID = nil }
    if focusedKey?.pid == pid { focusedKey = nil }
    log.debug("untrack pid \(pid)")
    rebuild()
    onChange?()
  }

  /// Whether `pid` is still a live app process.
  private static func isRunning(_ pid: Int32) -> Bool {
    guard pid > 0, let app = NSRunningApplication(processIdentifier: pid) else { return false }
    return !app.isTerminated
  }

  /// Untracks apps whose process is gone. Quitting is only reported by a notification, and a
  /// missed or unusable one (short-lived helpers, e.g. an auth prompt) would otherwise leave the
  /// app listed, windowless, for good. A handful of lookups: cheap enough for every overlay.
  func dropExitedApps() {
    for pid in apps.keys where !Self.isRunning(pid) {
      log.notice("pid \(pid) exited without a terminate notice; untracking")
      untrack(pid)
    }
  }

  /// App activation: the focused window is that app's, read off main; also re-syncs its windows.
  private func activated(_ app: AppInfo) {
    dropExitedApps()
    track(app)  // an app may turn regular after launch
    frontmostPID = app.pid
    onActivate?(app.pid)
    enumerator.request([app.pid], followUps: true)
    queryFocus(app.pid)
  }

  /// The observer attached late: focus events were missed meanwhile.
  private func reattached(_ pid: Int32) {
    if pid == frontmostPID { queryFocus(pid) }
  }

  /// Reads `pid`'s focused window on `focusQueue` and records it on main.
  private func queryFocus(_ pid: Int32) {
    focusQueue.async { [weak self] in
      let key = WindowKey(pid: pid, windowID: Self.focusedWindowID(pid: pid))
      DispatchQueue.main.async { MainActor.assumeIsolated { self?.focusResolved(key) } }
    }
  }

  private func hiddenChanged(_ pid: Int32, _ hidden: Bool) {
    guard apps[pid] != nil else { return }
    let changed = hidden ? hiddenPIDs.insert(pid).inserted : hiddenPIDs.remove(pid) != nil
    guard changed else { return }
    rebuild()
    onChange?()
  }

  private func resyncAll() {
    dropExitedApps()
    log.debug("space changed; re-enumerating \(self.apps.count) apps")
    enumerator.request(Array(apps.keys))
  }

  // MARK: Results (main)

  private func publish(_ results: [Int32: AppWindows], elapsed: Duration) {
    var changed: [Int32] = []
    for (pid, result) in results where apps[pid] != nil {
      let new = result.windows
      let old = windows[pid] ?? []
      if old.map(\.key) != new.map(\.key) || old.map(\.title) != new.map(\.title)
        || old.map(\.isMinimized) != new.map(\.isMinimized)
        || old.map({ $0.element != nil }) != new.map({ $0.element != nil })
      {
        changed.append(pid)
      }
      windows[pid] = new  // always refresh elements and minimized/full-screen state
      windowServerIDs[pid] = result.windowServerIDs
      // Per-window observers (destroyed, retitled, minimized) for the windows now listed.
      observers.watchWindows(
        pid: pid,
        new.compactMap { w in w.element.map { (w.key.windowID ?? 0, ElementBox(element: $0)) } })
    }
    log.debug("enumerated \(results.count) app(s) in \(elapsed.milliseconds, format: .fixed(precision: 1)) ms")
    guard !changed.isEmpty else {
      rebuild()  // frames may have moved; nothing listed changed, so no onChange
      return
    }
    // Focus read before the frontmost app had a window: read it again now that one exists.
    if let f = focusedKey, f.windowID == nil, changed.contains(f.pid), windows[f.pid]?.isEmpty == false {
      queryFocus(f.pid)
    }
    for pid in changed {
      log.info("pid \(pid) \(self.apps[pid]?.name ?? "?", privacy: .public): \(self.windows[pid]?.count ?? 0) window(s)")
    }
    rebuild()
    onChange?()
  }

  /// Records the frontmost app's focused window, even if the cache doesn't hold it yet (then
  /// re-enumerates so the next snapshot adds it).
  private func focusResolved(_ key: WindowKey) {
    guard key.pid == frontmostPID, apps[key.pid] != nil else { return }  // stale
    if key.windowID != nil, trackedWindow(key) == nil { enumerator.request([key.pid]) }
    guard key != focusedKey else { return }
    focusedKey = key
    log.debug("focus pid \(key.pid) window \(key.windowID.map(String.init) ?? "nil", privacy: .public)")
    onFocus?(key)
  }

  private func rebuild() {
    let appKitFrame = Self.appKitFrame
    instances = apps.values.sorted { $0.pid < $1.pid }.flatMap { app -> [Instance] in
      let ws = windows[app.pid] ?? []
      let hidden = hiddenPIDs.contains(app.pid)
      if ws.isEmpty {
        return [Instance(key: WindowKey(pid: app.pid), appName: app.name, bundleID: app.bundleID,
                         launchDate: app.launchDate, isAppHidden: hidden)]
      }
      return ws.map {
        Instance(key: $0.key, appName: app.name, bundleID: app.bundleID,
                 launchDate: app.launchDate, windowTitle: $0.title, isMinimized: $0.isMinimized,
                 isAppHidden: hidden, isResolved: $0.element != nil, frame: appKitFrame($0.cgBounds))
      }
    }
  }

  // MARK: Focus queries (focusQueue)

  nonisolated private static func focusedWindowID(pid: Int32) -> UInt32? {
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 0.25)
    var v: CFTypeRef?
    guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &v) == .success,
      let v, CFGetTypeID(v) == AXUIElementGetTypeID()
    else { return nil }
    return windowID(of: v as! AXUIElement)
  }

  nonisolated private static func windowID(of element: AXUIElement) -> UInt32? {
    guard let getWindow = PrivateAPI.axGetWindow else { return nil }
    AXUIElementSetMessagingTimeout(element, 0.25)
    var wid: CGWindowID = 0
    guard getWindow(element, &wid) == .success, wid != 0 else { return nil }
    return wid
  }
}

// MARK: - Enumeration (blocking; background queues only)

/// One app's enumeration: its switchable windows, plus every window ID the WindowServer lists
/// for it (switchable or not), which tells "temporarily not switchable" from "gone".
struct AppWindows: Sendable {
  var windows: [TrackedWindow]
  var windowServerIDs: Set<UInt32>
}

/// One WindowServer snapshot (window IDs on every Space + their descriptions), grouped by
/// owner PID, so enumerating many apps fetches the system-wide list once.
struct WindowServerSnapshot: Sendable {
  fileprivate var byPID: [Int32: [WindowTracker.CGWindow]]
}

nonisolated extension WindowTracker {
  private static let axTimeout: Float = 0.25
  private static let enumerationLog = Logger(subsystem: "local.jumplist.Jumplist", category: "enumerate")

  /// The only windows `isSwitchable` can keep without an AX element.
  private static func couldBeSwitchableWithoutAX(_ w: CGWindow) -> Bool {
    w.layer == 0 && w.bounds.width >= 100 && w.bounds.height >= 100
  }
  /// Wall-clock budget for one app's remote-token scan.
  private static let scanBudget: Duration = .milliseconds(250)

  /// Switchable windows of `pid` across all Spaces (including full-screen and minimized).
  /// Blocking (WindowServer + AX IPC): never call on the main thread.
  static func enumerate(pid: Int32) -> [TrackedWindow] {
    guard let snapshot = windowServerSnapshot() else { return [] }
    return enumerate(pid: pid, in: snapshot)
  }

  /// `enumerate(pid:)` for several apps, sharing one WindowServer snapshot.
  /// nil when the WindowServer snapshot failed: "no result", not "no windows".
  static func enumerate(pids: some Collection<Int32>) -> [Int32: AppWindows]? {
    guard let snapshot = windowServerSnapshot() else { return nil }
    var out: [Int32: AppWindows] = [:]
    for pid in pids {
      out[pid] = AppWindows(
        windows: enumerate(pid: pid, in: snapshot),
        windowServerIDs: Set((snapshot.byPID[pid] ?? []).map(\.id)))
    }
    return out
  }

  /// Whether the WindowServer still lists window `key.windowID`, owned by `key.pid`. Reads only
  /// kCGWindowNumber/kCGWindowOwnerPID (no AX, no Screen Recording). Cheap enough for main.
  static func windowExists(_ key: WindowKey) -> Bool {
    guard let wid = key.windowID else { return false }
    var pointers = [UnsafeRawPointer(bitPattern: UInt(wid))]
    let array = pointers.withUnsafeMutableBufferPointer {
      CFArrayCreate(nil, $0.baseAddress, $0.count, nil)
    }
    guard let array,
      let descriptions = CGWindowListCreateDescriptionFromArray(array) as? [[CFString: Any]]
    else { return false }
    return descriptions.contains {
      ($0[kCGWindowNumber] as? NSNumber)?.uint32Value == wid
        && ($0[kCGWindowOwnerPID] as? NSNumber)?.int32Value == key.pid
    }
  }

  /// Returns `[]` when no window passes `isSwitchable`; the caller then shows the windowless
  /// `(pid, nil)` app item. Windows left without an AX element are kept only when resolution was
  /// incomplete (AX failed, a symbol is missing, the scan hit its budget, or a resolved window
  /// didn't answer its role read); see `switchableWindows`.
  static func enumerate(pid: Int32, in snapshot: WindowServerSnapshot) -> [TrackedWindow] {
    let cgWindows = snapshot.byPID[pid] ?? []
    guard !cgWindows.isEmpty else { return [] }
    // Only windows that could pass `isSwitchable` without AX (layer 0, at least 100x100) are
    // worth hunting for: anything else without an element is dropped anyway, so it must neither
    // drive the remote-token scan nor make resolution incomplete. kAXWindows is still matched
    // against every ID (minimized windows are switchable whatever their bounds).
    let all = Set(cgWindows.map(\.id))
    let plausible = Set(cgWindows.filter(couldBeSwitchableWithoutAX).map(\.id))

    let (published, axAnswered) = axWindows(pid: pid, wanted: all)
    var elements = published
    var resolutionComplete = axAnswered
    let unresolved = plausible.subtracting(elements.keys)
    var scanned = 0
    if !unresolved.isEmpty {
      let scan = remoteTokenWindows(pid: pid, wanted: unresolved)
      elements.merge(scan.found) { a, _ in a }
      resolutionComplete = resolutionComplete && scan.complete
      scanned = scan.tried
    }

    let candidates = cgWindows.map { w -> WindowCandidate in
      var c = WindowCandidate(
        hasAX: false, role: nil, subrole: nil, title: nil,
        width: w.bounds.width, height: w.bounds.height, level: w.layer,
        isMinimized: false, isFullScreen: false)
      guard let el = elements[w.id] else { return c }
      let (role, roleErr) = stringResult(el, kAXRoleAttribute)
      guard roleErr == .success || roleErr == .noValue || roleErr == .attributeUnsupported else {
        // The app didn't answer (busy, timed out): judge this window as unresolved, so the
        // size/level fallback keeps a real window instead of dropping it.
        resolutionComplete = false
        return c
      }
      c.hasAX = true
      c.role = role
      c.subrole = string(el, kAXSubroleAttribute)
      c.title = string(el, kAXTitleAttribute)
      c.isMinimized = bool(el, kAXMinimizedAttribute)
      c.isFullScreen = bool(el, "AXFullScreen")
      return c
    }
    enumerationLog.debug(
      "pid \(pid): \(all.count) ws window(s), \(plausible.count) plausible, \(unresolved.count) unresolved, scanned \(scanned) id(s), complete \(resolutionComplete)")
    return switchableWindows(candidates, resolutionComplete: resolutionComplete).map { i in
      let id = cgWindows[i].id
      return TrackedWindow(
        key: WindowKey(pid: pid, windowID: id), element: elements[id], title: candidates[i].title,
        isMinimized: candidates[i].isMinimized, isFullScreen: candidates[i].isFullScreen,
        cgBounds: cgWindows[i].bounds)
    }
  }

  // MARK: - WindowServer

  fileprivate struct CGWindow: Sendable {
    var id: UInt32
    var bounds: CGRect
    var layer: Int
  }

  /// Windows on every Space, in WindowServer order, with bounds and layer, grouped by owner PID.
  /// Reads only kCGWindowNumber/OwnerPID/Bounds/Layer (no kCGWindowName: no Screen Recording).
  /// nil when the window list or its descriptions could not be read.
  static func windowServerSnapshot() -> WindowServerSnapshot? {
    let ids = allSpaceWindowIDs()
    guard !ids.isEmpty else { return nil }
    var pointers = ids.map { UnsafeRawPointer(bitPattern: UInt($0)) }
    let array = pointers.withUnsafeMutableBufferPointer {
      CFArrayCreate(nil, $0.baseAddress, $0.count, nil)
    }
    guard let array,
      let descriptions = CGWindowListCreateDescriptionFromArray(array) as? [[CFString: Any]]
    else { return nil }
    var seen = Set<UInt32>()
    var out: [Int32: [CGWindow]] = [:]
    for d in descriptions {
      guard let pid = (d[kCGWindowOwnerPID] as? NSNumber)?.int32Value,
        let id = (d[kCGWindowNumber] as? NSNumber)?.uint32Value, seen.insert(id).inserted,
        let bdict = d[kCGWindowBounds] as? NSDictionary,
        let bounds = CGRect(dictionaryRepresentation: bdict)
      else { continue }
      out[pid, default: []].append(
        CGWindow(id: id, bounds: bounds, layer: (d[kCGWindowLayer] as? NSNumber)?.intValue ?? 0))
    }
    return WindowServerSnapshot(byPID: out)
  }

  /// Every window ID on every managed Space (all displays, including full-screen Spaces), via
  /// SLSCopyManagedDisplaySpaces + SLSCopyWindowsWithOptionsAndTags with AltTab's options
  /// (screenSaverLevel1000 | invisible1 | invisible2, so minimized windows are included).
  /// Falls back to the current Space's on-screen list when the private symbols are missing.
  private static func allSpaceWindowIDs() -> [UInt32] {
    guard let cidFn = PrivateAPI.mainConnectionID,
      let spacesFn = PrivateAPI.copyManagedDisplaySpaces,
      let windowsFn = PrivateAPI.copyWindowsWithOptionsAndTags
    else { return currentSpaceWindowIDs() }
    let cid = cidFn()
    guard let displays = spacesFn(cid)?.takeRetainedValue() as? [NSDictionary] else {
      return currentSpaceWindowIDs()
    }
    let spaceIDs: [NSNumber] = displays.flatMap { display -> [NSNumber] in
      ((display["Spaces"] as? [NSDictionary]) ?? []).compactMap { $0["id64"] as? NSNumber }
    }
    guard !spaceIDs.isEmpty else { return currentSpaceWindowIDs() }
    var setTags = 0
    var clearTags = 0
    let options = (1 << 1) | (1 << 0) | (1 << 2)
    guard
      let ids = windowsFn(cid, 0, spaceIDs as CFArray, options, &setTags, &clearTags)?
        .takeRetainedValue() as? [NSNumber]
    else { return currentSpaceWindowIDs() }
    return ids.map(\.uint32Value)
  }

  private static func currentSpaceWindowIDs() -> [UInt32] {
    guard
      let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        as? [[CFString: Any]]
    else { return [] }
    return list.compactMap { ($0[kCGWindowNumber] as? NSNumber)?.uint32Value }
  }

  // MARK: - Accessibility

  /// Current-Space (and minimized) windows the app publishes in kAXWindowsAttribute, and whether
  /// the app answered (false when not trusted, unresponsive, or `axGetWindow` is missing).
  private static func axWindows(pid: Int32, wanted: Set<UInt32>) -> ([UInt32: AXUIElement], Bool) {
    guard let getWindow = PrivateAPI.axGetWindow else { return ([:], false) }
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, axTimeout)
    var v: CFTypeRef?
    guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &v) == .success,
      let windows = v as? [AXUIElement]
    else { return ([:], false) }
    var out: [UInt32: AXUIElement] = [:]
    for w in windows {
      AXUIElementSetMessagingTimeout(w, axTimeout)
      var wid: CGWindowID = 0
      guard getWindow(w, &wid) == .success, wanted.contains(wid), out[wid] == nil else { continue }
      out[wid] = w
    }
    return (out, true)
  }

  /// Windows the app omits from kAXWindows (other Spaces, full-screen Spaces), found by building
  /// elements from remote tokens (AltTab's layout: pid(4) + 0(4) + 0x636f636f(4) + elementID(8))
  /// for element IDs 0..<1000, stopping once every wanted ID is matched. `_AXUIElementGetWindow`
  /// on a descendant returns its containing window's ID, so only AXWindow roots count.
  /// The Bool is true when the scan finished (all matched, or every ID tried) within `scanBudget`
  /// without the app failing to answer; false when a symbol is missing, the budget ran out, or
  /// AX returned kAXErrorCannotComplete.
  private static func remoteTokenWindows(
    pid: Int32, wanted: Set<UInt32>
  ) -> (found: [UInt32: AXUIElement], complete: Bool, tried: Int) {
    guard let create = PrivateAPI.axCreateWithRemoteToken, let getWindow = PrivateAPI.axGetWindow,
      let token = CFDataCreateMutable(kCFAllocatorDefault, 20)
    else { return ([:], false, 0) }
    CFDataSetLength(token, 20)
    guard let bytes = CFDataGetMutableBytePtr(token) else { return ([:], false, 0) }
    memset(bytes, 0, 20)
    var pidField = pid
    memcpy(bytes, &pidField, 4)
    var magic = Int32(0x636f_636f)
    memcpy(bytes + 8, &magic, 4)

    var remaining = wanted
    var out: [UInt32: AXUIElement] = [:]
    let deadline = ContinuousClock.now + scanBudget
    var tried = 0
    for elementID in UInt64(0)..<1000 {
      if ContinuousClock.now >= deadline { return (out, false, tried) }
      tried += 1
      var idField = elementID
      memcpy(bytes + 12, &idField, 8)
      guard let el = create(token)?.takeRetainedValue() else { continue }
      AXUIElementSetMessagingTimeout(el, axTimeout)
      var wid: CGWindowID = 0
      let err = getWindow(el, &wid)
      if err == .cannotComplete { return (out, false, tried) }  // app not answering
      guard err == .success, remaining.contains(wid) else { continue }
      let (role, roleErr) = stringResult(el, kAXRoleAttribute)
      if roleErr == .cannotComplete { return (out, false, tried) }
      guard role == kAXWindowRole else { continue }
      out[wid] = el
      remaining.remove(wid)
      if remaining.isEmpty { break }
    }
    // The last IDs may have run past the budget.
    return (out, remaining.isEmpty || ContinuousClock.now < deadline, tried)
  }

  private static func string(_ el: AXUIElement, _ attr: String) -> String? {
    stringResult(el, attr).0
  }

  private static func stringResult(_ el: AXUIElement, _ attr: String) -> (String?, AXError) {
    var v: CFTypeRef?
    let err = AXUIElementCopyAttributeValue(el, attr as CFString, &v)
    return (err == .success ? v as? String : nil, err)
  }

  private static func bool(_ el: AXUIElement, _ attr: String) -> Bool {
    var v: CFTypeRef?
    guard AXUIElementCopyAttributeValue(el, attr as CFString, &v) == .success else { return false }
    return (v as? Bool) ?? false
  }
}
