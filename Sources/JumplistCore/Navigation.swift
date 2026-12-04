import Foundation

public struct History: Equatable, Sendable {
    public private(set) var current: Int32?
    public private(set) var previous: Int32?
    public private(set) var lastUsedInGroup: [String: Int32]

    public init() {
        current = nil
        previous = nil
        lastUsedInGroup = [:]
    }

    /// `group` is the group name, or `otherGroupName` for untagged instances.
    public mutating func recordActivation(_ pid: Int32, group: String) {
        if pid != current {
            previous = current
            current = pid
        }
        lastUsedInGroup[group] = pid
    }

    public mutating func forget(_ pid: Int32) {
        if current == pid { current = nil }
        if previous == pid { previous = nil }
        lastUsedInGroup = lastUsedInGroup.filter { $0.value != pid }
    }
}

public enum Direction: Sendable { case next, prev }

private func step(_ index: Int, _ count: Int, _ dir: Direction) -> Int {
    switch dir {
    case .next: return (index + 1) % count
    case .prev: return (index - 1 + count) % count
    }
}

/// Next/previous item within the frontmost instance's column, wrapping.
/// Unknown frontmost targets the first item of the first column.
public func targetInGroup(frontmost: Int32?, columns: [Column], _ dir: Direction) -> Int32? {
    if let f = frontmost, let col = columns.first(where: { $0.items.contains { $0.pid == f } }),
       let i = col.items.firstIndex(where: { $0.pid == f }) {
        return col.items[step(i, col.items.count, dir)].pid
    }
    return columns.first?.items.first?.pid
}

/// Jump to the adjacent column (wrapping): its last-used instance if still present, else its first.
public func targetGroup(frontmost: Int32?, columns: [Column], history: History, _ dir: Direction) -> Int32? {
    guard !columns.isEmpty else { return nil }
    func pick(_ col: Column) -> Int32? {
        if let last = history.lastUsedInGroup[col.name], col.items.contains(where: { $0.pid == last }) {
            return last
        }
        return col.items.first?.pid
    }
    if let f = frontmost, let ci = columns.firstIndex(where: { $0.items.contains { $0.pid == f } }) {
        return pick(columns[step(ci, columns.count, dir)])
    }
    return pick(columns[0])
}

/// The previously active instance, if it is still listed.
public func toggleTarget(history: History, columns: [Column]) -> Int32? {
    guard let p = history.previous,
          columns.contains(where: { $0.items.contains { $0.pid == p } }) else { return nil }
    return p
}
