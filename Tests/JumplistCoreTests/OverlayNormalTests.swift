import Testing
@testable import JumplistCore

private let cols = [col("a", [k(1), k(2), k(3)], number: 1), col("b", [k(4)], number: 2), col("other", [k(5), k(6)], other: true)]

@Test func opensOnFrontmost() {
    let s = OverlayState(columns: cols, groupNames: ["a", "b"], selecting: k(4))
    #expect(s.selectedKey == k(4))
}

@Test func initUnknownPIDSelectsFirst() {
    #expect(OverlayState(columns: cols, groupNames: [], selecting: k(99)).selectedKey == k(1))
}

@Test func hjklWithRowClamp() {
    var s = OverlayState(columns: cols, groupNames: [], selecting: k(3))
    _ = s.handle(.char("l")); #expect(s.selectedKey == k(4))
    _ = s.handle(.char("l")); _ = s.handle(.char("j")); #expect(s.selectedKey == k(6))
    _ = s.handle(.char("j")); #expect(s.selectedKey == k(6))
    _ = s.handle(.char("h")); _ = s.handle(.char("h")); #expect(s.selectedKey == k(1))
}

@Test func countsAndJumps() {
    var s = OverlayState(columns: cols, groupNames: [], selecting: k(1))
    _ = s.handle(.char("2")); #expect(s.pendingCount == 2)
    _ = s.handle(.char("j")); #expect(s.selectedKey == k(3)); #expect(s.pendingCount == nil)
    _ = s.handle(.char("g")); _ = s.handle(.char("g")); #expect(s.selectedKey == k(1))
    _ = s.handle(.char("G")); #expect(s.selectedKey == k(3))
    _ = s.handle(.char("$")); #expect(s.selectedKey == k(5))
    _ = s.handle(.char("0")); #expect(s.selectedKey == k(1))
    _ = s.handle(.char("g")); _ = s.handle(.char("2")); #expect(s.selectedKey == k(4))
    _ = s.handle(.char("1")); _ = s.handle(.char("0")); _ = s.handle(.char("l")); #expect(s.selectedKey == k(5))
}

@Test func gOutOfRangeAndCancel() {
    var s = OverlayState(columns: cols, groupNames: [], selecting: k(2))
    _ = s.handle(.char("g")); _ = s.handle(.char("9")); #expect(s.selectedKey == k(2))
    _ = s.handle(.char("g")); _ = s.handle(.char("j")); #expect(s.selectedKey == k(2))
    _ = s.handle(.char("j")); #expect(s.selectedKey == k(3))
}

@Test func effects() {
    var s = OverlayState(columns: cols, groupNames: [], selecting: k(2))
    #expect(s.handle(.enter) == .switchTo(k(2))); #expect(s.handle(.escape) == .close)
    #expect(s.handle(.char("x")) == .untag(k(2)))
    #expect(s.handle(.char("L")) == .moveGroup(k(2), delta: 1)); #expect(s.handle(.char("H")) == .moveGroup(k(2), delta: -1))
    #expect(s.handle(.char("J")) == .reorder(k(2), delta: 1)); #expect(s.handle(.char("K")) == .reorder(k(2), delta: -1))
    #expect(s.handle(.char("q")) == .close)
}

@Test func refreshFollowsPIDAcrossColumns() {
    var s = OverlayState(columns: cols, groupNames: [], selecting: k(2))
    let moved = [col("a", [k(1), k(3)]), col("b", [k(4), k(2)]), col("other", [k(5), k(6)], other: true)]
    s.refresh(columns: moved, groupNames: [])
    #expect(s.selectedKey == k(2)); #expect(s.col == 1)
}

@Test func refreshClampsWhenPIDGone() {
    var s = OverlayState(columns: cols, groupNames: [], selecting: k(3))
    s.refresh(columns: [col("a", [k(1)]), col("b", [k(4)]), col("other", [k(5)], other: true)], groupNames: [])
    #expect(s.selectedKey == k(1))
    var t = OverlayState(columns: cols, groupNames: [], selecting: k(5))
    t.refresh(columns: [col("a", [k(1)]), col("b", [k(4)])], groupNames: [])
    #expect(t.selectedKey == k(4))
}

@Test func emptyOverlayIsSafe() {
    var s = OverlayState(columns: [], groupNames: [], selecting: nil)
    #expect(s.handle(.enter) == nil); #expect(s.handle(.char("j")) == nil)
}

@Test func refreshAfterSelectedWindowCloses() {
    var st = OverlayState(columns: [col("g", [k(1, 10), k(1, 11), k(1, 12)])], groupNames: ["g"], selecting: k(1, 11))
    st.refresh(columns: [col("g", [k(1, 10), k(1, 12)])], groupNames: ["g"])
    #expect(st.selectedKey == k(1, 12))
}

@Test func listNavigationCrossesSections() {
  var s = OverlayState(columns: [col("a", [k(1), k(2)]), col("b", [k(3)])], groupNames: ["a","b"], selecting: k(2))
  s.layout = .list
  _ = s.handle(.char("j")); #expect(s.selectedKey == k(3))
  _ = s.handle(.char("j")); #expect(s.selectedKey == k(3))   // no wrap
  _ = s.handle(.char("k")); #expect(s.selectedKey == k(2))
}
@Test func listNavigationHLGoToSectionStart() {
  var s = OverlayState(columns: [col("a", [k(1), k(2)]), col("b", [k(3), k(4)])], groupNames: ["a","b"], selecting: k(2))
  s.layout = .list
  _ = s.handle(.char("l")); #expect(s.selectedKey == k(3))
  _ = s.handle(.char("j")); _ = s.handle(.char("h")); #expect(s.selectedKey == k(1))
}

// Strip: groups sit side by side, so h/l step through windows (crossing groups) and j/k jump groups.
@Test func stripHLStepThroughWindowsAcrossGroups() {
  var s = OverlayState(columns: [col("a", [k(1), k(2)]), col("b", [k(3), k(4)])], groupNames: ["a","b"], selecting: k(1))
  s.layout = .strip
  _ = s.handle(.char("l")); #expect(s.selectedKey == k(2))
  _ = s.handle(.char("l")); #expect(s.selectedKey == k(3))   // crosses into "b"
  _ = s.handle(.right); #expect(s.selectedKey == k(4))
  _ = s.handle(.char("l")); #expect(s.selectedKey == k(4))   // no wrap
  _ = s.handle(.char("3")); _ = s.handle(.char("h")); #expect(s.selectedKey == k(1))
  _ = s.handle(.left); #expect(s.selectedKey == k(1))
}
@Test func stripJKJumpGroups() {
  var s = OverlayState(columns: [col("a", [k(1), k(2)]), col("b", [k(3), k(4)])], groupNames: ["a","b"], selecting: k(2))
  s.layout = .strip
  _ = s.handle(.char("j")); #expect(s.selectedKey == k(3))
  _ = s.handle(.char("l")); _ = s.handle(.down); #expect(s.selectedKey == k(4))  // last group: stays
  _ = s.handle(.char("k")); #expect(s.selectedKey == k(1))
  _ = s.handle(.up); #expect(s.selectedKey == k(1))
}
@Test func stripReorderKeysFollowTheAxis() {
  var s = OverlayState(columns: [col("a", [k(1), k(2)])], groupNames: ["a"], selecting: k(2))
  s.layout = .strip
  #expect(s.handle(.char("H")) == .reorder(k(2), delta: -1))
  #expect(s.handle(.char("L")) == .reorder(k(2), delta: 1))
  #expect(s.handle(.char("J")) == .moveGroup(k(2), delta: 1))
  #expect(s.handle(.char("K")) == .moveGroup(k(2), delta: -1))
  s.layout = .columns
  #expect(s.handle(.char("H")) == .moveGroup(k(2), delta: -1))
  #expect(s.handle(.char("J")) == .reorder(k(2), delta: 1))
}
@Test func stripCtrlNPStepItems() {
  var s = OverlayState(columns: [col("a", [k(1)]), col("b", [k(2), k(3)])], groupNames: ["a","b"], selecting: k(1))
  s.layout = .strip
  _ = s.handle(.ctrlN); #expect(s.selectedKey == k(2))
  _ = s.handle(.ctrlN); #expect(s.selectedKey == k(3))
  _ = s.handle(.ctrlP); #expect(s.selectedKey == k(2))
}
