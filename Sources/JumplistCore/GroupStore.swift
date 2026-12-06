import CoreGraphics
import Foundation

public let otherGroupName = "other"

public struct Instance: Equatable, Sendable {
    public var key: WindowKey
    public var appName: String
    public var bundleID: String?
    public var launchDate: Date?
    public var windowTitle: String?
    public var isMinimized: Bool
    /// The owning app is hidden (⌘H).
    public var isAppHidden: Bool
    /// False when the window has no AX element (it can be raised only by activating its app).
    public var isResolved: Bool
    /// Window frame in AppKit global coordinates (bottom-left origin), if known.
    public var frame: CGRect?

    public var pid: Int32 { key.pid }

    public init(key: WindowKey, appName: String, bundleID: String? = nil, launchDate: Date? = nil, windowTitle: String? = nil,
                isMinimized: Bool = false, isAppHidden: Bool = false, isResolved: Bool = true, frame: CGRect? = nil) {
        self.key = key
        self.appName = appName
        self.bundleID = bundleID
        self.launchDate = launchDate
        self.windowTitle = windowTitle
        self.isMinimized = isMinimized
        self.isAppHidden = isAppHidden
        self.isResolved = isResolved
        self.frame = frame
    }
}

/// Window states shown as glyphs on a row.
public struct ItemFlags: OptionSet, Equatable, Hashable, Sendable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }
    public static let minimized = ItemFlags(rawValue: 1 << 0)
    public static let hidden = ItemFlags(rawValue: 1 << 1)
    public static let windowless = ItemFlags(rawValue: 1 << 2)
    public static let unresolved = ItemFlags(rawValue: 1 << 3)

    public init(_ i: Instance) {
        var f: ItemFlags = []
        if i.isMinimized { f.insert(.minimized) }
        if i.isAppHidden { f.insert(.hidden) }
        if i.key.windowID == nil { f.insert(.windowless) } else if !i.isResolved { f.insert(.unresolved) }
        self = f
    }
}

public struct Item: Equatable, Sendable {
    public var key: WindowKey
    public var title: String
    public var subtitle: String?
    public var alias: String?
    public var flags: ItemFlags
    public var label: String?

    public var pid: Int32 { key.pid }

    public init(key: WindowKey, title: String, subtitle: String? = nil, alias: String? = nil, flags: ItemFlags = [], label: String? = nil) {
        self.key = key
        self.title = title
        self.subtitle = subtitle
        self.alias = alias
        self.flags = flags
        self.label = label
    }
}

public struct Column: Equatable, Sendable {
    public var name: String
    public var isOther: Bool
    public var items: [Item]
    /// 1-based position of a named group in `groupNames` (stable while groups are hidden);
    /// nil for `other`.
    public var number: Int?

    public init(name: String, isOther: Bool, items: [Item], number: Int? = nil) {
        self.name = name
        self.isOther = isOther
        self.items = items
        self.number = number
    }
}

public struct GroupStore: Equatable, Sendable {
    public private(set) var groupNames: [String]
    private var members: [String: [WindowKey]] = [:]
    private var aliases: [WindowKey: String] = [:]
    /// Manual order of `other`, set once a window there is moved. Untagged windows not in it
    /// (new ones, or untagged with `x`) follow it, by launch time; empty means launch order.
    private var otherOrder: [WindowKey] = []

    public init(groupNames: [String]) {
        self.groupNames = []
        self.groupNames = Self.normalized(groupNames)
    }

    private static func normalized(_ names: [String]) -> [String] {
        var result: [String] = []
        for raw in names {
            let n = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if n.isEmpty || n.caseInsensitiveCompare(otherGroupName) == .orderedSame { continue }
            if result.contains(where: { $0.caseInsensitiveCompare(n) == .orderedSame }) { continue }
            result.append(n)
        }
        return result
    }

    private func canonical(_ name: String) -> String? {
        groupNames.first { $0.caseInsensitiveCompare(name) == .orderedSame }
    }

    public func group(of key: WindowKey) -> String? {
        groupNames.first { members[$0]?.contains(key) == true }
    }

    public func alias(of key: WindowKey) -> String? { aliases[key] }

    public mutating func setGroupNames(_ names: [String]) {
        let new = Self.normalized(names)
        // Keep members of groups that survive (matched case-insensitively), drop the rest.
        var newMembers: [String: [WindowKey]] = [:]
        for old in groupNames {
            guard let target = new.first(where: { $0.caseInsensitiveCompare(old) == .orderedSame }) else { continue }
            newMembers[target] = members[old]
        }
        groupNames = new
        members = newMembers
        let tagged = Set(members.values.flatMap { $0 })
        aliases = aliases.filter { tagged.contains($0.key) }
    }

    /// Renames `old` to `new` (trimmed), keeping its members, aliases and position. Fails on an
    /// unknown group, an empty name, `other`, or a name used by a different group; a change of
    /// case only is allowed.
    @discardableResult
    public mutating func renameGroup(_ old: String, to new: String) -> Bool {
        guard let from = canonical(old), let i = groupNames.firstIndex(of: from) else { return false }
        let name = new.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty || name.caseInsensitiveCompare(otherGroupName) == .orderedSame { return false }
        if let clash = canonical(name), clash != from { return false }
        if name == from { return true }
        groupNames[i] = name
        members[name] = members.removeValue(forKey: from)
        return true
    }

    /// Moves group `name` by `delta` positions among the `visible` groups (nil: all groups),
    /// clamped to the ends: it lands just past the visible group `delta` steps away, so its column
    /// moves on every step. Hidden groups keep their order among themselves.
    public mutating func moveGroupName(_ name: String, by delta: Int, visible: Set<String>? = nil) {
        guard let n = canonical(name), delta != 0 else { return }
        let shown = groupNames.filter { $0 == n || visible?.contains($0) ?? true }
        guard let i = shown.firstIndex(of: n) else { return }
        let j = min(max(i + delta, 0), shown.count - 1)
        if i == j { return }
        let target = shown[j]
        groupNames.removeAll { $0 == n }
        let t = groupNames.firstIndex(of: target)!
        groupNames.insert(n, at: delta > 0 ? t + 1 : t)
    }

    /// Deletes group `name`: its members go to `other`, keeping their aliases.
    public mutating func deleteGroup(_ name: String) {
        guard let n = canonical(name) else { return }
        members[n] = nil
        groupNames.removeAll { $0 == n }
    }

    private mutating func removeMembership(_ key: WindowKey) {
        for k in Array(members.keys) {
            members[k]?.removeAll { $0 == key }
        }
    }

    /// Puts `key` at the end of `group` (created if new; `other` untags it) and sets its alias. When
    /// `key` is already in that group only the alias changes. Returns true if a group was created.
    /// An alias names the window wherever it is, `other` included; an empty one clears it.
    @discardableResult
    public mutating func tag(_ key: WindowKey, into group: String, alias: String?) -> Bool {
        let name = group.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return false }
        if name.caseInsensitiveCompare(otherGroupName) == .orderedSame {
            removeMembership(key)
            setAlias(alias, of: key)
            return false
        }
        var created = false
        let target: String
        if let existing = canonical(name) {
            target = existing
        } else {
            groupNames.append(name)
            target = name
            created = true
        }
        // Re-tagging into the current group only edits the alias; the position is kept.
        if self.group(of: key) != target {
            removeMembership(key)
            otherOrder.removeAll { $0 == key }
            members[target, default: []].append(key)
        }
        setAlias(alias, of: key)
        return created
    }

    private mutating func setAlias(_ alias: String?, of key: WindowKey) {
        let a = alias?.trimmingCharacters(in: .whitespacesAndNewlines)
        aliases[key] = (a?.isEmpty == false) ? a : nil
    }

    /// Back to `other`; the alias stays.
    public mutating func untag(_ key: WindowKey) {
        removeMembership(key)
    }

    /// Moves `key` to the previous/next group, or to `other` past the last one. With `visible`,
    /// groups outside it (hidden, empty ones) are skipped, like `moveGroupName`.
    public mutating func moveToAdjacentGroup(_ key: WindowKey, delta: Int, visible: Set<String>? = nil) {
        let current = group(of: key)
        let shown = groupNames.filter { $0 == current || visible?.contains($0) ?? true }
        let i = current.flatMap { shown.firstIndex(of: $0) } ?? shown.count
        let next = min(max(i + delta, 0), shown.count)
        if next == i { return }
        if next == shown.count {
            untag(key)
        } else {
            tag(key, into: shown[next], alias: aliases[key])
        }
    }

    /// Moves `key` within its group, or within `other` given the order `other` is shown in.
    public mutating func reorder(_ key: WindowKey, delta: Int, other shownOther: [WindowKey] = []) {
        guard let g = group(of: key) else {
            var list = shownOther
            guard let i = list.firstIndex(of: key) else { return }
            let j = min(max(i + delta, 0), list.count - 1)
            if i == j { return }
            list.remove(at: i)
            list.insert(key, at: j)
            otherOrder = list
            return
        }
        guard var list = members[g], let i = list.firstIndex(of: key) else { return }
        let j = min(max(i + delta, 0), list.count - 1)
        if i == j { return }
        list.remove(at: i)
        list.insert(key, at: j)
        members[g] = list
    }

    /// One step along the flat order of the shown `columns` (list and strip): within its column a
    /// reorder; off an edge into the neighbouring column — at its start going forward, its end
    /// going back. Forward past the last group with no `other` shown untags it. Keeps the alias.
    public mutating func moveAlong(_ key: WindowKey, delta: Int, columns: [Column]) {
        guard let c = columns.firstIndex(where: { $0.items.contains { $0.key == key } }),
              let r = columns[c].items.firstIndex(where: { $0.key == key }) else { return }
        let shown = columns[c].items.map(\.key)
        if shown.indices.contains(r + delta) {
            reorder(key, delta: delta, other: columns[c].isOther ? shown : [])
        } else {
            moveToNeighbour(key, from: c, delta: delta, columns: columns, atStart: delta > 0)
        }
    }

    /// Drag and drop: puts `key` into `group` (nil = `other`) before `before`, or at the end.
    /// `shown` is that group's displayed order (`other` adopts it as its manual order). Keeps the
    /// alias.
    public mutating func place(_ key: WindowKey, inGroup group: String?, before: WindowKey?, shown: [WindowKey]) {
        guard before != key else { return }
        if let group {
            tag(key, into: group, alias: aliases[key])
            guard let name = canonical(group), var list = members[name] else { return }
            list.removeAll { $0 == key }
            let at = before.flatMap { list.firstIndex(of: $0) } ?? list.count
            list.insert(key, at: at)
            members[name] = list
        } else {
            var list = shown.filter { $0 != key }
            let at = before.flatMap { list.firstIndex(of: $0) } ?? list.count
            list.insert(key, at: at)
            // Already there: change nothing (an untouched `other` keeps its launch order).
            if self.group(of: key) == nil, list == shown { return }
            if self.group(of: key) != nil { untag(key) }
            otherOrder = list
        }
    }

    /// Moves `key` to the start of the previous/next shown column (list `H`/`L`, strip `J`/`K`).
    public mutating func moveToNeighbourStart(_ key: WindowKey, delta: Int, columns: [Column]) {
        guard let c = columns.firstIndex(where: { $0.items.contains { $0.key == key } }) else { return }
        moveToNeighbour(key, from: c, delta: delta, columns: columns, atStart: true)
    }

    private mutating func moveToNeighbour(_ key: WindowKey, from c: Int, delta: Int, columns: [Column], atStart: Bool) {
        let n = c + delta
        if columns.indices.contains(n) {
            let target = columns[n]
            let shown = target.items.map(\.key)
            if target.isOther {
                untag(key)
                otherOrder = atStart ? [key] + shown : shown + [key]
            } else {
                tag(key, into: target.name, alias: aliases[key])
                if atStart, var list = members[target.name] {
                    list.removeAll { $0 == key }
                    list.insert(key, at: 0)
                    members[target.name] = list
                }
            }
        } else if delta > 0, !columns[c].isOther {
            untag(key)  // no `other` shown: it becomes all of it
            otherOrder = [key]
        }
    }

    /// Drops everything not in `present`. Same as `prune(keeping: present, alive: Set(present))`.
    public mutating func prune(keeping present: [WindowKey]) {
        prune(keeping: present, alive: Set(present))
    }

    /// Drops memberships and aliases of keys that are neither listed (`present`) nor still exist
    /// (`alive`: every window ID the WindowServer lists for a running app, plus `(pid, nil)` for
    /// each running app). A key that is alive but not listed (e.g. a window briefly not
    /// switchable while its app is busy) keeps its group and alias but isn't shown.
    /// A tagged windowless `(pid, nil)` key that isn't listed while its app has listed windows
    /// hands its group slot and alias to the app's lowest-numbered untagged listed window.
    public mutating func prune(keeping present: [WindowKey], alive: Set<WindowKey>) {
        let presentSet = Set(present)
        for (name, list) in members.sorted(by: { $0.key < $1.key }) {
            for (index, key) in list.enumerated() where key.windowID == nil && !presentSet.contains(key) {
                let heir = present.filter { $0.pid == key.pid && $0.windowID != nil && group(of: $0) == nil }
                    .min { $0.windowID! < $1.windowID! }
                guard let heir else { continue }
                members[name]?[index] = heir
                aliases[heir] = aliases[key]
                aliases[key] = nil
            }
        }
        let keep = presentSet.union(alive)
        for name in Array(members.keys) {
            members[name]?.removeAll { !keep.contains($0) }
        }
        aliases = aliases.filter { keep.contains($0.key) }
        // Not kept for merely-alive windows: an unlisted one rejoins `other` at the end.
        otherOrder.removeAll { !presentSet.contains($0) }
    }

    public func columns(for instances: [Instance]) -> [Column] {
        let byKey = Dictionary(instances.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })

        func before(_ a: Instance, _ b: Instance) -> Bool {
            switch (a.launchDate, b.launchDate) {
            case let (x?, y?) where x != y: return x < y
            case (.some, nil): return true
            case (nil, .some): return false
            default: return a.key < b.key
            }
        }

        // 1-based position of each window among its process's windows, by window ID.
        var rank: [WindowKey: Int] = [:]
        var titleCounts: [Int32: [String: Int]] = [:]
        for (_, windows) in Dictionary(grouping: instances.filter { $0.key.windowID != nil }, by: { $0.key.pid }) {
            for (n, i) in windows.sorted(by: { $0.key < $1.key }).enumerated() {
                rank[i.key] = n + 1
                if let t = i.windowTitle, !t.isEmpty { titleCounts[i.key.pid, default: [:]][t, default: 0] += 1 }
            }
        }

        func item(_ i: Instance) -> Item {
            let alias = aliases[i.key]
            var subtitle: String? = alias
            if subtitle == nil, let n = rank[i.key] {
                if let t = i.windowTitle, !t.isEmpty {
                    subtitle = (titleCounts[i.key.pid]?[t] ?? 0) > 1 ? "\(t) #\(n)" : t
                } else {
                    subtitle = "#\(n)"
                }
            }
            return Item(key: i.key, title: i.appName, subtitle: subtitle, alias: alias, flags: ItemFlags(i))
        }

        var cols: [Column] = []
        var tagged = Set<WindowKey>()
        for (index, name) in groupNames.enumerated() {
            let items = (members[name] ?? []).compactMap { byKey[$0] }.map(item)
            tagged.formUnion(members[name] ?? [])
            if !items.isEmpty { cols.append(Column(name: name, isOther: false, items: items, number: index + 1)) }
        }
        let manual = Dictionary(otherOrder.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        let others = instances.filter { !tagged.contains($0.key) }.sorted { a, b in
            switch (manual[a.key], manual[b.key]) {
            case let (x?, y?): return x < y
            case (.some, nil): return true
            case (nil, .some): return false
            default: return before(a, b)
            }
        }.map(item)
        if !others.isEmpty { cols.append(Column(name: otherGroupName, isOther: true, items: others)) }
        return cols
    }
}
