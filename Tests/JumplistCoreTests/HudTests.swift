import Testing
@testable import JumplistCore

private let hcols: [Column] = [
    Column(name: "web", isOther: false,
           items: [Item(key: k(1, 1), title: "Chrome", subtitle: "docs"),
                   Item(key: k(1, 2), title: "Chrome", subtitle: "staging"),
                   Item(key: k(1, 3), title: "Safari")], number: 1),
    Column(name: "other", isOther: true, items: [Item(key: k(5), title: "Notes")], number: nil),
]

/// (group, position, total, title, subtitle) of the selected item in a strip message.
private func summary(_ m: HudMessage) -> (String, Int, Int, String, String?)? {
    guard case .strip(let s) = m else { return nil }
    let it = s.items[s.selected]
    return (s.group, s.hiddenBefore + s.selected + 1, s.hiddenBefore + s.items.count + s.hiddenAfter, it.title, it.subtitle)
}

@Test func hudTargetPositionAndTotal() {
    let a = summary(hudMessage(action: .nextInGroup, from: k(1, 1), target: k(1, 2), columns: hcols))
    #expect(a?.0 == "web"); #expect(a?.1 == 2); #expect(a?.2 == 3); #expect(a?.3 == "Chrome"); #expect(a?.4 == "staging")
    let b = summary(hudMessage(action: .nextGroup, from: k(1, 1), target: k(1, 3), columns: hcols))
    #expect(b?.0 == "web"); #expect(b?.1 == 3); #expect(b?.2 == 3); #expect(b?.3 == "Safari"); #expect(b?.4 == nil)
}

@Test func hudNoTargetMessages() {
    #expect(hudMessage(action: .nextInGroup, from: k(5), target: k(5), columns: hcols) == .noTarget("No other window in other"))
    #expect(hudMessage(action: .prevInGroup, from: k(5), target: nil, columns: hcols) == .noTarget("No other window in other"))
    #expect(hudMessage(action: .nextGroup, from: k(1, 1), target: nil, columns: hcols) == .noTarget("No other group"))
    #expect(hudMessage(action: .prevGroup, from: k(1, 1), target: k(1, 1), columns: hcols) == .noTarget("No other group"))
    #expect(hudMessage(action: .last, from: k(1, 1), target: nil, columns: hcols) == .noTarget("No previous window"))
    #expect(hudWindowClosed == .noTarget("Window closed"))
}

@Test func hudOtherGroupName() {
    let o = summary(hudMessage(action: .last, from: k(1, 1), target: k(5), columns: hcols))
    #expect(o?.0 == "other"); #expect(o?.1 == 1); #expect(o?.2 == 1); #expect(o?.3 == "Notes"); #expect(o?.4 == nil)
}

@Test func noGroupMessage() {
    #expect(hudNoGroup(3) == .noTarget("No group 3"))
}
