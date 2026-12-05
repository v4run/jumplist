import Foundation

public enum HudMessage: Equatable, Sendable {
    case target(group: String, position: Int, total: Int, title: String, subtitle: String?)
    case noTarget(String)
}

/// Shown when the switch target turned out to be gone.
public let hudWindowClosed = HudMessage.noTarget("Window closed")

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
    let item = col.items[i]
    return .target(group: col.isOther ? otherGroupName : col.name, position: i + 1,
                   total: col.items.count, title: item.title, subtitle: item.subtitle)
}
