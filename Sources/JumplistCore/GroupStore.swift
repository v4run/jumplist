import Foundation

public let otherGroupName = "other"

public struct Instance: Equatable, Sendable {
    public var pid: Int32
    public var appName: String
    public var bundleID: String?
    public var launchDate: Date?
    public var windowTitle: String?

    public init(pid: Int32, appName: String, bundleID: String? = nil, launchDate: Date? = nil, windowTitle: String? = nil) {
        self.pid = pid
        self.appName = appName
        self.bundleID = bundleID
        self.launchDate = launchDate
        self.windowTitle = windowTitle
    }
}

public struct Item: Equatable, Sendable {
    public var pid: Int32
    public var title: String
    public var subtitle: String?
    public var alias: String?

    public init(pid: Int32, title: String, subtitle: String? = nil, alias: String? = nil) {
        self.pid = pid
        self.title = title
        self.subtitle = subtitle
        self.alias = alias
    }
}

public struct Column: Equatable, Sendable {
    public var name: String
    public var isOther: Bool
    public var items: [Item]

    public init(name: String, isOther: Bool, items: [Item]) {
        self.name = name
        self.isOther = isOther
        self.items = items
    }
}

public struct GroupStore: Equatable, Sendable {
    public private(set) var groupNames: [String]
    private var members: [String: [Int32]] = [:]
    private var aliases: [Int32: String] = [:]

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

    public func group(of pid: Int32) -> String? {
        groupNames.first { members[$0]?.contains(pid) == true }
    }

    public func alias(of pid: Int32) -> String? { aliases[pid] }

    public mutating func setGroupNames(_ names: [String]) {
        let new = Self.normalized(names)
        // Keep members of groups that survive (matched case-insensitively), drop the rest.
        var newMembers: [String: [Int32]] = [:]
        for old in groupNames {
            guard let target = new.first(where: { $0.caseInsensitiveCompare(old) == .orderedSame }) else { continue }
            newMembers[target] = members[old]
        }
        groupNames = new
        members = newMembers
        let tagged = Set(members.values.flatMap { $0 })
        aliases = aliases.filter { tagged.contains($0.key) }
    }

    private mutating func removeMembership(_ pid: Int32) {
        for k in Array(members.keys) {
            members[k]?.removeAll { $0 == pid }
        }
    }

    /// Puts `pid` at the end of `group` (created if new) and sets its alias. When `pid` is already
    /// in that group only the alias changes. Returns true if a group was created.
    @discardableResult
    public mutating func tag(_ pid: Int32, into group: String, alias: String?) -> Bool {
        let name = group.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return false }
        if name.caseInsensitiveCompare(otherGroupName) == .orderedSame {
            untag(pid)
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
        if self.group(of: pid) != target {
            removeMembership(pid)
            members[target, default: []].append(pid)
        }
        let a = alias?.trimmingCharacters(in: .whitespacesAndNewlines)
        aliases[pid] = (a?.isEmpty == false) ? a : nil
        return created
    }

    public mutating func untag(_ pid: Int32) {
        removeMembership(pid)
        aliases[pid] = nil
    }

    public mutating func moveToAdjacentGroup(_ pid: Int32, delta: Int) {
        let current = group(of: pid).flatMap { groupNames.firstIndex(of: $0) } ?? groupNames.count
        let next = min(max(current + delta, 0), groupNames.count)
        if next == current { return }
        if next == groupNames.count {
            untag(pid)
        } else {
            tag(pid, into: groupNames[next], alias: aliases[pid])
        }
    }

    public mutating func reorder(_ pid: Int32, delta: Int) {
        guard let g = group(of: pid), var list = members[g], let i = list.firstIndex(of: pid) else { return }
        let j = min(max(i + delta, 0), list.count - 1)
        if i == j { return }
        list.remove(at: i)
        list.insert(pid, at: j)
        members[g] = list
    }

    public mutating func prune(keeping running: Set<Int32>) {
        for k in Array(members.keys) {
            members[k]?.removeAll { !running.contains($0) }
        }
        aliases = aliases.filter { running.contains($0.key) }
    }

    public func columns(for instances: [Instance]) -> [Column] {
        let byPID = Dictionary(instances.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })

        func key(_ i: Instance) -> String { i.bundleID ?? i.appName }
        func before(_ a: Instance, _ b: Instance) -> Bool {
            switch (a.launchDate, b.launchDate) {
            case let (x?, y?) where x != y: return x < y
            case (.some, nil): return true
            case (nil, .some): return false
            default: return a.pid < b.pid
            }
        }
        var rank: [Int32: Int] = [:]
        var counts: [String: Int] = [:]
        for i in instances.sorted(by: before) {
            let n = (counts[key(i)] ?? 0) + 1
            counts[key(i)] = n
            rank[i.pid] = n
        }

        func item(_ i: Instance) -> Item {
            let alias = aliases[i.pid]
            var subtitle: String? = alias
            if subtitle == nil, (counts[key(i)] ?? 0) > 1 {
                if let t = i.windowTitle, !t.isEmpty { subtitle = t } else { subtitle = "#\(rank[i.pid] ?? 1)" }
            }
            return Item(pid: i.pid, title: i.appName, subtitle: subtitle, alias: alias)
        }

        var cols: [Column] = []
        var tagged = Set<Int32>()
        for name in groupNames {
            let items = (members[name] ?? []).compactMap { byPID[$0] }.map(item)
            tagged.formUnion(members[name] ?? [])
            if !items.isEmpty { cols.append(Column(name: name, isOther: false, items: items)) }
        }
        let others = instances.filter { !tagged.contains($0.pid) }.sorted(by: before).map(item)
        if !others.isEmpty { cols.append(Column(name: otherGroupName, isOther: true, items: others)) }
        return cols
    }
}
