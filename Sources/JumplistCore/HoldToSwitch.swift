/// Tracks whether the overlay was opened by holding a modifier, so releasing it picks the
/// selection (like ⌘⇥). No clock: the caller feeds it events. Whether a mode kept the overlay
/// open is `OverlayState.keepsOpen`, checked by the caller when the release fires.
public struct HoldToSwitch: Equatable, Sendable {
  private var held: Set<Modifier> = []
  private var holding = false
  /// Opened by a held chord: stays true after the release, until `reset` (the overlay hides). The
  /// opener reads this, not `isHolding`: a quick tap may be released before it runs.
  public private(set) var openedHeld = false

  public init() {}

  /// The overlay opened while `m` was held. An empty `m` means no hold.
  public mutating func opened(holding m: Set<Modifier>) {
    held = m; holding = !m.isEmpty; openedHeld = holding
  }

  /// True while the opening modifiers are still held.
  public var isHolding: Bool { holding }

  /// True exactly once: when `now` no longer contains all held modifiers. The hold then ends.
  public mutating func modifiersChanged(to now: Set<Modifier>) -> Bool {
    guard holding, !held.isSubset(of: now) else { return false }
    holding = false
    return true
  }

  public mutating func reset() { held = []; holding = false; openedHeld = false }
}
