import CoreGraphics

/// Where a dragged window would land: before `before` in `group` (nil group = `other`), or at the
/// group's end when `before` is nil.
public struct DropTarget: Equatable, Sendable {
    public var group: String?
    public var before: WindowKey?
    public init(group: String?, before: WindowKey?) { self.group = group; self.before = before }
}

/// A drawn item (row or icon) and its frame, in the overlay's coordinate space.
public struct DropItem: Equatable, Sendable {
    public var key: WindowKey
    public var group: String?
    public var rect: CGRect
    public init(key: WindowKey, group: String?, rect: CGRect) { self.key = key; self.group = group; self.rect = rect }
}

/// A group's whole drawn area (column, list section header, strip cluster).
public struct DropGroup: Equatable, Sendable {
    public var group: String?
    public var rect: CGRect
    public init(group: String?, rect: CGRect) { self.group = group; self.rect = rect }
}

public enum DropAxis: Sendable { case vertical, horizontal }

/// The drop target under `point`: on an item, before it (first half along `axis`) or before the
/// next item of its group (second half; the group's end after its last); elsewhere in a group's
/// area, that group's end; else nil. `items` are in display order. `following` maps each key to
/// the next one in its group's full order (rows hidden behind "n more" included); without it the
/// next drawn item is used.
public func dropTarget(
    at point: CGPoint, items: [DropItem], groups: [DropGroup], axis: DropAxis,
    following: [WindowKey: WindowKey]? = nil
) -> DropTarget? {
    if let i = items.firstIndex(where: { $0.rect.contains(point) }) {
        let item = items[i]
        let firstHalf = axis == .vertical ? point.y < item.rect.midY : point.x < item.rect.midX
        if firstHalf { return DropTarget(group: item.group, before: item.key) }
        if let following { return DropTarget(group: item.group, before: following[item.key]) }
        let next = items[(i + 1)...].first { $0.group == item.group }
        return DropTarget(group: item.group, before: next?.key)
    }
    if let g = groups.first(where: { $0.rect.contains(point) }) {
        return DropTarget(group: g.group, before: nil)
    }
    return nil
}
