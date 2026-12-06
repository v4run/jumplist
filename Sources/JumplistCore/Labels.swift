import Foundation

/// Single-key jump labels, in assignment order. None is an overlay command key.
public let labelSingles: [Character] = Array("asdfewrcvnmiop")
/// Prefix keys for two-key labels (`za`, `ys`, ...), used once the singles run out.
public let labelPrefixes: [Character] = ["z", "y", "b"]

private let allLabels: [String] =
    labelSingles.map { String($0) } + labelPrefixes.flatMap { p in labelSingles.map { "\(p)\($0)" } }

/// Sticky labels: a window keeps its label until it goes away; freed labels are reused.
public struct LabelBook: Equatable, Sendable {
    private var byKey: [WindowKey: String] = [:]
    private var byLabel: [String: WindowKey] = [:]

    public init() {}

    /// `keys` is every tracked item in visual order.
    public mutating func sync(_ keys: [WindowKey]) {
        let present = Set(keys)
        var freed: [WindowKey: String] = [:]
        for (key, label) in byKey where !present.contains(key) {
            freed[key] = label
            byKey[key] = nil
            byLabel[label] = nil
        }
        // A vanished windowless (pid, nil) key hands its label to the app's first new window.
        for (key, label) in freed.sorted(by: { $0.key < $1.key }) where key.windowID == nil {
            if let heir = keys.first(where: { $0.pid == key.pid && $0.windowID != nil && byKey[$0] == nil }) {
                byKey[heir] = label
                byLabel[label] = heir
            }
        }
        var next = allLabels.makeIterator()
        for key in keys where byKey[key] == nil {
            while let candidate = next.next() {
                if byLabel[candidate] == nil {
                    byKey[key] = candidate
                    byLabel[candidate] = key
                    break
                }
            }
        }
    }

    public func label(for key: WindowKey) -> String? { byKey[key] }
    public func key(for label: String) -> WindowKey? { byLabel[label] }
}

public func labeled(_ columns: [Column], with book: LabelBook) -> [Column] {
    columns.map { column in
        var c = column
        c.items = column.items.map { item in
            var i = item
            i.label = book.label(for: item.key)
            return i
        }
        return c
    }
}
