import Foundation

public enum OverlayEffect: Equatable, Sendable {
    case close
    /// Implies close. `reopen`: ⇧⏎, also ask a windowless app to show a window (like a Dock click).
    case switchTo(WindowKey, reopen: Bool = false)
    case tag(WindowKey, group: String, alias: String?)
    case untag(WindowKey)
    case moveGroup(WindowKey, delta: Int)
    case reorder(WindowKey, delta: Int)
    /// Drag and drop: into `group` (nil = `other`) before `before`, or at its end.
    case place(WindowKey, group: String?, before: WindowKey?)
    /// List/strip: one step along the flat order, crossing into the neighbouring group.
    case moveAlong(WindowKey, delta: Int)
    /// List/strip: to the start of the previous/next shown group (or `other`).
    case moveToNeighbourStart(WindowKey, delta: Int)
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
    /// How motion keys map onto the layout. Columns: j/k (↓/↑, ⌃N/⌃P) move within a column, h/l
    /// (←/→) between columns keeping the row. List: j/k step through items across sections without
    /// wrapping; h/l go to the first item of the previous/next section. Strip (groups side by side):
    /// the list's axes swapped — h/l step through windows, j/k jump groups by keyboard position
    /// (j left, k right; ↓/↑ next/previous); Shift moves the window the same way.
    public var layout: OverlayLayout = .columns
    /// Set once any mode (filter, tag, rename, help) was entered: releasing a held overlay chord
    /// then no longer picks the selection; the overlay stays until ⏎ or Esc.
    public private(set) var keepsOpen = false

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
        let effect = dispatch(key)
        if mode != .normal { keepsOpen = true }
        return effect
    }

    private mutating func dispatch(_ key: OverlayKey) -> OverlayEffect? {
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

    /// The mouse touched the overlay: a held chord's release no longer switches.
    public mutating func pin() { keepsOpen = true }

    /// Selects `key` if shown (a dragged window keeps the selection).
    public mutating func select(_ key: WindowKey) {
        guard let pos = Self.position(of: key, in: visibleColumns) else { return }
        col = pos.col
        row = pos.row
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

    /// Vertical motion (j/k): within the column; across sections in the list; between groups in
    /// the strip.
    private mutating func step(by delta: Int) {
        switch layout {
        case .columns: moveRow(by: delta)
        case .list: moveFlat(by: delta)
        case .strip:
            // At the first/last group, stay put rather than jumping to its first window.
            let target = min(max(col + delta, 0), max(visibleColumns.count - 1, 0))
            if target != col { moveColumn(to: target, row: 0) }
        }
    }

    /// Horizontal motion (h/l): keeps the row in columns; the section's first item in the list;
    /// the next window (crossing groups) in the strip.
    private mutating func stepColumn(by delta: Int) {
        switch layout {
        case .columns: moveColumn(to: col + delta)
        case .list: moveColumn(to: col + delta, row: 0)
        case .strip: moveFlat(by: delta)
        }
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
        case .down:
            reset(&self); step(by: n); return nil
        case .up:
            reset(&self); step(by: -n); return nil
        case .ctrlN, .ctrlP:
            // Always "next / previous item": in the strip that is the horizontal axis.
            reset(&self)
            let d = key == .ctrlN ? n : -n
            if layout == .strip { stepColumn(by: d) } else { step(by: d) }
            return nil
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
            // In the strip, j/k follow their keyboard position: j (left of k) goes left.
            case "j": step(by: layout == .strip ? -n : n)
            case "k": step(by: layout == .strip ? n : -n)
            case "l": stepColumn(by: n)
            case "h": stepColumn(by: -n)
            case "g": gPending = true; count = hadCount ? n : nil
            case "G":
                if hadCount { row = 0; moveRow(by: n - 1) } else { moveRow(by: Int.max / 2) }
            case "q": return .close
            case "?": mode = .help
            case "$": moveColumn(to: visibleColumns.count - 1, row: 0)
            case "x": return selectedKey.map { .untag($0) }
            case "L", "H", "J", "K":
                // Shift + a motion key moves the window the way the motion key moves the selection.
                guard let key = selectedKey else { return nil }
                let delta = ch == "L" || ch == "J" ? 1 : -1
                let vertical = ch == "J" || ch == "K"
                switch layout {
                case .columns: return vertical ? .reorder(key, delta: delta) : .moveGroup(key, delta: delta)
                case .list:
                    return vertical ? .moveAlong(key, delta: delta) : .moveToNeighbourStart(key, delta: delta)
                case .strip:  // J/K follow j/k: J goes left
                    return vertical ? .moveToNeighbourStart(key, delta: -delta) : .moveAlong(key, delta: delta)
                }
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
