import Testing
import Foundation
@testable import JumplistCore

@Test func untaggedGoToOtherByLaunchDateThenPID() {
  let s = GroupStore(groupNames: ["api"])
  let cols = s.columns(for: [inst(3, "C", launched: 20), inst(1, "A", launched: nil), inst(2, "B", launched: 10)])
  #expect(cols.map(\.name) == ["other"]); #expect(cols[0].items.map(\.pid) == [2, 3, 1])
}
@Test func tagOrderIsStableAndEmptyGroupsHidden() {
  var s = GroupStore(groupNames: ["api", "web", "comms"])
  s.tag(5, into: "comms", alias: nil); s.tag(4, into: "api", alias: nil); s.tag(6, into: "api", alias: nil)
  let cols = s.columns(for: [inst(4, "G"), inst(5, "S"), inst(6, "C")])
  #expect(cols.map(\.name) == ["api", "comms"]); #expect(cols[0].items.map(\.pid) == [4, 6])
}
@Test func tagNewGroupAppendsAndReportsCreated() {
  var s = GroupStore(groupNames: ["api"])
  #expect(s.tag(1, into: "web", alias: nil) == true); #expect(s.groupNames == ["api", "web"])
  #expect(s.tag(2, into: "API", alias: nil) == false); #expect(s.group(of: 2) == "api")
}
@Test func tagIntoOtherOrBlankUntagsOrNoops() {
  var s = GroupStore(groupNames: ["api"]); s.tag(1, into: "api", alias: nil)
  s.tag(1, into: "Other", alias: nil); #expect(s.group(of: 1) == nil)
  #expect(s.tag(1, into: "   ", alias: nil) == false); #expect(s.groupNames == ["api"])
}
@Test func retagMovesToEndOfNewGroupOnly() {
  var s = GroupStore(groupNames: ["a", "b"])
  s.tag(1, into: "a", alias: nil); s.tag(2, into: "b", alias: nil); s.tag(1, into: "b", alias: "x")
  #expect(s.columns(for: [inst(1, "A"), inst(2, "B")]).map { $0.items.map(\.pid) } == [[2, 1]])
  #expect(s.alias(of: 1) == "x")
}
@Test func moveAdjacentIncludingHiddenGroupsAndOther() {
  var s = GroupStore(groupNames: ["a", "b", "c"]); s.tag(1, into: "a", alias: nil)
  s.moveToAdjacentGroup(1, delta: 1); #expect(s.group(of: 1) == "b")   // b was empty/hidden
  s.moveToAdjacentGroup(1, delta: 1); s.moveToAdjacentGroup(1, delta: 1); #expect(s.group(of: 1) == nil) // past c → other
  s.moveToAdjacentGroup(1, delta: 1); #expect(s.group(of: 1) == nil) // other is the end
  s.moveToAdjacentGroup(1, delta: -1); #expect(s.group(of: 1) == "c")
  s.tag(1, into: "a", alias: nil); s.moveToAdjacentGroup(1, delta: -1); #expect(s.group(of: 1) == "a")
}
@Test func reorderWithinGroupClampsAndIgnoresOther() {
  var s = GroupStore(groupNames: ["a"]); for p in [1, 2, 3] as [Int32] { s.tag(p, into: "a", alias: nil) }
  s.reorder(1, delta: 1); s.reorder(3, delta: 5)
  #expect(s.columns(for: [1, 2, 3].map { inst($0, "X\($0)") })[0].items.map(\.pid) == [2, 1, 3])
  s.reorder(9, delta: 1) // untagged: no-op, no crash
}
@Test func pruneDropsDeadPIDsAndAliases() {
  var s = GroupStore(groupNames: ["a"]); s.tag(1, into: "a", alias: "z"); s.prune(keeping: [])
  #expect(s.group(of: 1) == nil); #expect(s.alias(of: 1) == nil); #expect(s.groupNames == ["a"])
}
@Test func setGroupNamesRemovingGroupSendsMembersToOther() {
  var s = GroupStore(groupNames: ["a", "b"]); s.tag(1, into: "a", alias: nil); s.setGroupNames(["b"])
  #expect(s.group(of: 1) == nil)
}
@Test func subtitlesForDuplicateApps() {
  var s = GroupStore(groupNames: []); s.tag(3, into: "w", alias: "staging")
  let cols = s.columns(for: [
    inst(1, "Chrome", launched: 1), inst(2, "Chrome", launched: 2, title: "Inbox"),
    inst(3, "Chrome", launched: 3), inst(4, "Slack", title: "general")])
  let other = cols.first { $0.isOther }!.items
  #expect(other.map(\.subtitle) == ["#1", "Inbox", nil])  // pid 1, 2, 4: single-instance Slack gets no subtitle
  #expect(cols[0].items[0].subtitle == "staging"); #expect(cols[0].items[0].alias == "staging")
}
@Test func retagIntoSameGroupKeepsPositionAndUpdatesAlias() {
  var s = GroupStore(groupNames: ["a"])
  for p in [1, 2, 3] as [Int32] { s.tag(p, into: "a", alias: nil) }
  #expect(s.tag(1, into: "A", alias: "main") == false)
  #expect(s.columns(for: [1, 2, 3].map { inst($0, "X\($0)") })[0].items.map(\.pid) == [1, 2, 3])
  #expect(s.alias(of: 1) == "main"); #expect(s.group(of: 1) == "a")
  s.tag(1, into: "a", alias: "  "); #expect(s.alias(of: 1) == nil)
  #expect(s.columns(for: [1, 2, 3].map { inst($0, "X\($0)") })[0].items.map(\.pid) == [1, 2, 3])
}
