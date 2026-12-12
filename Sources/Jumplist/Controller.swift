import AppKit
import JumplistCore
import os

/// State the event-tap callback reads synchronously. Kept small and lock-protected because the
/// tap callback runs on the event-tap thread.
struct TapState: Sendable {
  var chords: [KeyChord: HotkeyAction] = [:]
  /// True from the moment the tap sees the overlay hotkey until the overlay hides. While set,
  /// every keyDown is swallowed and forwarded to the overlay (the overlay chord, with or without
  /// ⇧, steps the selection).
  var overlayVisible = false
  /// True while the key press that opened the overlay may still be held: its auto-repeats are
  /// swallowed (holding the chord to open must not start stepping). Cleared by any fresh keyDown.
  var openingPressHeld = false
  /// While set (e.g. the Settings window is recording a chord), the tap matches nothing and
  /// passes every event through.
  var paused = false
  /// Hold-and-release: set when the overlay chord opens the overlay with ⌘/⌥/⌃ held; releasing
  /// them picks the selection. Fed from keyDown and flagsChanged events.
  var hold = HoldToSwitch()
  /// `[ui] hold_to_switch`.
  var holdToSwitch = true
  /// The overlay chord has ⌘ (e.g. ⌘⇥): while it is open, ⌘ is held like ⌥ after ⌥⇥, so ⌘L
  /// reads as `l`. Otherwise ⌘-chords in the overlay are swallowed uninterpreted.
  var cmdOverlay = false
  /// `[keys] group_jump`: these modifiers plus 1–9 jump straight to that group. nil = off.
  var groupJump: Set<Modifier>?
}

/// Why global hotkeys are paused (see `Controller.setHotkeysPaused`).
enum HotkeyPauseReason: Hashable {
  /// The Settings window is key.
  case settingsWindow
  /// The Settings window is recording a chord.
  case recording
}

/// What the tap callback decided for one keyDown.
private enum TapDecision {
  case pass
  case swallow
  case hotkey(HotkeyAction)
  /// `[keys] group_jump` plus a digit: jump straight to group `n` (1–9).
  case groupJump(Int)
  /// The overlay chord (`back`: plus ⇧) while the overlay is open: steps the selection.
  case step(back: Bool)
  case overlayKey
}

/// Carries a copied keyDown from the tap thread to main, where it is translated with AppKit.
private struct EventBox: @unchecked Sendable {
  let event: CGEvent
}

@MainActor
final class Controller {
  let tracker: WindowTracker
  let configFile: ConfigFile
  var store: GroupStore
  var history = History()
  /// Sticky jump labels for every tracked item, synced eagerly as windows come and go.
  private(set) var labels = LabelBook()
  /// Past stores, pushed before each overlay effect that changed the store; `u` pops one.
  private var undoStack = UndoStack<GroupStore>()
  /// The focused key whose anchor is `history.current`: lets a later snapshot replace a
  /// stand-in anchor with the window itself once it is listed.
  private var anchoredFocus: WindowKey?
  /// Whether recording that anchor moved `history.current` (false when the anchor already was
  /// current, e.g. ⌘N: the new window's stand-in is the window it was opened from).
  private var anchorShiftedHistory = false
  /// A window Jumplist switched to and already recorded as current, until macOS reports a focus
  /// change: meanwhile the tracker's focus is stale, so `windowsChanged` must not "correct" the
  /// history back to it.
  private var awaitingFocus: WindowKey?

  private let tapState = OSAllocatedUnfairLock(initialState: TapState())
  private var tap: EventTap?
  private let panel = OverlayPanel()
  private let hud = HudPanel()
  private var overlay: OverlayState?
  private var mouseMonitor: Any?
  /// A held overlay's delayed panel show (see `holdShowDelay`).
  private var pendingShow: DispatchWorkItem?
  private var tapRetryTimer: Timer?
  private var tapRetries = 0
  /// False while the event tap could not be created; global hotkeys do nothing then.
  private(set) var hotkeysAvailable = false {
    didSet { updateSystemSwitcher() }
  }
  /// The overlay chord is ⌘⇥ (`ownsCommandTab`).
  private var ownsCmdTab = false
  /// `[ui]` settings from the last applied config.
  private var ui = UISettings.defaults
  /// Why global hotkeys are paused; empty when they are live.
  private var pauseReasons: Set<HotkeyPauseReason> = []
  /// True while the Settings window is key: global hotkeys are ignored then.
  var isSettingsKey: () -> Bool = { false }
  /// Called on main when `hotkeysAvailable` changes.
  var onHotkeysAvailabilityChange: (() -> Void)?
  private let log = Logger(subsystem: "local.jumplist.Jumplist", category: "controller")

  init(tracker: WindowTracker, configFile: ConfigFile) {
    self.tracker = tracker
    self.configFile = configFile
    self.store = GroupStore(groupNames: configFile.config.groups)
    apply(config: configFile.config)

    tracker.onChange = { [weak self] in self?.windowsChanged() }
    tracker.onFocus = { [weak self] key in self?.focused(key) }
    tracker.onActivate = { [weak self] _ in self?.appActivated() }
    tracker.start()
    syncLabels()

    let tap = EventTap(
      mask: CGEventMask(1 << CGEventType.keyDown.rawValue)
        | CGEventMask(1 << CGEventType.flagsChanged.rawValue),
      handler: Self.makeTapHandler(
        state: tapState,
        perform: { [weak self] action, start in self?.perform(action, since: start) },
        groupJump: { [weak self] n in self?.performGroupJump(n) },
        step: { [weak self] back in self?.overlayHotkeyWhileOpen(back: back) },
        release: { [weak self] in self?.holdReleased() },
        overlayEvent: { [weak self] event in self?.handleOverlayEvent(event) }),
      onDisabled: { [weak self] in
        DispatchQueue.main.async { MainActor.assumeIsolated { self?.tapWasDisabled() } }
      })
    self.tap = tap
    panel.onPress = { [weak self] in self?.overlayPressed() }
    panel.onClick = { [weak self] key in self?.overlayClicked(key) }
    panel.onDrop = { [weak self] key, target in self?.overlayDropped(key, target) }
    hotkeysAvailable = tap.start()
    if !hotkeysAvailable {
      log.error("event tap unavailable; hotkeys disabled, retrying")
      scheduleTapRetry()
    }
  }

  /// Retries creating the event tap every 2 s (while Accessibility is trusted), a bounded
  /// number of times. The menu shows hotkeys as unavailable meanwhile.
  private func scheduleTapRetry() {
    guard tapRetryTimer == nil else { return }
    tapRetries = 0
    tapRetryTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.retryTap() }
    }
  }

  private func retryTap() {
    tapRetries += 1
    if AXIsProcessTrusted(), tap?.start() == true {
      log.notice("event tap started after \(self.tapRetries) retries")
      hotkeysAvailable = true
      onHotkeysAvailabilityChange?()
    } else if tapRetries < 15 {
      return
    } else {
      log.error("event tap still unavailable; giving up retries")
    }
    tapRetryTimer?.invalidate()
    tapRetryTimer = nil
  }

  /// `fromDisk` (a load or an external edit): the file's group list replaces the store's and the
  /// undo stack is cleared. A Settings-window write (`fromDisk == false`) only applies hotkeys
  /// and `[ui]`, leaving groups and undo untouched.
  func apply(config: Config, fromDisk: Bool = true) {
    if fromDisk {
      store.setGroupNames(config.groups)
      // The file is the source of truth now: an undo must not restore a pre-load group list.
      undoStack = UndoStack()
    }
    var map: [KeyChord: HotkeyAction] = [:]
    for (action, chord) in config.keys { map[chord] = action }
    let snapshot = map
    ownsCmdTab = ownsCommandTab(config.keys)
    let cmdOverlay = config.keys[.overlay]?.modifiers.contains(.cmd) ?? false
    let holdToSwitch = config.ui.holdToSwitch
    let groupJump = armedGroupJump(config.groupJump, keys: config.keys)
    tapState.withLock { s in
      s.chords = snapshot
      s.holdToSwitch = holdToSwitch
      s.cmdOverlay = cmdOverlay
      s.groupJump = groupJump
      // Turning it off mid-hold must not switch on the coming release.
      if !holdToSwitch { s.hold.reset() }
    }
    ui = config.ui
    if !ui.switchPopup { hud.hide() }
    hud.showLabels = ui.jumpLabels
    panel.showHints = ui.keyHints
    panel.singleGroupName = ui.singleGroupName
    panel.showModeBadge = ui.modeBadge
    panel.layout = ui.layout
    updateSystemSwitcher()
    refreshOverlay()
  }

  /// The system switcher is off while Jumplist owns ⌘⇥ and its tap is live, and while a chord is
  /// being recorded (so ⌘⇥ can be recorded); on otherwise — including while the Settings window
  /// pauses hotkeys, so ⌘⇥ there still switches apps.
  private func updateSystemSwitcher() {
    let recording = pauseReasons.contains(.recording)
    let live = ownsCmdTab && hotkeysAvailable && pauseReasons.isEmpty
    SystemSwitcher.setEnabled(!(recording || live))
  }

  /// Pauses (or resumes) global hotkeys for `reason`: while any reason holds, the tap passes
  /// every event through. Reasons are independent, so ending a recording does not resume
  /// hotkeys while the Settings window is still key (and vice versa). An overlay that is
  /// somehow open is closed, since it would no longer receive keys.
  func setHotkeysPaused(_ paused: Bool, reason: HotkeyPauseReason) {
    if paused { pauseReasons.insert(reason) } else { pauseReasons.remove(reason) }
    let any = !pauseReasons.isEmpty
    tapState.withLock { $0.paused = any }
    if any, overlay != nil { hideOverlay() }
    updateSystemSwitcher()
  }

  /// The frame that picks the overlay/HUD screen: nil (the mouse's screen) with
  /// `overlay_screen = "mouse"`.
  private func screenFrame(of key: WindowKey?) -> CGRect? {
    ui.overlayScreen == .mouse ? nil : tracker.currentFrame(of: key)
  }

  private func showHud(_ message: HudMessage, near key: WindowKey?) {
    guard ui.switchPopup else { return }
    hud.show(message, frame: screenFrame(of: key))
  }

  /// Columns for the overlay and hotkeys, from the tracker's cached snapshot (no AX).
  func columns() -> [Column] {
    labeled(store.columns(for: tracker.instances), with: labels)
  }

  /// Gives every tracked item a label, newcomers in visual order (groups left to right, then
  /// other); existing labels stay put.
  private func syncLabels() {
    labels.sync(store.columns(for: tracker.instances).flatMap { $0.items.map(\.key) }, alive: tracker.aliveKeys)
  }

  // MARK: Tracker hooks

  /// History records anchors (listed items), so ⌥` and group jumps work even while the focused
  /// window itself isn't listed.
  func focused(_ key: WindowKey) {
    awaitingFocus = nil
    guard let anchor = anchorKey(focused: key, columns: columns()) else { return }
    anchoredFocus = key
    anchorShiftedHistory = anchor != history.current
    history.recordActivation(anchor, group: store.group(of: anchor) ?? otherGroupName)
  }

  /// ⌘⇥'s "previous window": the most recent other window in the history, else the window just
  /// behind the current one on screen (no history yet, e.g. right after launch).
  private func previousWindow(_ columns: [Column]) -> WindowKey? {
    toggleTarget(history: history, columns: columns)
      ?? windowBehind(
        excluding: Set([history.current, focusAnchor(columns)].compactMap { $0 }), stacking: Self.stackingOrder(),
        columns: columns)
  }

  /// Normal windows (layer 0) front to back, on every Space: windows on other Spaces keep the
  /// place they had when last used, so this is a recency order even with one app per Space
  /// (on-screen windows alone are only the current Space's).
  private static func stackingOrder() -> [UInt32] {
    guard let info = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID)
      as? [[String: Any]]
    else { return [] }
    return info.compactMap { w in
      guard (w[kCGWindowLayer as String] as? Int) == 0 else { return nil }
      return (w[kCGWindowNumber as String] as? NSNumber)?.uint32Value
    }
  }

  /// The listed item standing for the focused window (see `anchorKey`).
  private func focusAnchor(_ columns: [Column]) -> WindowKey? {
    anchorKey(focused: tracker.focusedKey, columns: columns)
  }

  /// Keyboard-trap guard: any app activation (click, Dock, ⌘⇥ handled elsewhere) closes the
  /// overlay, synchronously from the NSWorkspace notification.
  func appActivated() {
    if overlay != nil { hideOverlay() }
  }

  func windowsChanged() {
    let keys = tracker.instances.map(\.key)
    // Tags survive while the WindowServer still lists the window, even if it's briefly unlisted.
    let alive = tracker.aliveKeys
    store.prune(keeping: keys, alive: alive)
    syncLabels()
    let cols = columns()
    if awaitingFocus != nil, tracker.focusedKey == awaitingFocus { awaitingFocus = nil }
    if awaitingFocus == nil, let f = tracker.focusedKey {
      if f != anchoredFocus {
        focused(f)  // focus was recorded before its app had anything listed
      } else if let a = anchorKey(focused: f, columns: cols), a != history.current {
        // The focused window is listed now (or its stand-in changed): it replaces the stand-in,
        // or, when the stand-in was the item focus came from, becomes current after it.
        let group = store.group(of: a) ?? otherGroupName
        if anchorShiftedHistory {
          history.replaceCurrent(a, group: group)
        } else {
          history.recordActivation(a, group: group)
          anchorShiftedHistory = true
        }
      }
    }
    let present = Set(keys)
    var known = Set(history.lastUsedInGroup.values)
    if let c = history.current { known.insert(c) }
    if let p = history.previous { known.insert(p) }
    for key in known where !present.contains(key) && !alive.contains(key) { history.forget(key) }
    refreshOverlay()
  }

  // MARK: Hotkeys

  /// Builds the tap handler. Runs inside the tap callback: only consults the lock-protected
  /// snapshot and reads the event, then hops to main for the work.
  ///
  /// Hold-and-release: every event updates `TapState.hold` from its modifier flags before a
  /// chord press is counted, so a release is always seen before a later step. `flagsChanged`
  /// events always pass through and matter only while the overlay is visible; an armed release
  /// calls `release` on main.
  nonisolated private static func makeTapHandler(
    state: OSAllocatedUnfairLock<TapState>,
    perform: @escaping @MainActor @Sendable (HotkeyAction, ContinuousClock.Instant) -> Void,
    groupJump: @escaping @MainActor @Sendable (Int) -> Void,
    step: @escaping @MainActor @Sendable (Bool) -> Void,
    release: @escaping @MainActor @Sendable () -> Void,
    overlayEvent: @escaping @MainActor @Sendable (CGEvent) -> Void
  ) -> @Sendable (CGEvent) -> Bool {
    return { event in
      if event.type == .flagsChanged {
        let now = modifiers(of: event.flags)
        let fire = state.withLock { s in
          guard !s.paused, s.overlayVisible else { return false }
          return s.hold.modifiersChanged(to: now)
        }
        if fire { DispatchQueue.main.async { MainActor.assumeIsolated { release() } } }
        return false
      }
      let start = ContinuousClock.now
      let chord = chord(from: event)
      let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
      let (decision, released): (TapDecision, Bool) = state.withLock { s in
        if s.paused { return (.pass, false) }
        let action = s.chords[chord]
        if s.overlayVisible {
          // A release whose flagsChanged was missed still ends the hold before this key counts.
          // Deliberate: that key then triggers the switch (via `release`) and is itself dropped.
          let released = s.hold.modifiersChanged(to: chord.modifiers)
          if !isRepeat {
            s.openingPressHeld = false
          } else if s.openingPressHeld {
            return (.swallow, released)
          }
          // The overlay chord steps forward, the chord plus ⇧ steps back (repeats keep stepping).
          if action == .overlay {
            return (.step(back: false), released)
          }
          if chord.modifiers.contains(.shift) {
            var plain = chord
            plain.modifiers.remove(.shift)
            if s.chords[plain] == .overlay {
              return (.step(back: true), released)
            }
          }
          if chord.modifiers.contains(.cmd), !s.cmdOverlay { return (.swallow, released) }
          return (.overlayKey, released)
        }
        guard let action else {
          // Direct group keys: only while the overlay is closed (there, digits are counts).
          if let mods = s.groupJump, chord.modifiers == mods,
             let i = digitKeyCodes1to9.firstIndex(of: chord.keyCode) {
            return (isRepeat ? .swallow : .groupJump(i + 1), false)
          }
          return (.pass, false)
        }
        if isRepeat { return (.swallow, false) }  // global hotkeys ignore auto-repeat
        // Claim the keyboard now so keys typed before the panel appears go to the overlay
        // (main-queue order guarantees they are handled after it opens).
        if action == .overlay {
          s.overlayVisible = true
          s.openingPressHeld = true
          // Only ⌘ ⌥ ⌃ can be held to switch on release; without one, arming is impossible.
          let held = s.holdToSwitch ? chord.modifiers.intersection([.cmd, .alt, .ctrl]) : []
          s.hold.opened(holding: held)
        }
        return (.hotkey(action), false)
      }
      if released { DispatchQueue.main.async { MainActor.assumeIsolated { release() } } }
      switch decision {
      case .pass:
        return false
      case .swallow:
        return true
      case .hotkey(let action):
        DispatchQueue.main.async { MainActor.assumeIsolated { perform(action, start) } }
        return true
      case .groupJump(let n):
        DispatchQueue.main.async { MainActor.assumeIsolated { groupJump(n) } }
        return true
      case .step(let back):
        DispatchQueue.main.async { MainActor.assumeIsolated { step(back) } }
        return true
      case .overlayKey:
        // Translate on main: NSEvent/keyboard-layout APIs are kept off the tap thread.
        if let copy = event.copy() {
          let box = EventBox(event: copy)
          DispatchQueue.main.async { MainActor.assumeIsolated { overlayEvent(box.event) } }
        }
        return true
      }
    }
  }

  /// Maps a keyDown swallowed for the overlay to an `OverlayKey`.
  static func overlayKey(for event: CGEvent) -> OverlayKey? {
    let control = event.flags.contains(.maskControl)
    // ⌘ (still held after ⌘⇥) is ignored like ⌥: ⌘L reads as `l`.
    let option = event.flags.contains(.maskAlternate) || event.flags.contains(.maskCommand)
    let shift = event.flags.contains(.maskShift)
    let ns = NSEvent(cgEvent: event)
    // With ⌃ held, `.characters` is a control code (⌃N → U+000E); with ⌥ still held after
    // ⌥⇥, it is the Option character (⌥J → ∆). Both ignore those modifiers but keep Shift.
    let characters = (control || option) ? ns?.charactersIgnoringModifiers : ns?.characters
    let code = UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
    return JumplistCore.overlayKey(keyCode: code, characters: characters, control: control, option: option, shift: shift)
  }

  nonisolated static func chord(from event: CGEvent) -> KeyChord {
    let code = UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
    return KeyChord(keyCode: code, modifiers: modifiers(of: event.flags))
  }

  nonisolated static func modifiers(of flags: CGEventFlags) -> Set<Modifier> {
    var mods: Set<Modifier> = []
    if flags.contains(.maskCommand) { mods.insert(.cmd) }
    if flags.contains(.maskAlternate) { mods.insert(.alt) }
    if flags.contains(.maskControl) { mods.insert(.ctrl) }
    if flags.contains(.maskShift) { mods.insert(.shift) }
    return mods
  }

  func perform(_ action: HotkeyAction, since start: ContinuousClock.Instant = .now) {
    if isSettingsKey() {
      // The tap claimed the keyboard for the overlay chord; give it back.
      if action == .overlay, overlay == nil {
        tapState.withLock { s in
          s.overlayVisible = false
          s.hold.reset()
        }
      }
      return
    }
    let target: WindowKey?
    switch action {
    case .overlay:
      openOverlay(since: start)
      return
    case .nextInGroup, .prevInGroup:
      let cols = columns()
      target = targetInGroup(
        frontmost: focusAnchor(cols), columns: cols, action == .nextInGroup ? .next : .prev)
    case .nextGroup, .prevGroup:
      let cols = columns()
      target = targetGroup(
        frontmost: focusAnchor(cols), columns: cols, history: history,
        action == .nextGroup ? .next : .prev)
    case .last:
      target = previousWindow(columns())
    }
    let cols = columns()
    let message = hudMessage(
      action: action, from: focusAnchor(cols), target: target, columns: cols)
    guard overlay == nil else { return }
    if let target {
      if switchTo(target) {
        showHud(message, near: target)
      } else {
        showHud(hudWindowClosed, near: tracker.focusedKey)
      }
    } else {
      showHud(message, near: tracker.focusedKey)
    }
  }

  /// `[keys] group_jump` + `n`: switches to group `n`'s last-used (else first) window and shows
  /// its strip, even when that window is already focused; "No group n" when there is none.
  func performGroupJump(_ n: Int) {
    guard !isSettingsKey(), overlay == nil else { return }
    let cols = columns()
    guard let target = targetGroupNumber(n, columns: cols, history: history) else {
      showHud(hudNoGroup(n), near: tracker.focusedKey)
      return
    }
    // `from: nil`: the strip is built for the target even when it is the current window.
    let message = hudMessage(action: .nextGroup, from: nil, target: target, columns: cols)
    if switchTo(target) {
      showHud(message, near: target)
    } else {
      showHud(hudWindowClosed, near: tracker.focusedKey)
    }
  }

  /// Focuses `key` unless it is gone: a window must still be in the tracker's cache and still
  /// listed by the WindowServer (the cache can lag a close; raising a dead window ID would bring
  /// the app forward on another window), and a windowless app item's process must still be
  /// running. A gone item is dropped silently and its app re-enumerated.
  /// `reopen` (⇧⏎) asks a windowless app to show a window regardless of `[ui] windowless`.
  @discardableResult
  private func switchTo(_ key: WindowKey, reopen: Bool = false) -> Bool {
    let window = tracker.trackedWindow(key)
    if key.windowID != nil {
      guard window != nil else {
        log.debug("switch target window gone: \(key.pid) \(key.windowID ?? 0)")
        return false
      }
      guard WindowTracker.windowExists(key) else {
        log.notice("switch target window closed: \(key.pid) \(key.windowID ?? 0); re-enumerating")
        tracker.refresh(key.pid)
        return false
      }
    } else {
      guard let app = NSRunningApplication(processIdentifier: key.pid), !app.isTerminated else {
        log.debug("switch target app gone: \(key.pid)")
        return false
      }
    }
    Focus.activate(key, window: window, reopen: reopen || ui.windowless == .reopen)
    // Recorded now, not when macOS reports the focus change: that report can lag (or never come,
    // e.g. some apps across Spaces), and a quick second ⌘⇥ would otherwise start on the window
    // it just switched to. A different window actually taking focus is recorded when reported.
    history.recordActivation(key, group: store.group(of: key) ?? otherGroupName)
    // Already focused (no change will be reported): nothing to wait for.
    awaitingFocus = tracker.focusedKey == key ? nil : key
    return true
  }

  // MARK: Overlay

  private func openOverlay(since start: ContinuousClock.Instant) {
    guard overlay == nil else { return }  // already open: ignore the hotkey
    // The tap may have claimed the keyboard (`overlayVisible`) just before a pause; give it back.
    guard !isSettingsKey(), !tapState.withLock({ $0.paused }) else {
      tapState.withLock { s in
        s.overlayVisible = false
        s.hold.reset()
      }
      return
    }
    hud.hide()
    tracker.dropExitedApps()
    let cols = columns()
    let holding = tapState.withLock { s in
      // The tap claimed the keyboard (and set up the hold) for a chord press; any other way of
      // opening (e.g. a menu) cannot be held, so it can never switch on release.
      if !s.overlayVisible { s.hold.opened(holding: []) }
      s.overlayVisible = true
      return s.hold.openedHeld
    }
    // Held like ⌘⇥: start on the previous window, so a quick tap flips back.
    let initial = holding ? previousWindow(cols) ?? focusAnchor(cols) : focusAnchor(cols)
    func id(_ k: WindowKey?) -> String { k.map { "\($0.pid)/\($0.windowID.map(String.init) ?? "-")" } ?? "nil" }
    // Why the overlay starts where it does (`log stream --level debug …` to see it).
    log.debug(
      "overlay open: held=\(holding) focused=\(id(self.tracker.focusedKey), privacy: .public) anchor=\(id(self.focusAnchor(cols)), privacy: .public) current=\(id(self.history.current), privacy: .public) recent=\(self.history.recent.prefix(3).map(id).joined(separator: ","), privacy: .public) toggle=\(id(toggleTarget(history: self.history, columns: cols)), privacy: .public) stacking=\(Self.stackingOrder().prefix(4).map(String.init).joined(separator: ","), privacy: .public) initial=\(id(initial), privacy: .public)")
    var state = OverlayState(
      columns: cols, groupNames: store.groupNames, selecting: initial, jumpLabels: ui.jumpLabels)
    state.layout = ui.layout
    overlay = state
    installMouseMonitor()
    if holding {
      // A quick tap (released within the delay) switches without the panel ever flashing.
      let work = DispatchWorkItem { [weak self] in self?.showPanelNow() }
      pendingShow = work
      DispatchQueue.main.asyncAfter(deadline: .now() + Self.holdShowDelay, execute: work)
    } else {
      showPanelNow()
    }
    let elapsed = (ContinuousClock.now - start).components
    let ms = Double(elapsed.seconds) * 1000 + Double(elapsed.attoseconds) / 1e15
    log.debug("overlay shown \(ms, format: .fixed(precision: 1)) ms after tap")
  }

  /// How long a held overlay chord waits before showing the panel (⌘⇥ shows nothing on a tap).
  static let holdShowDelay: TimeInterval = 0.1

  /// Shows the panel for the current overlay state, once (cancels a pending delayed show).
  private func showPanelNow() {
    pendingShow?.cancel()
    pendingShow = nil
    guard let state = overlay, !panel.isVisible else { return }
    panel.show(
      state, groupNames: store.groupNames, focusedKey: tracker.focusedKey,
      focusedFrame: screenFrame(of: tracker.focusedKey))
  }

  private func hideOverlay() {
    pendingShow?.cancel()
    pendingShow = nil
    tapState.withLock { s in
      s.overlayVisible = false
      s.hold.reset()
    }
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

  /// The overlay hotkey pressed while the overlay is open steps to the next item (with ⇧, the
  /// previous one), like ⇥/⇧⇥.
  private func overlayHotkeyWhileOpen(back: Bool) {
    guard overlay != nil else { return }
    handleOverlayKey(back ? .backtab : .tab)
  }

  /// The overlay chord's modifiers were released: switch to the selection exactly as ⏎ does.
  /// Not once a mode was entered (`keepsOpen`): a release must never commit a tag, filter,
  /// rename or help, and the overlay then stays until ⏎ or Esc. It shows now if it was waiting.
  private func holdReleased() {
    guard let state = overlay else { return }
    guard case .normal = state.mode, !state.keepsOpen else { return showPanelNow() }
    handleOverlayKey(.enter)
  }

  /// The mouse touched the overlay: from now on releasing a held chord doesn't switch.
  private func overlayPressed() {
    guard var state = overlay else { return }
    state.pin()
    overlay = state
  }

  /// A click on a window switches to it, like ⏎ (normal mode only; checked by the panel).
  private func overlayClicked(_ key: WindowKey) {
    guard overlay != nil else { return }
    apply(.switchTo(key))
  }

  /// A window dropped at `target`: moved there, and selected.
  private func overlayDropped(_ key: WindowKey, _ target: DropTarget) {
    guard overlay != nil else { return }
    apply(.place(key, group: target.group, before: target.before))
    guard var state = overlay else { return }
    state.select(key)
    overlay = state
    panel.update(state, groupNames: store.groupNames)
  }

  private func handleOverlayEvent(_ event: CGEvent) {
    // Keys queued before a hide are dropped.
    guard overlay != nil, let key = Self.overlayKey(for: event) else { return }
    handleOverlayKey(key)
  }

  private func handleOverlayKey(_ key: OverlayKey) {
    guard var state = overlay else { return }
    // While dragging, Esc cancels the drag and every other key is ignored.
    if panel.isDragging {
      if key == .escape { panel.cancelDrag() }
      return
    }
    let effect = state.handle(key)
    overlay = state
    if state.keepsOpen { showPanelNow() }  // a mode needs the panel, even within the delay
    guard let effect else {
      panel.update(state, groupNames: store.groupNames)
      return
    }
    apply(effect)
  }

  private func apply(_ effect: OverlayEffect) {
    let present = Set(tracker.instances.map(\.key))
    let before = store
    switch effect {
    case .close:
      hideOverlay()
      return
    case .switchTo(let key, let reopen):
      hideOverlay()
      switchTo(key, reopen: reopen)
      return
    case .tag(let key, let group, let alias):
      if present.contains(key) { store.tag(key, into: group, alias: alias) }
      regrouped(key)
    case .untag(let key):
      if present.contains(key) { store.untag(key) }
      regrouped(key)
    case .moveGroup(let key, let delta):
      if present.contains(key) {
        let shown = Set(columns().filter { !$0.isOther }.map(\.name))
        store.moveToAdjacentGroup(key, delta: delta, visible: shown)
      }
      regrouped(key)
    case .place(let key, let group, let before):
      let shown = columns().first { dropGroup($0) == group }?.items.map(\.key) ?? []
      // A group removed mid-drag (config reload) is not re-created by a drop.
      let groupGone = group.map { g in !store.groupNames.contains { $0.caseInsensitiveCompare(g) == .orderedSame } } ?? false
      if present.contains(key), !groupGone {
        let was = store
        store.place(key, inGroup: group, before: before, shown: shown)
        if store != was { regrouped(key) }
      }
    case .reorder(let key, let delta):
      let other = columns().first(where: \.isOther)?.items.map(\.key) ?? []
      if present.contains(key) { store.reorder(key, delta: delta, other: other) }
    case .moveAlong(let key, let delta):
      if present.contains(key) { store.moveAlong(key, delta: delta, columns: columns()) }
      regrouped(key)
    case .moveToNeighbourStart(let key, let delta):
      if present.contains(key) { store.moveToNeighbourStart(key, delta: delta, columns: columns()) }
      regrouped(key)
    case .renameGroup(let from, let to):
      if store.renameGroup(from, to: to) {
        history.renameGroup(from: from, to: to.trimmingCharacters(in: .whitespacesAndNewlines))
      }
    case .shiftGroup(let name, let delta):
      // Moves past the next shown group, so the column visibly moves (hidden groups are skipped).
      let shown = Set(columns().filter { !$0.isOther }.map(\.name))
      store.moveGroupName(name, by: delta, visible: shown)
    case .deleteGroup(let name):
      store.deleteGroup(name)
    case .undo:
      guard var previous = undoStack.pop() else {
        refreshOverlay()  // clears a stale count/status even when there is nothing to undo
        return
      }
      // Windows closed since are dropped; undo never brings back a gone window.
      previous.prune(keeping: tracker.instances.map(\.key), alive: tracker.aliveKeys)
      store = previous
    }
    if effect != .undo, store != before { undoStack.push(before) }
    // Every change to the group list (create, rename, reorder, delete, undo) is written back.
    if store.groupNames != before.groupNames { configFile.writeGroups(names: store.groupNames) }
    refreshOverlay()
  }

  /// The current item may have changed group: it becomes that group's last-used item.
  private func regrouped(_ key: WindowKey) {
    history.noteRegrouped(key, group: store.group(of: key) ?? otherGroupName)
  }

  /// Rebuilds the overlay's columns after a store or window change (no-op when hidden).
  private func refreshOverlay() {
    guard var state = overlay else { return }
    state.refresh(columns: columns(), groupNames: store.groupNames)
    state.layout = ui.layout  // a layout change applies to an open overlay
    overlay = state
    panel.update(state, groupNames: store.groupNames)
  }
}
