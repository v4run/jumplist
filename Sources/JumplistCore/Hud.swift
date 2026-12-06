import Foundation

public enum HudMessage: Equatable, Sendable {
    case strip(HudStrip)
    case noTarget(String)
}

/// The switch popup's strip: a window of at most 9 items of the target's group, in stable order.
public struct HudStrip: Equatable, Sendable {
    public var group: String
    public var number: Int?
    public var items: [Item]
    public var selected: Int
    public var hiddenBefore: Int
    public var hiddenAfter: Int
    public init(group: String, number: Int?, items: [Item], selected: Int, hiddenBefore: Int, hiddenAfter: Int) {
        self.group = group; self.number = number; self.items = items; self.selected = selected
        self.hiddenBefore = hiddenBefore; self.hiddenAfter = hiddenAfter
    }
}

/// Shown when the switch target turned out to be gone.
public let hudWindowClosed = HudMessage.noTarget("Window closed")

/// Shown when a direct group key names a group that does not exist (or is empty).
public func hudNoGroup(_ n: Int) -> HudMessage { .noTarget("No group \(n)") }

/// What the switch HUD says after a global hotkey. A nil target, or one equal to `from` for the
/// in-group and group actions, means there was nowhere to go. `position`/`total` count within the
/// target's column; `group` is the column name (`other` for the untagged column).
public func hudMessage(action: HotkeyAction, from: WindowKey?, target: WindowKey?, columns: [Column]) -> HudMessage {
    func none() -> HudMessage {
        switch action {
        case .nextInGroup, .prevInGroup:
            let col = from.flatMap { f in columns.first { $0.items.contains { $0.key == f } } }
            return .noTarget("No other window in \(col.map { $0.isOther ? otherGroupName : $0.name } ?? otherGroupName)")
        case .nextGroup, .prevGroup: return .noTarget("No other group")
        case .overlay: return .noTarget("No other group")  // never asked: the hotkey opens the overlay
        case .last: return .noTarget("No previous window")
        }
    }
    guard let target else { return none() }
    if target == from, action != .last { return none() }
    guard let col = columns.first(where: { $0.items.contains { $0.key == target } }),
          let i = col.items.firstIndex(where: { $0.key == target }) else { return none() }
    let n = col.items.count, size = 9
    let start = n <= size ? 0 : min(max(i - size / 2, 0), n - size)
    let end = min(start + size, n)
    return .strip(HudStrip(group: col.isOther ? otherGroupName : col.name, number: col.number,
                           items: Array(col.items[start..<end]), selected: i - start,
                           hiddenBefore: start, hiddenAfter: n - end))
}
