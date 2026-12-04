import Foundation

public enum OverlayEffect: Equatable, Sendable {
    case close
    case switchTo(Int32)  // implies close
    case tag(Int32, group: String, alias: String?)
    case untag(Int32)
    case moveGroup(Int32, delta: Int)
    case reorder(Int32, delta: Int)
}

public enum OverlayMode: Equatable, Sendable {
    case normal
    case filter(query: String)
    case tag(TagPrompt)
}

public struct OverlayState: Equatable, Sendable {
    public internal(set) var mode: OverlayMode = .normal
    public internal(set) var col: Int = 0
    public internal(set) var row: Int = 0

    var columns: [Column]
    var groupNames: [String]
    var count: Int?
    var gPending = false

    public init(columns: [Column], groupNames: [String], selecting pid: Int32?) {
        self.columns = columns
        self.groupNames = groupNames
        if let pid, let pos = Self.position(of: pid, in: columns) {
            col = pos.col
            row = pos.row
        }
    }

    private static func position(of pid: Int32, in columns: [Column]) -> (col: Int, row: Int)? {
        for (c, column) in columns.enumerated() {
            if let r = column.items.firstIndex(where: { $0.pid == pid }) { return (c, r) }
        }
        return nil
    }

    public var visibleColumns: [Column] {
        if case .filter(let query) = mode { return filteredColumns(query: query).map(\.column) }
        return columns
    }

    public var selectedPID: Int32? {
        let cols = visibleColumns
        guard cols.indices.contains(col), cols[col].items.indices.contains(row) else { return nil }
        return cols[col].items[row].pid
    }

    public var pendingCount: Int? { count }

    public mutating func handle(_ key: OverlayKey) -> OverlayEffect? {
        switch mode {
        case .normal: return handleNormal(key)
        case .filter(let q): return handleFilter(key, query: q)
        case .tag(let p): return handleTag(key, prompt: p)
        }
    }

    public mutating func refresh(columns newColumns: [Column], groupNames newNames: [String]) {
        let pid = selectedPID
        columns = newColumns
        groupNames = newNames
        if let pid, let pos = Self.position(of: pid, in: visibleColumns) {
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

    private mutating func handleNormal(_ key: OverlayKey) -> OverlayEffect? {
        let n = count ?? 1
        let wasG = gPending
        let hadCount = count != nil
        gPending = false

        func reset(_ s: inout OverlayState) { s.count = nil }

        switch key {
        case .enter:
            reset(&self)
            return selectedPID.map { .switchTo($0) }
        case .escape:
            reset(&self)
            return .close
        case .down, .ctrlN:
            reset(&self); moveRow(by: n); return nil
        case .up, .ctrlP:
            reset(&self); moveRow(by: -n); return nil
        case .right:
            reset(&self); moveColumn(to: col + n); return nil
        case .left:
            reset(&self); moveColumn(to: col - n); return nil
        case .backspace, .tab:
            reset(&self); return nil
        case .char(let ch):
            if wasG {
                reset(&self)
                if ch == "g" {
                    row = 0
                } else if let d = ch.wholeNumberValue, (1...9).contains(d), d <= visibleColumns.count {
                    moveColumn(to: d - 1, row: 0)
                }
                return nil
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
            case "j": moveRow(by: n)
            case "k": moveRow(by: -n)
            case "l": moveColumn(to: col + n)
            case "h": moveColumn(to: col - n)
            case "g": gPending = true
            case "G": moveRow(by: Int.max / 2)
            case "$": moveColumn(to: visibleColumns.count - 1, row: 0)
            case "x": return selectedPID.map { .untag($0) }
            case "L": return selectedPID.map { .moveGroup($0, delta: 1) }
            case "H": return selectedPID.map { .moveGroup($0, delta: -1) }
            case "J": return selectedPID.map { .reorder($0, delta: 1) }
            case "K": return selectedPID.map { .reorder($0, delta: -1) }
            case "/": mode = .filter(query: "")
            case "t": beginTag()
            default: break
            }
            return nil
        }
    }
}
