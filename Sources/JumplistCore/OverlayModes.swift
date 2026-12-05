import Foundation

public struct TagPrompt: Equatable, Sendable {
    public var key: WindowKey
    public var groupInput: String
    public var aliasInput: String
    public var editingAlias: Bool
    public var highlighted: Int

    public init(key: WindowKey, groupInput: String, aliasInput: String, editingAlias: Bool, highlighted: Int) {
        self.key = key
        self.groupInput = groupInput
        self.aliasInput = aliasInput
        self.editingAlias = editingAlias
        self.highlighted = highlighted
    }
}

public enum TagOption: Equatable, Sendable {
    case existing(String)
    case create(String)
}

public func tagOptions(for prompt: TagPrompt, groupNames: [String]) -> [TagOption] {
    let input = prompt.groupInput.trimmingCharacters(in: .whitespaces)
    var scored: [(index: Int, score: Int, name: String)] = []
    for (i, name) in groupNames.enumerated() {
        if let s = fuzzyScore(input, name) { scored.append((i, s, name)) }
    }
    scored.sort { $0.score != $1.score ? $0.score > $1.score : $0.index < $1.index }
    let lower = input.lowercased()
    // An exact (case-insensitive) match goes first, so a prefilled current group stays selected.
    if let exact = scored.firstIndex(where: { $0.name.lowercased() == lower }) {
        scored.insert(scored.remove(at: exact), at: 0)
    }
    var options = scored.map { TagOption.existing($0.name) }
    if !input.isEmpty, lower != "other", !groupNames.contains(where: { $0.lowercased() == lower }) {
        options.append(.create(input))
    }
    return options
}

extension OverlayState {
    typealias Scored = (column: Column, scores: [Int])

    /// Columns reduced to items matching `query`, with each kept item's score.
    func filteredColumns(query: String) -> [Scored] {
        var result: [Scored] = []
        for column in columns {
            let nameScore = fuzzyScore(query, column.name)
            var items: [Item] = []
            var scores: [Int] = []
            for item in column.items {
                let candidates = [fuzzyScore(query, item.title),
                                  item.subtitle.flatMap { fuzzyScore(query, $0) },
                                  nameScore].compactMap { $0 }
                if let best = candidates.max() {
                    items.append(item)
                    scores.append(best)
                }
            }
            if !items.isEmpty {
                result.append((Column(name: column.name, isOther: column.isOther, items: items), scores))
            }
        }
        return result
    }

    mutating func handleFilter(_ key: OverlayKey, query: String) -> OverlayEffect? {
        switch key {
        case .escape:
            leaveFilter()
        case .enter:
            if let key = selectedKey { mode = .normal; return .switchTo(key) }
        case .backspace:
            if query.isEmpty { leaveFilter() } else { setQuery(String(query.dropLast())) }
        case .char(let ch):
            setQuery(query + String(ch))
        case .down, .ctrlN: moveFlat(by: 1)
        case .up, .ctrlP: moveFlat(by: -1)
        case .right: moveColumn(to: col + 1)
        case .left: moveColumn(to: col - 1)
        case .tab: break
        }
        return nil
    }

    private mutating func leaveFilter() {
        let key = selectedKey
        mode = .normal
        if let key, let pos = Self.positionOf(key, in: columns) {
            col = pos.col
            row = pos.row
        } else {
            clampPosition()
        }
    }

    private mutating func setQuery(_ query: String) {
        let previous = selectedKey
        mode = .filter(query: query)
        let scored = filteredColumns(query: query)
        if query.isEmpty {
            if let previous, let pos = Self.positionOf(previous, in: scored.map(\.column)) {
                col = pos.col
                row = pos.row
            } else { clampPosition() }
            return
        }
        var best: (score: Int, col: Int, row: Int)?
        for (c, entry) in scored.enumerated() {
            for (r, s) in entry.scores.enumerated() where best == nil || s > best!.score {
                best = (s, c, r)
            }
        }
        if let best {
            col = best.col
            row = best.row
        } else {
            col = 0
            row = 0
        }
    }

    private mutating func moveFlat(by delta: Int) {
        let cols = visibleColumns
        let flat = cols.enumerated().flatMap { c, column in column.items.indices.map { (c, $0) } }
        guard !flat.isEmpty else { return }
        let current = flat.firstIndex(where: { $0 == (col, row) }) ?? 0
        let target = flat[min(max(current + delta, 0), flat.count - 1)]
        col = target.0
        row = target.1
    }

    static func positionOf(_ key: WindowKey, in columns: [Column]) -> (col: Int, row: Int)? {
        for (c, column) in columns.enumerated() {
            if let r = column.items.firstIndex(where: { $0.key == key }) { return (c, r) }
        }
        return nil
    }

    mutating func beginTag() {
        guard let key = selectedKey else { return }
        // Prefill the current group (empty for "other") so Tab → alias → Enter keeps the group.
        let column = columns.first { $0.items.contains { $0.key == key } }
        let alias = column?.items.first(where: { $0.key == key })?.alias ?? ""
        let group = (column?.isOther ?? true) ? "" : column!.name
        mode = .tag(TagPrompt(key: key, groupInput: group, aliasInput: alias, editingAlias: false, highlighted: 0))
    }

    mutating func handleTag(_ key: OverlayKey, prompt: TagPrompt) -> OverlayEffect? {
        var p = prompt
        let options = tagOptions(for: p, groupNames: groupNames)
        switch key {
        case .escape:
            mode = .normal
            return nil
        case .enter:
            guard !options.isEmpty else { return nil }
            let option = options[min(max(p.highlighted, 0), options.count - 1)]
            let name: String
            switch option {
            case .existing(let n), .create(let n): name = n
            }
            let alias = p.aliasInput.trimmingCharacters(in: .whitespaces)
            mode = .normal
            return .tag(p.key, group: name, alias: alias.isEmpty ? nil : alias)
        case .tab:
            p.editingAlias.toggle()
        case .backspace:
            if p.editingAlias { p.aliasInput = String(p.aliasInput.dropLast()) }
            else { p.groupInput = String(p.groupInput.dropLast()); p.highlighted = 0 }
        case .char(let ch):
            if p.editingAlias { p.aliasInput.append(ch) }
            else { p.groupInput.append(ch); p.highlighted = 0 }
        case .down, .ctrlN:
            p.highlighted = min(p.highlighted + 1, max(options.count - 1, 0))
        case .up, .ctrlP:
            p.highlighted = max(p.highlighted - 1, 0)
        case .left, .right: break
        }
        mode = .tag(p)
        return nil
    }
}
