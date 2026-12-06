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

/// The drop target under `point`: relative to the item under it — or, elsewhere in a group's area
/// (header, gaps, empty space), the group's item nearest along `axis` — before that item (first
/// half along `axis`) or before the one after it (second half; `following` gives each key's next
/// in its group's full order, rows hidden behind "n more" included; without it the next drawn
/// item; nil past the last: the group's end). A group with no drawn item: its end. Else nil.
/// `items` are in display order.
public func dropTarget(
    at point: CGPoint, items: [DropItem], groups: [DropGroup], axis: DropAxis,
    following: [WindowKey: WindowKey]? = nil
) -> DropTarget? {
    dropPlacement(at: point, items: items, groups: groups, axis: axis, following: following)?.target
}

/// `dropTarget`, plus the drawn item the marker goes after (second half of an item), if any.
public func dropPlacement(
    at point: CGPoint, items: [DropItem], groups: [DropGroup], axis: DropAxis,
    following: [WindowKey: WindowKey]? = nil
) -> (target: DropTarget, markerAfter: WindowKey?)? {
    func along(_ p: CGPoint) -> CGFloat { axis == .vertical ? p.y : p.x }
    func span(_ r: CGRect) -> (CGFloat, CGFloat, CGFloat) {
        axis == .vertical ? (r.minY, r.midY, r.maxY) : (r.minX, r.midX, r.maxX)
    }
    var index = items.firstIndex { $0.rect.contains(point) }
    if index == nil, let g = groups.first(where: { $0.rect.contains(point) }) {
        let v = along(point)
        index = items.indices.filter { items[$0].group == g.group }.min { a, b in
            func distance(_ i: Int) -> CGFloat { let (lo, _, hi) = span(items[i].rect); return max(lo - v, 0, v - hi) }
            return distance(a) < distance(b)
        }
        if index == nil { return (DropTarget(group: g.group, before: nil), nil) }
    }
    guard let i = index else { return nil }
    let item = items[i]
    if along(point) < span(item.rect).1 { return (DropTarget(group: item.group, before: item.key), nil) }
    let next = following.map { $0[item.key] } ?? items[(i + 1)...].first { $0.group == item.group }?.key
    return (DropTarget(group: item.group, before: next), item.key)
}
