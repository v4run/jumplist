import AppKit
import JumplistCore
import os

/// State the event-tap callback reads synchronously. Kept small and lock-protected because the
/// tap callback is not main-actor isolated.
struct TapState: Sendable {
  var chords: [KeyChord: HotkeyAction] = [:]
  /// True from the moment the tap sees the overlay hotkey until the overlay hides. While set,
  /// every keyDown is swallowed and forwarded to the overlay.
  var overlayVisible = false
}

/// What the tap callback decided for one keyDown.
private enum TapDecision {
  case pass
  case swallow
  case hotkey(HotkeyAction)
  case overlayKey
}

@MainActor
final class Controller {
  let workspace: WorkspaceMonitor
  let configFile: ConfigFile
  var store: GroupStore
  var history = History()

  private let tapState = OSAllocatedUnfairLock(initialState: TapState())
  private var tap: EventTap?
  private let panel = OverlayPanel()
  private var overlay: OverlayState?
  private var mouseMonitor: Any?
  private let log = Logger(subsystem: "local.jumplist.Jumplist", category: "controller")

  init(workspace: WorkspaceMonitor, configFile: ConfigFile) {
    self.workspace = workspace
    self.configFile = configFile
    self.store = GroupStore(groupNames: configFile.config.groups)
    apply(config: configFile.config)

    workspace.onChange = { [weak self] in self?.workspaceChanged() }
    workspace.onActivate = { [weak self] pid in self?.activated(pid: pid) }
    workspace.start()
    if let pid = workspace.frontmostPID { activated(pid: pid) }

    let tap = EventTap(
      handler: Self.makeTapHandler(
        state: tapState,
        perform: { [weak self] action, start in self?.perform(action, since: start) },
        overlayKey: { [weak self] key in self?.handleOverlayKey(key) }),
      onDisabled: { [weak self] in
        DispatchQueue.main.async { MainActor.assumeIsolated { self?.tapWasDisabled() } }
      })
    if !tap.start() { log.error("event tap unavailable; hotkeys disabled") }
    self.tap = tap
  }

  func apply(config: Config) {
    store.setGroupNames(config.groups)
    var map: [KeyChord: HotkeyAction] = [:]
    for (action, chord) in config.keys { map[chord] = action }
    let snapshot = map
    tapState.withLock { $0.chords = snapshot }
    refreshOverlay()
  }

  /// Columns for the overlay: fetches window titles (AX) for apps with several instances.
  func columns() -> [Column] {
    store.columns(for: workspace.instances(titles: .duplicates))
  }

  /// Columns for global hotkeys: PIDs and ordering only, no AX round-trips.
  private func hotkeyColumns() -> [Column] {
    store.columns(for: workspace.instances(titles: .none))
  }

  // MARK: Workspace hooks

  func activated(pid: Int32) {
    history.recordActivation(pid, group: store.group(of: pid) ?? otherGroupName)
    // Keyboard-trap guard: any app activation (click, Dock, ⌘⇥ handled elsewhere) closes it.
    if overlay != nil { hideOverlay() }
  }

  func workspaceChanged() {
    let running = workspace.runningPIDs
    store.prune(keeping: running)
    var known = Set(history.lastUsedInGroup.values)
    if let c = history.current { known.insert(c) }
    if let p = history.previous { known.insert(p) }
    for pid in known where !running.contains(pid) { history.forget(pid) }
    refreshOverlay()
  }

  // MARK: Hotkeys

  /// Builds the tap handler. Runs inside the tap callback: only consults the lock-protected
  /// snapshot and reads the event, then hops to main for the work.
  nonisolated private static func makeTapHandler(
    state: OSAllocatedUnfairLock<TapState>,
    perform: @escaping @MainActor @Sendable (HotkeyAction, ContinuousClock.Instant) -> Void,
    overlayKey handleKey: @escaping @MainActor @Sendable (OverlayKey) -> Void
  ) -> @Sendable (CGEvent) -> Bool {
    return { event in
      let start = ContinuousClock.now
      let chord = chord(from: event)
      let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
      let decision: TapDecision = state.withLock { s in
        let action = s.chords[chord]
        if s.overlayVisible {
          // The overlay hotkey while open is swallowed and ignored.
          return action == .overlay ? .swallow : .overlayKey
        }
        guard let action else { return .pass }
        if isRepeat { return .swallow }  // global hotkeys ignore auto-repeat
        // Claim the keyboard now so keys typed before the panel appears go to the overlay
        // (main-queue order guarantees they are handled after it opens).
        if action == .overlay { s.overlayVisible = true }
        return .hotkey(action)
      }
      switch decision {
      case .pass:
        return false
      case .swallow:
        return true
      case .hotkey(let action):
        DispatchQueue.main.async { MainActor.assumeIsolated { perform(action, start) } }
        return true
      case .overlayKey:
        // ⌘-chords are swallowed but not interpreted (⌘J is not `j`).
        if event.flags.contains(.maskCommand) { return true }
        let control = event.flags.contains(.maskControl)
        let ns = NSEvent(cgEvent: event)
        // With ⌃ held, `.characters` is a control code (⌃N → U+000E).
        let characters = control ? ns?.charactersIgnoringModifiers : ns?.characters
        let code = UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
        if let key = JumplistCore.overlayKey(keyCode: code, characters: characters, control: control) {
          DispatchQueue.main.async { MainActor.assumeIsolated { handleKey(key) } }
        }
        return true
      }
    }
  }

  nonisolated static func chord(from event: CGEvent) -> KeyChord {
    let code = UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
    let flags = event.flags
    var mods: Set<Modifier> = []
    if flags.contains(.maskCommand) { mods.insert(.cmd) }
    if flags.contains(.maskAlternate) { mods.insert(.alt) }
    if flags.contains(.maskControl) { mods.insert(.ctrl) }
    if flags.contains(.maskShift) { mods.insert(.shift) }
    return KeyChord(keyCode: code, modifiers: mods)
  }

  func perform(_ action: HotkeyAction, since start: ContinuousClock.Instant = .now) {
    let target: Int32?
    switch action {
    case .overlay:
      openOverlay(since: start)
      return
    case .nextInGroup, .prevInGroup:
      target = targetInGroup(
        frontmost: workspace.frontmostPID, columns: hotkeyColumns(),
        action == .nextInGroup ? .next : .prev)
    case .nextGroup, .prevGroup:
      target = targetGroup(
        frontmost: workspace.frontmostPID, columns: hotkeyColumns(), history: history,
        action == .nextGroup ? .next : .prev)
    case .last:
      target = toggleTarget(history: history, columns: hotkeyColumns())
    }
    if let target { Focus.activate(pid: target) }
  }

  // MARK: Overlay

  private func openOverlay(since start: ContinuousClock.Instant) {
    guard overlay == nil else { return }  // already open: ignore the hotkey
    let state = OverlayState(
      columns: columns(), groupNames: store.groupNames, selecting: workspace.frontmostPID)
    overlay = state
    tapState.withLock { $0.overlayVisible = true }
    panel.show(state, groupNames: store.groupNames)
    installMouseMonitor()
    let elapsed = (ContinuousClock.now - start).components
    let ms = Double(elapsed.seconds) * 1000 + Double(elapsed.attoseconds) / 1e15
    log.debug("overlay shown \(ms, format: .fixed(precision: 1)) ms after tap")
  }

  private func hideOverlay() {
    tapState.withLock { $0.overlayVisible = false }
    overlay = nil
    panel.hide()
    if let m = mouseMonitor {
      NSEvent.removeMonitor(m)
      mouseMonitor = nil
    }
  }

  /// Clicking anywhere outside closes the overlay, so it can never trap the keyboard.
  private func installMouseMonitor() {
    guard mouseMonitor == nil else { return }
    mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) {
      [weak self] _ in
      MainActor.assumeIsolated { self?.hideOverlay() }
    }
  }

  /// Keys typed while the tap was disabled went to the frontmost app; the overlay is stale.
  private func tapWasDisabled() {
    if overlay != nil { hideOverlay() }
  }

  private func handleOverlayKey(_ key: OverlayKey) {
    // Keys queued before a hide are dropped.
    guard var state = overlay else { return }
    let effect = state.handle(key)
    overlay = state
    guard let effect else {
      panel.update(state, groupNames: store.groupNames)
      return
    }
    apply(effect)
  }

  private func apply(_ effect: OverlayEffect) {
    let running = workspace.runningPIDs
    switch effect {
    case .close:
      hideOverlay()
      return
    case .switchTo(let pid):
      hideOverlay()
      if running.contains(pid) { Focus.activate(pid: pid) }
      return
    case .tag(let pid, let group, let alias):
      if running.contains(pid), store.tag(pid, into: group, alias: alias) {
        configFile.appendGroup(names: store.groupNames)
      }
    case .untag(let pid):
      if running.contains(pid) { store.untag(pid) }
    case .moveGroup(let pid, let delta):
      if running.contains(pid) { store.moveToAdjacentGroup(pid, delta: delta) }
    case .reorder(let pid, let delta):
      if running.contains(pid) { store.reorder(pid, delta: delta) }
    }
    refreshOverlay()
  }

  /// Rebuilds the overlay's columns after a store or workspace change (no-op when hidden).
  private func refreshOverlay() {
    guard var state = overlay else { return }
    state.refresh(columns: columns(), groupNames: store.groupNames)
    overlay = state
    panel.update(state, groupNames: store.groupNames)
  }
}
