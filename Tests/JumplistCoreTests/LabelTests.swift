import Testing
@testable import JumplistCore

@Test func labelsAssignInVisualOrder() {
  var b = LabelBook(); b.sync([k(1,1), k(2,2), k(3,3)])
  #expect([k(1,1), k(2,2), k(3,3)].map { b.label(for: $0) } == ["a", "s", "d"])
}
@Test func labelsStayWhenAWindowCloses() {
  var b = LabelBook(); b.sync([k(1,1), k(2,2), k(3,3)]); b.sync([k(1,1), k(3,3)])
  #expect(b.label(for: k(3,3)) == "d")
  b.sync([k(1,1), k(3,3), k(4,4)]); #expect(b.label(for: k(4,4)) == "s")  // reuses the freed label
}
@Test func overflowUsesPrefixesThenNothing() {
  var b = LabelBook(); let keys = (1...57).map { k(Int32($0), UInt32($0)) }; b.sync(keys)
  #expect(b.label(for: keys[13]) == "p"); #expect(b.label(for: keys[14]) == "za")
  #expect(b.label(for: keys[55]) == "bp")
}
@Test func overflowLeavesRowsUnlabelled() {
  var b = LabelBook(); let keys = (1...57).map { k(Int32($0), UInt32($0)) }; b.sync(keys)
  #expect(b.label(for: keys[56]) == nil)
}
@Test func windowlessLabelFollowsItsFirstWindow() {
  var b = LabelBook(); b.sync([k(1,1), k(7)]); b.sync([k(1,1), k(7,70)])
  #expect(b.label(for: k(7,70)) == "s")
}
@Test func typingALabelSwitches() {
  var s = OverlayState(columns: labeled([col("a", [k(1,1), k(2,2)])], with: book([k(1,1), k(2,2)])),
                       groupNames: ["a"], selecting: k(1,1), jumpLabels: true)
  #expect(s.handle(.char("s")) == .switchTo(k(2,2)))
}
@Test func prefixThenLabelSwitches() {
  let keys = (1...15).map { k(Int32($0), UInt32($0)) }
  var s = OverlayState(columns: labeled([col("a", keys)], with: book(keys)),
                       groupNames: ["a"], selecting: keys[0], jumpLabels: true)
  #expect(s.handle(.char("z")) == nil)
  #expect(s.labelPrefix == "z")
  #expect(s.handle(.char("a")) == .switchTo(keys[14]))
}
@Test func prefixThenCommandRunsCommand() {
  let keys = [k(1,1), k(2,2)]
  var s = OverlayState(columns: labeled([col("a", keys)], with: book(keys)),
                       groupNames: ["a"], selecting: keys[0], jumpLabels: true)
  #expect(s.handle(.char("z")) == nil)
  #expect(s.handle(.char("j")) == nil)
  #expect(s.labelPrefix == nil)
  #expect(s.selectedKey == keys[1])
}
@Test func escapeClearsPrefixWithoutClosing() {
  let keys = [k(1,1)]
  var s = OverlayState(columns: labeled([col("a", keys)], with: book(keys)),
                       groupNames: ["a"], selecting: keys[0], jumpLabels: true)
  _ = s.handle(.char("z"))
  #expect(s.handle(.escape) == nil)
  #expect(s.labelPrefix == nil)
  #expect(s.handle(.escape) == .close)
}
@Test func labelsOffKeepLettersInert() {
  let keys = [k(1,1), k(2,2)]
  var s = OverlayState(columns: labeled([col("a", keys)], with: book(keys)),
                       groupNames: ["a"], selecting: keys[0], jumpLabels: false)
  #expect(s.handle(.char("s")) == nil)
  #expect(s.selectedKey == keys[0])
}
@Test func commandKeysAreNeverLabels() {
  #expect(Set(labelSingles + labelPrefixes).isDisjoint(with: Set("hjklgGtxuqHJKLRD/?$<>0123456789")))
}
@Test func aliveUnlistedWindowKeepsItsLabel() {
  var b = LabelBook(); let all: Set = [k(1,1), k(2,2), k(3,3)]
  b.sync([k(1,1), k(2,2), k(3,3)], alive: all)
  b.sync([k(1,1), k(3,3), k(4,4)], alive: all.union([k(4,4)]))  // (2,2) briefly unlisted, still alive
  #expect(b.label(for: k(4,4)) == "f")                          // doesn't take s
  b.sync([k(1,1), k(2,2), k(3,3), k(4,4)], alive: all.union([k(4,4)]))
  #expect([k(1,1), k(2,2), k(3,3), k(4,4)].map { b.label(for: $0) } == ["a", "s", "d", "f"])
}
@Test func windowlessStandInDoesNotShiftAliveWindowsLabels() {
  var b = LabelBook(); let alive: Set = [k(1,1), k(7,70), k(7,71), k(7,72), k(7)]
  b.sync([k(1,1), k(7,70), k(7,71), k(7,72)], alive: alive)
  let before = [k(7,70), k(7,71), k(7,72)].map { b.label(for: $0) }
  #expect(before == ["s", "d", "f"])
  b.sync([k(1,1), k(7)], alive: alive)                          // app busy: only its stand-in is listed
  #expect(b.label(for: k(7)) == "e")
  b.sync([k(1,1), k(7,72), k(7,70), k(7,71)], alive: alive)     // windows return, in any order
  #expect([k(7,70), k(7,71), k(7,72)].map { b.label(for: $0) } == before)
  #expect(b.label(for: k(7)) == nil)
  b.sync([k(1,1), k(7,70), k(7,71), k(7,72), k(8,80)], alive: alive.union([k(8,80)]))
  #expect(b.label(for: k(8,80)) == "e")                         // the stand-in's label was freed
}
@Test func deadWindowLabelIsFreed() {
  var b = LabelBook(); b.sync([k(1,1), k(2,2)], alive: [k(1,1), k(2,2)])
  b.sync([k(1,1), k(3,3)], alive: [k(1,1), k(3,3)])
  #expect(b.label(for: k(3,3)) == "s")
}
@Test func windowlessHeirIsLowestUnlabelledWindowID() {
  var b = LabelBook(); b.sync([k(1,1), k(7)])
  b.sync([k(1,1), k(7,90), k(7,70)])                            // visual order differs from ID order
  #expect(b.label(for: k(7,70)) == "s")
  #expect(b.label(for: k(7,90)) == "d")
}
