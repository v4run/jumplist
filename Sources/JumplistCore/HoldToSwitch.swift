/// Tracks whether the switch popup was opened by holding a modifier and should commit on release.
/// No clock: the caller feeds it events.
public struct HoldToSwitch: Equatable, Sendable {
  private var held: Set<Modifier> = []
  private var holding = false
  private var armed = false

  public init() {}

  /// The popup opened while `m` was held. An empty `m` means arming is impossible.
  public mutating func opened(holding m: Set<Modifier>) {
    held = m; holding = !m.isEmpty; armed = false
  }

  /// A step while the modifier is still held arms the release-to-switch.
  public mutating func chordPressed() { if holding { armed = true } }

  public mutating func otherKey() { armed = false }

  /// True exactly once: when armed and `now` no longer contains all held modifiers.
  /// After the first release the hold is over, armed or not.
  public mutating func modifiersChanged(to now: Set<Modifier>) -> Bool {
    guard holding, !held.isSubset(of: now) else { return false }
    let fire = armed
    holding = false; armed = false
    return fire
  }

  public mutating func reset() { held = []; holding = false; armed = false }
}
