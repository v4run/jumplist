import Testing
@testable import JumplistCore

private let cols = [col("a", [k(1), k(2), k(3)]), col("b", [k(4)]), col("other", [k(5), k(6)], other: true)]

@Test func inGroupWraps() {
    #expect(targetInGroup(frontmost: k(3), columns: cols, .next) == k(1))
    #expect(targetInGroup(frontmost: k(1), columns: cols, .prev) == k(3))
    #expect(targetInGroup(frontmost: k(5), columns: cols, .next) == k(6))
}

@Test func unknownFrontmostTargetsFirst() {
    #expect(targetInGroup(frontmost: k(99), columns: cols, .next) == k(1))
    #expect(targetInGroup(frontmost: nil, columns: cols, .prev) == k(1))
    #expect(targetGroup(frontmost: k(99), columns: cols, history: History(), .next) == k(1))
    #expect(targetInGroup(frontmost: nil, columns: [], .next) == nil)
}

@Test func groupJumpUsesLastUsedElseFirstAndWraps() {
    var h = History(); h.recordActivation(k(6), group: "other"); h.recordActivation(k(2), group: "a")
    #expect(targetGroup(frontmost: k(2), columns: cols, history: h, .next) == k(4))
    #expect(targetGroup(frontmost: k(4), columns: cols, history: h, .next) == k(6))
    #expect(targetGroup(frontmost: k(6), columns: cols, history: h, .next) == k(2))
    #expect(targetGroup(frontmost: k(2), columns: cols, history: h, .prev) == k(6))
}

@Test func lastUsedIgnoredIfNoLongerInThatColumn() {
    var h = History(); h.recordActivation(k(4), group: "a")
    #expect(targetGroup(frontmost: k(5), columns: cols, history: h, .next) == k(1))
}

@Test func historyTracksPreviousAndToggle() {
    var h = History(); h.recordActivation(k(1), group: "a"); h.recordActivation(k(1), group: "a"); h.recordActivation(k(4), group: "b")
    #expect(h.previous == k(1)); #expect(toggleTarget(history: h, columns: cols) == k(1))
    h.forget(k(1)); #expect(h.previous == nil); #expect(toggleTarget(history: h, columns: cols) == nil)
}

@Test func historyForgetsPrunedKeys() {
    var h = History()
    h.recordActivation(k(1, 10), group: "g"); h.recordActivation(k(1, 11), group: "g")
    h.forget(k(1, 10))
    #expect(h.previous == nil && h.current == k(1, 11))
}

@Test func toggleBetweenWindowsOfSameApp() {
    var h = History()
    h.recordActivation(k(1, 10), group: "other"); h.recordActivation(k(1, 11), group: "other")
    #expect(toggleTarget(history: h, columns: [col("other", [k(1, 10), k(1, 11)], other: true)]) == k(1, 10))
}
