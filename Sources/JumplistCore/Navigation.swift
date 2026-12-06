import Foundation

public struct History: Equatable, Sendable {
    public private(set) var current: WindowKey?
    /// Earlier windows, most recent first (never `current`, no repeats, at most `recentLimit`).
    /// A closed one drops out and the one before it takes its place, so "previous window" never
    /// runs dry while older windows remain.
    public private(set) var recent: [WindowKey]
    public private(set) var lastUsedInGroup: [String: WindowKey]

    static let recentLimit = 20

    /// The window before `current`.
    public var previous: WindowKey? { recent.first }

    public init() {
        current = nil
        recent = []
        lastUsedInGroup = [:]
    }

    /// `group` is the group name, or `otherGroupName` for untagged instances.
    public mutating func recordActivation(_ key: WindowKey, group: String) {
        if key != current {
            if let c = current { recent.insert(c, at: 0) }
            current = key
            recent.removeAll { $0 == key }
            if recent.count > Self.recentLimit { recent.removeLast(recent.count - Self.recentLimit) }
        }
        lastUsedInGroup[group] = key
    }

    /// `key` moved to `group` (tagged, untagged or moved): if it is the current item, it becomes
    /// that group's last-used item, so a group jump back lands on it.
    public mutating func noteRegrouped(_ key: WindowKey, group: String) {
        guard key == current else { return }
        lastUsedInGroup[group] = key
    }

    /// The current item was a stand-in (`anchorKey`) for a focused window that is now listed:
    /// replaces it without making the stand-in the previous item.
    public mutating func replaceCurrent(_ key: WindowKey, group: String) {
        current = key
        recent.removeAll { $0 == key }
        lastUsedInGroup[group] = key
    }

    /// Group `old` was renamed to `new`: its last-used item carries over.
    public mutating func renameGroup(from old: String, to new: String) {
        guard old != new, let key = lastUsedInGroup.removeValue(forKey: old) else { return }
        lastUsedInGroup[new] = key
    }

    public mutating func forget(_ key: WindowKey) {
        if current == key { current = nil }
        recent.removeAll { $0 == key }
        lastUsedInGroup = lastUsedInGroup.filter { $0.value != key }
    }
}

public enum Direction: Sendable { case next, prev }

private func step(_ index: Int, _ count: Int, _ dir: Direction) -> Int {
    switch dir {
    case .next: return (index + 1) % count
    case .prev: return (index - 1 + count) % count
    }
}

/// The listed item that stands for the focused window: `focused` itself when listed; else (a
/// filtered window, `(pid, nil)` for an app that has windows, or a window not cached yet) the
/// same app's first listed item in column order, which is its `(pid, nil)` item when it has no
/// listed windows. nil when the app has nothing listed.
public func anchorKey(focused: WindowKey?, columns: [Column]) -> WindowKey? {
    guard let f = focused else { return nil }
    let items = columns.lazy.flatMap(\.items)
    if items.contains(where: { $0.key == f }) { return f }
    return items.first { $0.key.pid == f.pid }?.key
}

/// Next/previous item within the frontmost instance's column, wrapping.
/// Unknown frontmost targets the first item of the first column.
public func targetInGroup(frontmost: WindowKey?, columns: [Column], _ dir: Direction) -> WindowKey? {
    if let f = frontmost, let col = columns.first(where: { $0.items.contains { $0.key == f } }),
       let i = col.items.firstIndex(where: { $0.key == f }) {
        return col.items[step(i, col.items.count, dir)].key
    }
    return columns.first?.items.first?.key
}

/// Where a jump into `col` lands: its last-used instance if still present, else its first.
private func pick(_ col: Column, _ history: History) -> WindowKey? {
    if let last = history.lastUsedInGroup[col.name], col.items.contains(where: { $0.key == last }) {
        return last
    }
    return col.items.first?.key
}

/// Jump to the adjacent column (wrapping): its last-used instance if still present, else its first.
public func targetGroup(frontmost: WindowKey?, columns: [Column], history: History, _ dir: Direction) -> WindowKey? {
    guard !columns.isEmpty else { return nil }
    if let f = frontmost, let ci = columns.firstIndex(where: { $0.items.contains { $0.key == f } }) {
        return pick(columns[step(ci, columns.count, dir)], history)
    }
    return pick(columns[0], history)
}

/// Jump straight to the column numbered `n` (a direct group key), landing like `targetGroup`.
/// nil when no column has that number or it is empty.
public func targetGroupNumber(_ n: Int, columns: [Column], history: History) -> WindowKey? {
    guard let col = columns.first(where: { $0.number == n }) else { return nil }
    return pick(col, history)
}

/// The most recently active instance that is still listed and isn't the current one: ⌥` and the
/// held overlay's starting selection (⌘⇥ semantics).
public func toggleTarget(history: History, columns: [Column]) -> WindowKey? {
    let listed = Set(columns.flatMap { $0.items.map(\.key) })
    return history.recent.first { $0 != history.current && listed.contains($0) }
}


/// The listed window frontmost in `stacking` (window IDs, front to back, as the WindowServer
/// orders on-screen windows) not in `excluding` (the current window): the fallback for `toggleTarget` when the
/// history has nothing (just launched), so a quick ⌘⇥ still goes somewhere.
public func windowBehind(excluding: Set<WindowKey>, stacking: [UInt32], columns: [Column]) -> WindowKey? {
    var byID: [UInt32: WindowKey] = [:]
    for column in columns {
        for item in column.items { if let id = item.key.windowID { byID[id] = item.key } }
    }
    return stacking.lazy.compactMap { byID[$0] }.first { !excluding.contains($0) }
}
