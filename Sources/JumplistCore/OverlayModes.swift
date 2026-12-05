import Foundation

public struct TagPrompt: Equatable, Sendable {
    public var key: WindowKey
    public var groupInput: String
    public var aliasInput: String
    public var editingAlias: Bool
    public var highlighted: Int
    /// The prefilled group name is selected: typing replaces it, ⌫/⌃W/⌃U clear it.
    public var groupSelected: Bool

    public init(key: WindowKey, groupInput: String, aliasInput: String, editingAlias: Bool, highlighted: Int,
                groupSelected: Bool = false) {
        self.key = key
        self.groupInput = groupInput
        self.aliasInput = aliasInput
        self.editingAlias = editingAlias
        self.highlighted = highlighted
        self.groupSelected = groupSelected
    }
}

public struct RenamePrompt: Equatable, Sendable {
    /// The group being renamed.
    public var group: String
    public var input: String
    /// The prefilled name is selected: typing replaces it, ⌫/⌃W/⌃U clear it.
    public var selected: Bool

    public init(group: String, input: String, selected: Bool) {
        self.group = group
        self.input = input
        self.selected = selected
    }
}

public enum TagOption: Equatable, Sendable {
    /// Remove the item's group (it goes to "other").
    case untag
    case existing(String)
    case create(String)
}

/// Text-field editing shared by the filter and tag prompts: ⌃W deletes the previous word
/// (trailing spaces, then up to the previous space), ⌃U clears.
func edited(_ text: String, _ key: OverlayKey) -> String? {
    switch key {
    case .ctrlU: return ""
    case .ctrlW:
        var s = Substring(text)
        while s.last == " " { s = s.dropLast() }
        while let c = s.last, c != " " { s = s.dropLast() }
        return String(s)
    default: return nil
    }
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
    // An empty name (or "other") means no group: offer that first, so clearing the field and
    // pressing Enter untags, while ⌃N/↓ can still pick an existing group.
    var options = (input.isEmpty || lower == otherGroupName) ? [TagOption.untag] : []
    let canCreate = !input.isEmpty && lower != otherGroupName
        && !groupNames.contains(where: { $0.lowercased() == lower })
    // With no prefix match (a typo, a new name), creating is the likely intent: rank it first.
    let hasPrefix = groupNames.contains { $0.lowercased().hasPrefix(lower) }
    if canCreate, !hasPrefix { options.append(.create(input)) }
    options += scored.map { TagOption.existing($0.name) }
    if canCreate, hasPrefix { options.append(.create(input)) }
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
                result.append((Column(name: column.name, isOther: column.isOther, items: items,
                                      number: column.number), scores))
            }
        }
        return result
    }

    mutating func handleFilter(_ key: OverlayKey, query: String) -> OverlayEffect? {
        switch key {
        case .escape:
            leaveFilter()
        case .enter, .shiftEnter:
            if let target = selectedKey { mode = .normal; return .switchTo(target, reopen: key == .shiftEnter) }
        case .backspace:
            if query.isEmpty { leaveFilter() } else { setQuery(String(query.dropLast())) }
        case .char(let ch):
            setQuery(query + String(ch))
        case .down, .ctrlN: moveFlat(by: 1)
        case .up, .ctrlP: moveFlat(by: -1)
        case .right: moveColumn(to: col + 1)
        case .left: moveColumn(to: col - 1)
        case .tab: moveFlat(by: 1, wrap: true)
        case .backtab: moveFlat(by: -1, wrap: true)
        case .ctrlD: break
        case .ctrlW, .ctrlU:
            if let q = edited(query, key) { setQuery(q) }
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

    mutating func moveFlat(by delta: Int, wrap: Bool = false) {
        let cols = visibleColumns
        let flat = cols.enumerated().flatMap { c, column in column.items.indices.map { (c, $0) } }
        guard !flat.isEmpty else { return }
        let current = flat.firstIndex(where: { $0 == (col, row) }) ?? 0
        let next = wrap ? ((current + delta) % flat.count + flat.count) % flat.count
                        : min(max(current + delta, 0), flat.count - 1)
        let target = flat[next]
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
        mode = .tag(TagPrompt(key: key, groupInput: group, aliasInput: alias, editingAlias: false, highlighted: 0,
                              groupSelected: !group.isEmpty))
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
            case .untag:
                mode = .normal
                return .untag(p.key)
            case .existing(let n), .create(let n): name = n
            }
            let alias = p.aliasInput.trimmingCharacters(in: .whitespaces)
            mode = .normal
            return .tag(p.key, group: name, alias: alias.isEmpty ? nil : alias)
        case .shiftEnter:
            // The literal input, ignoring the highlighted suggestion.
            let input = p.groupInput.trimmingCharacters(in: .whitespaces)
            if input.isEmpty || input.lowercased() == otherGroupName {
                mode = .normal
                return .untag(p.key)
            }
            let name = groupNames.first { $0.lowercased() == input.lowercased() } ?? input
            let alias = p.aliasInput.trimmingCharacters(in: .whitespaces)
            mode = .normal
            return .tag(p.key, group: name, alias: alias.isEmpty ? nil : alias)
        case .tab, .backtab:
            p.editingAlias.toggle()
            p.groupSelected = false
        case .backspace:
            if p.editingAlias { p.aliasInput = String(p.aliasInput.dropLast()) }
            else { p.groupInput = p.groupSelected ? "" : String(p.groupInput.dropLast()); p.highlighted = 0 }
            p.groupSelected = false
        case .char(let ch):
            if p.editingAlias { p.aliasInput.append(ch) }
            else { p.groupInput = p.groupSelected ? String(ch) : p.groupInput + String(ch); p.highlighted = 0 }
            p.groupSelected = false
        case .down, .ctrlN:
            p.highlighted = min(p.highlighted + 1, max(options.count - 1, 0))
            p.groupSelected = false
        case .up, .ctrlP:
            p.highlighted = max(p.highlighted - 1, 0)
            p.groupSelected = false
        case .ctrlW, .ctrlU:
            if p.editingAlias { p.aliasInput = edited(p.aliasInput, key) ?? p.aliasInput }
            else { p.groupInput = p.groupSelected ? "" : (edited(p.groupInput, key) ?? p.groupInput); p.highlighted = 0 }
            p.groupSelected = false
        case .ctrlD:
            // Deletes the highlighted existing group; the prompt stays open.
            guard !options.isEmpty else { break }
            if case .existing(let name) = options[min(max(p.highlighted, 0), options.count - 1)] {
                // The group is going away: don't leave its name in the field (Enter would
                // re-create it), and keep the highlight inside the shrunken option list.
                groupNames.removeAll { $0 == name }
                if p.groupInput.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(name) == .orderedSame {
                    p.groupInput = ""
                    p.groupSelected = false
                }
                let remaining = tagOptions(for: p, groupNames: groupNames).count
                p.highlighted = min(max(p.highlighted, 0), max(remaining - 1, 0))
                mode = .tag(p)
                return .deleteGroup(name)
            }
        case .left, .right: p.groupSelected = false
        }
        mode = .tag(p)
        return nil
    }

    mutating func beginRename() {
        guard let group = currentGroup else { return }
        mode = .rename(RenamePrompt(group: group, input: group, selected: true))
    }

    mutating func handleRename(_ key: OverlayKey, prompt: RenamePrompt) -> OverlayEffect? {
        var p = prompt
        switch key {
        case .escape:
            mode = .normal
            return nil
        case .enter, .shiftEnter:
            let name = p.input.trimmingCharacters(in: .whitespaces)
            if name == p.group {
                mode = .normal
                return nil
            }
            // Invalid names keep the prompt open.
            if name.isEmpty || name.caseInsensitiveCompare(otherGroupName) == .orderedSame { return nil }
            if groupNames.contains(where: { $0 != p.group && $0.caseInsensitiveCompare(name) == .orderedSame }) {
                return nil
            }
            mode = .normal
            return .renameGroup(from: p.group, to: name)
        case .char(let ch):
            p.input = p.selected ? String(ch) : p.input + String(ch)
            p.selected = false
        case .backspace:
            p.input = p.selected ? "" : String(p.input.dropLast())
            p.selected = false
        case .ctrlW, .ctrlU:
            p.input = p.selected ? "" : (edited(p.input, key) ?? p.input)
            p.selected = false
        case .left, .right:
            p.selected = false
        case .tab, .backtab, .up, .down, .ctrlN, .ctrlP, .ctrlD: break
        }
        mode = .rename(p)
        return nil
    }
}
