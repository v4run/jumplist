import Testing
import Foundation
@testable import JumplistCore

/// a: [1, 2], b: [3], other: [4, 5, 6] (launch order).
private func fixture() -> (GroupStore, [Instance]) {
  var s = GroupStore(groupNames: ["a", "b"])
  s.tag(k(1), into: "a", alias: "one"); s.tag(k(2), into: "a", alias: nil); s.tag(k(3), into: "b", alias: nil)
  let insts = (1...6).map { inst(Int32($0), "App\($0)", launched: Double($0)) }
  return (s, insts)
}
private func layout(_ s: GroupStore, _ insts: [Instance]) -> [[WindowKey]] {
  s.columns(for: insts).map { $0.items.map(\.key) }
}

@Test func reorderInOtherAdoptsTheShownOrder() {
  var (s, insts) = fixture()
  s.reorder(k(4), delta: 1, other: [k(4), k(5), k(6)])
  #expect(layout(s, insts) == [[k(1), k(2)], [k(3)], [k(5), k(4), k(6)]])
  s.reorder(k(6), delta: -2, other: s.columns(for: insts)[2].items.map(\.key))
  #expect(layout(s, insts)[2] == [k(6), k(5), k(4)])
}
@Test func newWindowsInOtherFollowTheManualOrder() {
  var (s, insts) = fixture()
  s.reorder(k(5), delta: -1, other: [k(4), k(5), k(6)])
  let more = insts + [inst(7, "App7", launched: 0.5)]  // launched earliest, still goes last
  #expect(layout(s, more)[2] == [k(5), k(4), k(6), k(7)])
}
@Test func moveAlongReordersWithinAGroup() {
  var (s, insts) = fixture()
  s.moveAlong(k(1), delta: 1, columns: s.columns(for: insts))
  #expect(layout(s, insts)[0] == [k(2), k(1)])
}
@Test func moveAlongCrossesToTheNextGroupsStartAndKeepsAlias() {
  var (s, insts) = fixture()
  s.moveAlong(k(1), delta: 1, columns: s.columns(for: insts))
  s.moveAlong(k(1), delta: 1, columns: s.columns(for: insts))
  #expect(layout(s, insts) == [[k(2)], [k(1), k(3)], [k(4), k(5), k(6)]])
  #expect(s.alias(of: k(1)) == "one")
}
@Test func moveAlongBackLandsAtThePreviousGroupsEnd() {
  var (s, insts) = fixture()
  s.moveAlong(k(3), delta: -1, columns: s.columns(for: insts))
  #expect(layout(s, insts) == [[k(1), k(2), k(3)], [k(4), k(5), k(6)]])
}
@Test func moveAlongIntoAndOutOfOther() {
  var (s, insts) = fixture()
  s.moveAlong(k(3), delta: 1, columns: s.columns(for: insts))   // b's end → other's start
  #expect(layout(s, insts) == [[k(1), k(2)], [k(3), k(4), k(5), k(6)]])
  #expect(s.group(of: k(3)) == nil)
  s.moveAlong(k(4), delta: -1, columns: s.columns(for: insts))  // within other
  #expect(layout(s, insts)[1] == [k(4), k(3), k(5), k(6)])
  s.moveAlong(k(4), delta: -1, columns: s.columns(for: insts))  // other's start → a's end
  #expect(layout(s, insts) == [[k(1), k(2), k(4)], [k(3), k(5), k(6)]])
}
@Test func moveAlongStopsAtTheEnds() {
  var (s, insts) = fixture()
  let before = s
  s.moveAlong(k(1), delta: -1, columns: s.columns(for: insts))
  s.moveAlong(k(6), delta: 1, columns: s.columns(for: insts))
  #expect(s == before)
}
@Test func moveAlongPastTheLastGroupWithNoOtherShown() {
  var s = GroupStore(groupNames: ["a"]); s.tag(k(1), into: "a", alias: nil)
  let insts = [inst(1, "App1")]
  s.moveAlong(k(1), delta: 1, columns: s.columns(for: insts))
  #expect(s.group(of: k(1)) == nil)
}
@Test func moveToNeighbourStart() {
  var (s, insts) = fixture()
  s.moveToNeighbourStart(k(2), delta: 1, columns: s.columns(for: insts))
  #expect(layout(s, insts) == [[k(1)], [k(2), k(3)], [k(4), k(5), k(6)]])
  s.moveToNeighbourStart(k(6), delta: -1, columns: s.columns(for: insts))
  #expect(layout(s, insts) == [[k(1)], [k(6), k(2), k(3)], [k(4), k(5)]])
  s.moveToNeighbourStart(k(3), delta: 1, columns: s.columns(for: insts))
  #expect(layout(s, insts)[2] == [k(3), k(4), k(5)])
  let before = s
  s.moveToNeighbourStart(k(1), delta: -1, columns: s.columns(for: insts))
  #expect(s == before)
}
@Test func pruneDropsClosedWindowsFromOtherOrder() {
  var (s, insts) = fixture()
  s.reorder(k(6), delta: -2, other: [k(4), k(5), k(6)])
  s.prune(keeping: [k(1), k(2), k(3), k(4), k(5)])
  #expect(layout(s, Array(insts.prefix(5)))[2] == [k(4), k(5)])
  // A reused key after closing is new: it goes to the end.
  #expect(layout(s, insts)[2] == [k(4), k(5), k(6)])
}

// Shift + a motion key moves the window the way the motion key moves the selection.
@Test func moveKeysPerLayout() {
  var s = OverlayState(columns: [col("a", [k(1), k(2)])], groupNames: ["a"], selecting: k(2))
  s.layout = .list
  #expect(s.handle(.char("J")) == .moveAlong(k(2), delta: 1))
  #expect(s.handle(.char("K")) == .moveAlong(k(2), delta: -1))
  #expect(s.handle(.char("L")) == .moveToNeighbourStart(k(2), delta: 1))
  #expect(s.handle(.char("H")) == .moveToNeighbourStart(k(2), delta: -1))
  s.layout = .strip
  #expect(s.handle(.char("L")) == .moveAlong(k(2), delta: 1))
  #expect(s.handle(.char("H")) == .moveAlong(k(2), delta: -1))
  #expect(s.handle(.char("J")) == .moveToNeighbourStart(k(2), delta: -1))  // left, like j
  #expect(s.handle(.char("K")) == .moveToNeighbourStart(k(2), delta: 1))
  s.layout = .columns
  #expect(s.handle(.char("J")) == .reorder(k(2), delta: 1))
  #expect(s.handle(.char("L")) == .moveGroup(k(2), delta: 1))
}
