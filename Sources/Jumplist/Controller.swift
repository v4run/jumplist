import AppKit
import JumplistCore
import os

/// State the event-tap callback reads synchronously. Kept small and lock-protected because the
/// tap callback is not main-actor isolated. (Task 8 adds e.g. an `overlayVisible` flag here.)
struct TapState: Sendable {
  var chords: [KeyChord: HotkeyAction] = [:]
}

@MainActor
final class Controller {
  let workspace: WorkspaceMonitor
  let configFile: ConfigFile
  var store: GroupStore
  var history = History()

  private let tapState = OSAllocatedUnfairLock(initialState: TapState())
  private var tap: EventTap?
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

    let tap = EventTap(handler: Self.makeTapHandler(state: tapState) { [weak self] action in
      self?.perform(action)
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
  }

  func columns() -> [Column] {
    store.columns(for: workspace.instances(withTitlesFor: true))
  }

  // MARK: Workspace hooks (Task 8 may extend these)

  func activated(pid: Int32) {
    history.recordActivation(pid, group: store.group(of: pid) ?? otherGroupName)
  }

  func workspaceChanged() {
    let running = workspace.runningPIDs
    store.prune(keeping: running)
    var known = Set(history.lastUsedInGroup.values)
    if let c = history.current { known.insert(c) }
    if let p = history.previous { known.insert(p) }
    for pid in known where !running.contains(pid) { history.forget(pid) }
  }

  // MARK: Hotkeys

  /// Builds the tap handler. Runs off the main actor: only matches the chord against the
  /// lock-protected snapshot, then hops to main for the action.
  nonisolated private static func makeTapHandler(
    state: OSAllocatedUnfairLock<TapState>,
    perform: @escaping @MainActor @Sendable (HotkeyAction) -> Void
  ) -> @Sendable (CGEvent) -> Bool {
    return { event in
      let chord = chord(from: event)
      guard let action = state.withLock({ $0.chords[chord] }) else { return false }
      DispatchQueue.main.async { MainActor.assumeIsolated { perform(action) } }
      return true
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

  func perform(_ action: HotkeyAction) {
    let target: Int32?
    switch action {
    case .overlay:
      return  // Task 8.
    case .nextInGroup, .prevInGroup:
      target = targetInGroup(
        frontmost: workspace.frontmostPID, columns: columns(),
        action == .nextInGroup ? .next : .prev)
    case .nextGroup, .prevGroup:
      target = targetGroup(
        frontmost: workspace.frontmostPID, columns: columns(), history: history,
        action == .nextGroup ? .next : .prev)
    case .last:
      target = toggleTarget(history: history, columns: columns())
    }
    if let target { Focus.activate(pid: target) }
  }
}
