import Foundation

/// A bounded LIFO of past states: pushing past `capacity` drops the oldest entry.
public struct UndoStack<T> {
    public let capacity: Int
    private var items: [T] = []

    public init(capacity: Int = 50) {
        self.capacity = capacity
    }

    public var isEmpty: Bool { items.isEmpty }

    public mutating func push(_ t: T) {
        items.append(t)
        if items.count > capacity { items.removeFirst(items.count - capacity) }
    }

    public mutating func pop() -> T? { items.popLast() }
}

extension UndoStack: Sendable where T: Sendable {}
