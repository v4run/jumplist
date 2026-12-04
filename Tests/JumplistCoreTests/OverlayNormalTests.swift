import Testing
@testable import JumplistCore

private let cols = [col("a", [1, 2, 3]), col("b", [4]), col("other", [5, 6], other: true)]

@Test func opensOnFrontmost() {
    let s = OverlayState(columns: cols, groupNames: ["a", "b"], selecting: 4)
    #expect(s.selectedPID == 4)
}

@Test func initUnknownPIDSelectsFirst() {
    #expect(OverlayState(columns: cols, groupNames: [], selecting: 99).selectedPID == 1)
}

@Test func hjklWithRowClamp() {
    var s = OverlayState(columns: cols, groupNames: [], selecting: 3)
    _ = s.handle(.char("l")); #expect(s.selectedPID == 4)
    _ = s.handle(.char("l")); _ = s.handle(.char("j")); #expect(s.selectedPID == 6)
    _ = s.handle(.char("j")); #expect(s.selectedPID == 6)
    _ = s.handle(.char("h")); _ = s.handle(.char("h")); #expect(s.selectedPID == 1)
}

@Test func countsAndJumps() {
    var s = OverlayState(columns: cols, groupNames: [], selecting: 1)
    _ = s.handle(.char("2")); #expect(s.pendingCount == 2)
    _ = s.handle(.char("j")); #expect(s.selectedPID == 3); #expect(s.pendingCount == nil)
    _ = s.handle(.char("g")); _ = s.handle(.char("g")); #expect(s.selectedPID == 1)
    _ = s.handle(.char("G")); #expect(s.selectedPID == 3)
    _ = s.handle(.char("$")); #expect(s.selectedPID == 5)
    _ = s.handle(.char("0")); #expect(s.selectedPID == 1)
    _ = s.handle(.char("g")); _ = s.handle(.char("2")); #expect(s.selectedPID == 4)
    _ = s.handle(.char("1")); _ = s.handle(.char("0")); _ = s.handle(.char("l")); #expect(s.selectedPID == 5)
}

@Test func gOutOfRangeAndCancel() {
    var s = OverlayState(columns: cols, groupNames: [], selecting: 2)
    _ = s.handle(.char("g")); _ = s.handle(.char("9")); #expect(s.selectedPID == 2)
    _ = s.handle(.char("g")); _ = s.handle(.char("j")); #expect(s.selectedPID == 2)
    _ = s.handle(.char("j")); #expect(s.selectedPID == 3)
}

@Test func effects() {
    var s = OverlayState(columns: cols, groupNames: [], selecting: 2)
    #expect(s.handle(.enter) == .switchTo(2)); #expect(s.handle(.escape) == .close)
    #expect(s.handle(.char("x")) == .untag(2))
    #expect(s.handle(.char("L")) == .moveGroup(2, delta: 1)); #expect(s.handle(.char("H")) == .moveGroup(2, delta: -1))
    #expect(s.handle(.char("J")) == .reorder(2, delta: 1)); #expect(s.handle(.char("K")) == .reorder(2, delta: -1))
    #expect(s.handle(.char("q")) == nil)
}

@Test func refreshFollowsPIDAcrossColumns() {
    var s = OverlayState(columns: cols, groupNames: [], selecting: 2)
    let moved = [col("a", [1, 3]), col("b", [4, 2]), col("other", [5, 6], other: true)]
    s.refresh(columns: moved, groupNames: [])
    #expect(s.selectedPID == 2); #expect(s.col == 1)
}

@Test func refreshClampsWhenPIDGone() {
    var s = OverlayState(columns: cols, groupNames: [], selecting: 3)
    s.refresh(columns: [col("a", [1]), col("b", [4]), col("other", [5], other: true)], groupNames: [])
    #expect(s.selectedPID == 1)
    var t = OverlayState(columns: cols, groupNames: [], selecting: 5)
    t.refresh(columns: [col("a", [1]), col("b", [4])], groupNames: [])
    #expect(t.selectedPID == 4)
}

@Test func emptyOverlayIsSafe() {
    var s = OverlayState(columns: [], groupNames: [], selecting: nil)
    #expect(s.handle(.enter) == nil); #expect(s.handle(.char("j")) == nil)
}
