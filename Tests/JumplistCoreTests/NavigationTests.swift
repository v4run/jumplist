import Testing
@testable import JumplistCore

private let cols = [col("a", [1, 2, 3]), col("b", [4]), col("other", [5, 6], other: true)]

@Test func inGroupWraps() {
    #expect(targetInGroup(frontmost: 3, columns: cols, .next) == 1)
    #expect(targetInGroup(frontmost: 1, columns: cols, .prev) == 3)
    #expect(targetInGroup(frontmost: 5, columns: cols, .next) == 6)
}

@Test func unknownFrontmostTargetsFirst() {
    #expect(targetInGroup(frontmost: 99, columns: cols, .next) == 1)
    #expect(targetInGroup(frontmost: nil, columns: cols, .prev) == 1)
    #expect(targetGroup(frontmost: 99, columns: cols, history: History(), .next) == 1)
    #expect(targetInGroup(frontmost: nil, columns: [], .next) == nil)
}

@Test func groupJumpUsesLastUsedElseFirstAndWraps() {
    var h = History(); h.recordActivation(6, group: "other"); h.recordActivation(2, group: "a")
    #expect(targetGroup(frontmost: 2, columns: cols, history: h, .next) == 4)
    #expect(targetGroup(frontmost: 4, columns: cols, history: h, .next) == 6)
    #expect(targetGroup(frontmost: 6, columns: cols, history: h, .next) == 2)
    #expect(targetGroup(frontmost: 2, columns: cols, history: h, .prev) == 6)
}

@Test func lastUsedIgnoredIfNoLongerInThatColumn() {
    var h = History(); h.recordActivation(4, group: "a")
    #expect(targetGroup(frontmost: 5, columns: cols, history: h, .next) == 1)
}

@Test func historyTracksPreviousAndToggle() {
    var h = History(); h.recordActivation(1, group: "a"); h.recordActivation(1, group: "a"); h.recordActivation(4, group: "b")
    #expect(h.previous == 1); #expect(toggleTarget(history: h, columns: cols) == 1)
    h.forget(1); #expect(h.previous == nil); #expect(toggleTarget(history: h, columns: cols) == nil)
}
