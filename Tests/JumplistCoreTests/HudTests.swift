import Testing
@testable import JumplistCore

private let hcols: [Column] = [
    Column(name: "web", isOther: false,
           items: [Item(key: k(1, 1), title: "Chrome", subtitle: "docs"),
                   Item(key: k(1, 2), title: "Chrome", subtitle: "staging"),
                   Item(key: k(1, 3), title: "Safari")], number: 1),
    Column(name: "other", isOther: true, items: [Item(key: k(5), title: "Notes")], number: nil),
]

@Test func hudTargetPositionAndTotal() {
    #expect(hudMessage(action: .nextInGroup, from: k(1, 1), target: k(1, 2), columns: hcols)
            == .target(group: "web", position: 2, total: 3, title: "Chrome", subtitle: "staging"))
    #expect(hudMessage(action: .nextGroup, from: k(1, 1), target: k(1, 3), columns: hcols)
            == .target(group: "web", position: 3, total: 3, title: "Safari", subtitle: nil))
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
    #expect(hudMessage(action: .last, from: k(1, 1), target: k(5), columns: hcols)
            == .target(group: "other", position: 1, total: 1, title: "Notes", subtitle: nil))
}
