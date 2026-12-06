import Testing
@testable import JumplistCore

// An alias names the window wherever it is: in a group or in `other`.

@Test func aliasCanBeSetInOther() {
  var s = GroupStore(groupNames: ["a"])
  #expect(s.tag(k(1), into: "other", alias: " work ") == false)
  #expect(s.group(of: k(1)) == nil); #expect(s.alias(of: k(1)) == "work")
  #expect(s.columns(for: [inst(1, "Chrome", window: nil)]).first?.items.first?.subtitle == "work")
}
@Test func taggingIntoOtherMovesOutOfTheGroupAndSetsTheAlias() {
  var s = GroupStore(groupNames: ["a"]); s.tag(k(1), into: "a", alias: "old")
  s.tag(k(1), into: "Other", alias: "new")
  #expect(s.group(of: k(1)) == nil); #expect(s.alias(of: k(1)) == "new")
  s.tag(k(1), into: "other", alias: "  ")
  #expect(s.alias(of: k(1)) == nil)
}
@Test func untagKeepsTheAlias() {
  var s = GroupStore(groupNames: ["a"]); s.tag(k(1), into: "a", alias: "work")
  s.untag(k(1))
  #expect(s.group(of: k(1)) == nil); #expect(s.alias(of: k(1)) == "work")
}
@Test func movingIntoOtherKeepsTheAlias() {
  var s = GroupStore(groupNames: ["a"]); s.tag(k(1), into: "a", alias: "work")
  s.moveToAdjacentGroup(k(1), delta: 1)
  #expect(s.group(of: k(1)) == nil); #expect(s.alias(of: k(1)) == "work")
  s.tag(k(1), into: "a", alias: "work")
  s.place(k(1), inGroup: nil, before: nil, shown: [])
  #expect(s.group(of: k(1)) == nil); #expect(s.alias(of: k(1)) == "work")
  s.tag(k(1), into: "a", alias: "work")
  let cols = s.columns(for: [inst(1, "C"), inst(2, "D")])
  s.moveAlong(k(1), delta: 1, columns: cols)
  #expect(s.group(of: k(1)) == nil); #expect(s.alias(of: k(1)) == "work")
}
@Test func aliasInOtherEndsWithTheWindow() {
  var s = GroupStore(groupNames: []); s.tag(k(1), into: "other", alias: "work")
  s.prune(keeping: [k(2)])
  #expect(s.alias(of: k(1)) == nil)
}
@Test func tagPromptToOtherCarriesTheAlias() {
  let c = [Column(name: "other", isOther: true, items: [Item(key: k(1), title: "Chrome")])]
  var s = OverlayState(columns: c, groupNames: ["a"], selecting: k(1))
  _ = s.handle(.char("t")); _ = s.handle(.tab)
  for ch in "work" { _ = s.handle(.char(ch)) }
  #expect(s.handle(.enter) == .tag(k(1), group: "other", alias: "work"))
}
