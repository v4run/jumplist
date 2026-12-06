import Foundation

public enum OverlayEffect: Equatable, Sendable {
    case close
    /// Implies close. `reopen`: ⇧⏎, also ask a windowless app to show a window (like a Dock click).
    case switchTo(WindowKey, reopen: Bool = false)
    case tag(WindowKey, group: String, alias: String?)
    case untag(WindowKey)
    case moveGroup(WindowKey, delta: Int)
    case reorder(WindowKey, delta: Int)
    case renameGroup(from: String, to: String)
    /// Moves a group's position in `groupNames` (its column and number).
    case shiftGroup(String, delta: Int)
    case deleteGroup(String)
    case undo
}

public enum OverlayMode: Equatable, Sendable {
    case normal
    case filter(query: String)
    case tag(TagPrompt)
    case rename(RenamePrompt)
    case help
}

public struct OverlayState: Equatable, Sendable {
    public internal(set) var mode: OverlayMode = .normal
    public internal(set) var col: Int = 0
    public internal(set) var row: Int = 0

    var columns: [Column]
    var groupNames: [String]
    var count: Int?
    var gPending = false
    public let jumpLabels: Bool
    public private(set) var labelPrefix: Character?
    /// List layout: j/k (↓/↑, ⌃N/⌃P) step through items across sections without wrapping;
    /// h/l (←/→) go to the first item of the previous/next section.
    public var listNavigation = false

    public init(columns: [Column], groupNames: [String], selecting key: WindowKey?, jumpLabels: Bool = false) {
        self.columns = columns
        self.groupNames = groupNames
        self.jumpLabels = jumpLabels
        if let key, let pos = Self.position(of: key, in: columns) {
            col = pos.col
            row = pos.row
        }
    }

    private static func position(of key: WindowKey, in columns: [Column]) -> (col: Int, row: Int)? {
        for (c, column) in columns.enumerated() {
            if let r = column.items.firstIndex(where: { $0.key == key }) { return (c, r) }
        }
        return nil
    }

    public var visibleColumns: [Column] {
        if case .filter(let query) = mode { return filteredColumns(query: query).map(\.column) }
        return columns
    }

    public var selectedKey: WindowKey? {
        let cols = visibleColumns
        guard cols.indices.contains(col), cols[col].items.indices.contains(row) else { return nil }
        return cols[col].items[row].key
    }

    public var pendingCount: Int? { count }

    /// The named group of the current column; nil on `other` or with no columns.
    var currentGroup: String? {
        let cols = visibleColumns
        guard cols.indices.contains(col), !cols[col].isOther else { return nil }
        return cols[col].name
    }

    public mutating func handle(_ key: OverlayKey) -> OverlayEffect? {
        switch mode {
        case .normal: return handleNormal(key)
        case .filter(let q): return handleFilter(key, query: q)
        case .tag(let p): return handleTag(key, prompt: p)
        case .rename(let p): return handleRename(key, prompt: p)
        case .help:
            switch key {
            case .escape, .char("?"), .char("q"): mode = .normal
            default: break
            }
            return nil
        }
    }

    public mutating func refresh(columns newColumns: [Column], groupNames newNames: [String]) {
        let key = selectedKey
        columns = newColumns
        groupNames = newNames
        if let key, let pos = Self.position(of: key, in: visibleColumns) {
            col = pos.col
            row = pos.row
            return
        }
        clampPosition()
    }

    mutating func clampPosition() {
        let cols = visibleColumns
        col = cols.isEmpty ? 0 : min(max(col, 0), cols.count - 1)
        row = cols.isEmpty ? 0 : min(max(row, 0), max(cols[col].items.count - 1, 0))
    }

    mutating func moveColumn(to target: Int, row newRow: Int? = nil) {
        let cols = visibleColumns
        guard !cols.isEmpty else { return }
        col = min(max(target, 0), cols.count - 1)
        row = newRow ?? row
        clampPosition()
    }

    mutating func moveRow(by delta: Int) {
        let cols = visibleColumns
        guard cols.indices.contains(col) else { return }
        row = min(max(row + delta, 0), max(cols[col].items.count - 1, 0))
    }

    /// Vertical motion: within the column, or across sections in list navigation.
    private mutating func step(by delta: Int) {
        if listNavigation { moveFlat(by: delta) } else { moveRow(by: delta) }
    }

    /// Horizontal motion: keeps the row, or lands on the section's first item in list navigation.
    private mutating func stepColumn(by delta: Int) {
        moveColumn(to: col + delta, row: listNavigation ? 0 : nil)
    }

    private func labelledKey(_ label: String) -> WindowKey? {
        visibleColumns.lazy.flatMap(\.items).first { $0.label == label }?.key
    }

    private mutating func handleNormal(_ key: OverlayKey) -> OverlayEffect? {
        let n = count ?? 1
        let wasG = gPending
        let hadCount = count != nil
        let prefix = labelPrefix
        labelPrefix = nil
        gPending = false

        func reset(_ s: inout OverlayState) { s.count = nil }

        switch key {
        case .enter, .shiftEnter:
            reset(&self)
            return selectedKey.map { .switchTo($0, reopen: key == .shiftEnter) }
        case .escape:
            reset(&self)
            return (hadCount || wasG || prefix != nil) ? nil : .close
        case .down, .ctrlN:
            reset(&self); step(by: n); return nil
        case .up, .ctrlP:
            reset(&self); step(by: -n); return nil
        case .right:
            reset(&self); stepColumn(by: n); return nil
        case .left:
            reset(&self); stepColumn(by: -n); return nil
        case .tab:
            reset(&self); moveFlat(by: 1, wrap: true); return nil
        case .backtab:
            reset(&self); moveFlat(by: -1, wrap: true); return nil
        case .backspace, .ctrlW, .ctrlU, .ctrlD:
            reset(&self); return nil
        case .char(let ch):
            if wasG {
                reset(&self)
                if ch == "g" {
                    row = 0
                    if hadCount { moveRow(by: n - 1) }
                } else if ch == "o", let c = visibleColumns.firstIndex(where: \.isOther) {
                    moveColumn(to: c, row: 0)
                } else if let d = ch.wholeNumberValue, ch.isASCII, (1...9).contains(d),
                          let c = visibleColumns.firstIndex(where: { $0.number == d }) {
                    moveColumn(to: c, row: 0)
                }
                return nil
            }
            if jumpLabels {
                if let prefix {
                    if let k = labelledKey("\(prefix)\(ch)") { reset(&self); return .switchTo(k) }
                } else if labelSingles.contains(ch) {
                    reset(&self)
                    return labelledKey(String(ch)).map { .switchTo($0) }
                } else if labelPrefixes.contains(ch) {
                    reset(&self)
                    labelPrefix = ch
                    return nil
                }
            }
            if let d = ch.wholeNumberValue, ch.isASCII {
                if d == 0 && !hadCount {
                    moveColumn(to: 0, row: 0)
                } else {
                    count = min((count ?? 0) * 10 + d, 9999)
                }
                return nil
            }
            reset(&self)
            switch ch {
            case "j": step(by: n)
            case "k": step(by: -n)
            case "l": stepColumn(by: n)
            case "h": stepColumn(by: -n)
            case "g": gPending = true; count = hadCount ? n : nil
            case "G":
                if hadCount { row = 0; moveRow(by: n - 1) } else { moveRow(by: Int.max / 2) }
            case "q": return .close
            case "?": mode = .help
            case "$": moveColumn(to: visibleColumns.count - 1, row: 0)
            case "x": return selectedKey.map { .untag($0) }
            case "L": return selectedKey.map { .moveGroup($0, delta: 1) }
            case "H": return selectedKey.map { .moveGroup($0, delta: -1) }
            case "J": return selectedKey.map { .reorder($0, delta: 1) }
            case "K": return selectedKey.map { .reorder($0, delta: -1) }
            case "/": mode = .filter(query: "")
            case "t": beginTag()
            case "R": beginRename()
            case "<": return currentGroup.map { .shiftGroup($0, delta: -1) }
            case ">": return currentGroup.map { .shiftGroup($0, delta: 1) }
            case "D": return currentGroup.map { .deleteGroup($0) }
            case "u": return .undo
            default: break
            }
            return nil
        }
    }
}
