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

    public var pid: Int32 { key.pid }

    public init(key: WindowKey, title: String, subtitle: String? = nil, alias: String? = nil, flags: ItemFlags = []) {
        self.key = key
        self.title = title
        self.subtitle = subtitle
        self.alias = alias
        self.flags = flags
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

    /// Removes every group that has no members (listed or hidden-but-alive). Not used by the app:
    /// empty groups persist (hidden) until deleted explicitly. Returns true if any group was removed.
    @discardableResult
    public mutating func dropEmptyGroups() -> Bool {
        let kept = groupNames.filter { members[$0]?.isEmpty == false }
        if kept == groupNames { return false }
        groupNames = kept
        members = members.filter { kept.contains($0.key) }
        return true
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

    /// Deletes group `name`: its members go to `other` and lose their aliases.
    public mutating func deleteGroup(_ name: String) {
        guard let n = canonical(name) else { return }
        for key in members[n] ?? [] { aliases[key] = nil }
        members[n] = nil
        groupNames.removeAll { $0 == n }
    }

    private mutating func removeMembership(_ key: WindowKey) {
        for k in Array(members.keys) {
            members[k]?.removeAll { $0 == key }
        }
    }

    /// Puts `key` at the end of `group` (created if new) and sets its alias. When `key` is already
    /// in that group only the alias changes. Returns true if a group was created.
    @discardableResult
    public mutating func tag(_ key: WindowKey, into group: String, alias: String?) -> Bool {
        let name = group.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return false }
        if name.caseInsensitiveCompare(otherGroupName) == .orderedSame {
            untag(key)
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
            members[target, default: []].append(key)
        }
        let a = alias?.trimmingCharacters(in: .whitespacesAndNewlines)
        aliases[key] = (a?.isEmpty == false) ? a : nil
        return created
    }

    public mutating func untag(_ key: WindowKey) {
        removeMembership(key)
        aliases[key] = nil
    }

    public mutating func moveToAdjacentGroup(_ key: WindowKey, delta: Int) {
        let current = group(of: key).flatMap { groupNames.firstIndex(of: $0) } ?? groupNames.count
        let next = min(max(current + delta, 0), groupNames.count)
        if next == current { return }
        if next == groupNames.count {
            untag(key)
        } else {
            tag(key, into: groupNames[next], alias: aliases[key])
        }
    }

    public mutating func reorder(_ key: WindowKey, delta: Int) {
        guard let g = group(of: key), var list = members[g], let i = list.firstIndex(of: key) else { return }
        let j = min(max(i + delta, 0), list.count - 1)
        if i == j { return }
        list.remove(at: i)
        list.insert(key, at: j)
        members[g] = list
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
        let others = instances.filter { !tagged.contains($0.key) }.sorted(by: before).map(item)
        if !others.isEmpty { cols.append(Column(name: otherGroupName, isOther: true, items: others)) }
        return cols
    }
}
