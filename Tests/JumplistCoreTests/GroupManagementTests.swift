import Testing
@testable import JumplistCore

// MARK: Persistent groups and stable numbers

@Test func emptyGroupsHiddenButKeptAndNumbered() {
  var s = GroupStore(groupNames: ["a", "b", "c"])
  s.tag(k(1), into: "c", alias: nil)
  let cols = s.columns(for: [inst(1, "A"), inst(2, "B")])
  #expect(cols.map(\.name) == ["c", "other"])
  #expect(cols[0].number == 3)
  #expect(cols[1].number == nil)
  #expect(s.groupNames == ["a", "b", "c"])
}

@Test func gNTargetsConfiguredGroup() {
  var store = GroupStore(groupNames: ["a", "b", "c"])
  store.tag(k(1), into: "c", alias: nil)
  let cols = store.columns(for: [inst(1, "A"), inst(2, "B")])
  var s = OverlayState(columns: cols, groupNames: store.groupNames, selecting: k(2))
  _ = s.handle(.char("g")); _ = s.handle(.char("3")); #expect(s.selectedKey == k(1))
  _ = s.handle(.char("j"))
  _ = s.handle(.char("g")); _ = s.handle(.char("o")); #expect(s.selectedKey == k(2))
  _ = s.handle(.char("g")); _ = s.handle(.char("1")); #expect(s.selectedKey == k(2))  // a is hidden
}

// MARK: GroupStore management

@Test func renameKeepsMembersAliasAndPosition() {
  var s = GroupStore(groupNames: ["a", "api", "c"])
  s.tag(k(1), into: "api", alias: "srv"); s.tag(k(2), into: "api", alias: nil)
  #expect(s.renameGroup("api", to: "  web ") == true)
  #expect(s.groupNames == ["a", "web", "c"])
  #expect(s.group(of: k(1)) == "web"); #expect(s.group(of: k(2)) == "web")
  #expect(s.alias(of: k(1)) == "srv")
  #expect(s.columns(for: [inst(1, "A"), inst(2, "B")])[0].items.map(\.key) == [k(1), k(2)])
}

@Test func renameRejectsOtherEmptyAndCollision() {
  var s = GroupStore(groupNames: ["a", "b"])
  s.tag(k(1), into: "a", alias: nil)
  #expect(s.renameGroup("a", to: "  ") == false)
  #expect(s.renameGroup("a", to: "Other") == false)
  #expect(s.renameGroup("a", to: "B") == false)
  #expect(s.renameGroup("zzz", to: "c") == false)
  #expect(s.groupNames == ["a", "b"]); #expect(s.group(of: k(1)) == "a")
}

@Test func renameCaseOnlyAllowed() {
  var s = GroupStore(groupNames: ["api", "b"])
  s.tag(k(1), into: "api", alias: nil)
  #expect(s.renameGroup("api", to: "API") == true)
  #expect(s.groupNames == ["API", "b"]); #expect(s.group(of: k(1)) == "API")
}

@Test func shiftGroupReordersAndClamps() {
  var s = GroupStore(groupNames: ["a", "b", "c"])
  s.moveGroupName("c", by: -1); #expect(s.groupNames == ["a", "c", "b"])
  s.moveGroupName("c", by: -5); #expect(s.groupNames == ["c", "a", "b"])
  s.moveGroupName("c", by: 9); #expect(s.groupNames == ["a", "b", "c"])
  s.moveGroupName("c", by: 1); #expect(s.groupNames == ["a", "b", "c"])
  s.moveGroupName("nope", by: 1); #expect(s.groupNames == ["a", "b", "c"])
}

@Test func deleteGroupSendsMembersToOtherKeepingAliases() {
  var s = GroupStore(groupNames: ["a", "b"])
  s.tag(k(1), into: "a", alias: "x"); s.tag(k(2), into: "b", alias: "y")
  s.deleteGroup("A")
  #expect(s.groupNames == ["b"])
  #expect(s.group(of: k(1)) == nil); #expect(s.alias(of: k(1)) == "x")
  #expect(s.alias(of: k(2)) == "y")
  let cols = s.columns(for: [inst(1, "A"), inst(2, "B")])
  #expect(cols.map(\.name) == ["b", "other"]); #expect(cols[0].number == 1)
}

@Test func shiftGroupSkipsHiddenGroups() {
  var s = GroupStore(groupNames: ["a", "b", "c"])  // b is empty, so hidden
  s.moveGroupName("a", by: 1, visible: ["a", "c"]); #expect(s.groupNames == ["b", "c", "a"])
  s.moveGroupName("a", by: 1, visible: ["a", "c"]); #expect(s.groupNames == ["b", "c", "a"])  // last
  s.moveGroupName("a", by: -1, visible: ["a", "c"]); #expect(s.groupNames == ["b", "a", "c"])
  var h = GroupStore(groupNames: ["x", "a", "h1", "h2", "c"])  // h1, h2, x hidden
  h.moveGroupName("a", by: 1, visible: ["a", "c"]); #expect(h.groupNames == ["x", "h1", "h2", "c", "a"])
  h.moveGroupName("a", by: -1, visible: ["a", "c"]); #expect(h.groupNames == ["x", "h1", "h2", "a", "c"])
  h.moveGroupName("a", by: -1, visible: ["a", "c"]); #expect(h.groupNames == ["x", "h1", "h2", "a", "c"])  // first
}

// MARK: Overlay keys

private let mcols = [col("api", [k(1), k(2)], number: 1), col("web", [k(3)], number: 2),
                     col("other", [k(5)], other: true)]

@Test func renamePromptReplacesSelectedPrefill() {
  var s = OverlayState(columns: mcols, groupNames: ["api", "web"], selecting: k(1))
  _ = s.handle(.char("R"))
  #expect(s.mode == .rename(RenamePrompt(group: "api", input: "api", selected: true)))
  _ = s.handle(.char("w"))
  #expect(s.mode == .rename(RenamePrompt(group: "api", input: "w", selected: false)))
  #expect(s.handle(.enter) == .renameGroup(from: "api", to: "w"))
  #expect(s.mode == .normal)
}

@Test func renamePromptEditingAndCancel() {
  var s = OverlayState(columns: mcols, groupNames: ["api", "web"], selecting: k(1))
  _ = s.handle(.char("R")); _ = s.handle(.backspace)
  #expect(s.mode == .rename(RenamePrompt(group: "api", input: "", selected: false)))
  #expect(s.handle(.enter) == nil)  // empty: rejected, stays open
  for c in "api" { _ = s.handle(.char(c)) }
  #expect(s.handle(.enter) == nil); #expect(s.mode == .normal)  // unchanged
  _ = s.handle(.char("R")); _ = s.handle(.ctrlU)
  #expect(s.mode == .rename(RenamePrompt(group: "api", input: "", selected: false)))
  #expect(s.handle(.escape) == nil); #expect(s.mode == .normal)
  // R on "other" does nothing.
  var o = OverlayState(columns: mcols, groupNames: ["api", "web"], selecting: k(5))
  _ = o.handle(.char("R")); #expect(o.mode == .normal)
}

@Test func tagPromptCtrlDDeletesHighlightedGroup() {
  var s = OverlayState(columns: mcols, groupNames: ["api", "web"], selecting: k(5))
  _ = s.handle(.char("t")); _ = s.handle(.ctrlN)  // untag, [api], web
  #expect(s.handle(.ctrlD) == .deleteGroup("api"))
  guard case .tag = s.mode else { Issue.record("left tag mode"); return }
  _ = s.handle(.ctrlP)
  #expect(s.handle(.ctrlD) == nil)  // .untag is not a group
  #expect(overlayKey(keyCode: 2, characters: "d", control: true) == .ctrlD)
}

@Test func ctrlDOnOwnGroupThenEnterDoesNotRecreateIt() {
  var s = OverlayState(columns: mcols, groupNames: ["api", "web"], selecting: k(1))
  _ = s.handle(.char("t"))
  #expect(s.handle(.ctrlD) == .deleteGroup("api"))
  guard case .tag(let p) = s.mode else { Issue.record("left tag mode"); return }
  #expect(p.groupInput == ""); #expect(p.groupSelected == false); #expect(p.highlighted == 0)
  #expect(s.handle(.enter) == .tag(k(1), group: "other", alias: nil))
}

@Test func ctrlDClampsHighlightToRemainingOptions() {
  var s = OverlayState(columns: mcols, groupNames: ["api", "web"], selecting: k(5))
  _ = s.handle(.char("t")); _ = s.handle(.ctrlN); _ = s.handle(.ctrlN)  // untag, api, [web]
  #expect(s.handle(.ctrlD) == .deleteGroup("web"))
  guard case .tag(let p) = s.mode else { Issue.record("left tag mode"); return }
  #expect(p.highlighted == 1)
}

@Test func shiftAndDeleteKeysEmitEffects() {
  var s = OverlayState(columns: mcols, groupNames: ["api", "web"], selecting: k(3))
  #expect(s.handle(.char("<")) == .shiftGroup("web", delta: -1))
  #expect(s.handle(.char(">")) == .shiftGroup("web", delta: 1))
  #expect(s.handle(.char("D")) == .deleteGroup("web"))
  #expect(s.handle(.char("u")) == .undo)
  var o = OverlayState(columns: mcols, groupNames: ["api", "web"], selecting: k(5))
  #expect(o.handle(.char("D")) == nil)
  #expect(o.handle(.char("<")) == nil)
}

@Test func shiftCursorFollowsColumn() {
  var s = OverlayState(columns: mcols, groupNames: ["api", "web"], selecting: k(3))
  _ = s.handle(.char("<"))
  s.refresh(columns: [col("web", [k(3)], number: 1), col("api", [k(1), k(2)], number: 2),
                      col("other", [k(5)], other: true)], groupNames: ["web", "api"])
  #expect(s.col == 0); #expect(s.selectedKey == k(3))
}

// MARK: Undo

@Test func undoStackPushPopAndCap() {
  var u = UndoStack<Int>()
  #expect(u.pop() == nil)
  u.push(1); u.push(2)
  #expect(u.pop() == 2); #expect(u.pop() == 1); #expect(u.pop() == nil)
  for i in 0..<60 { u.push(i) }
  var popped: [Int] = []
  while let x = u.pop() { popped.append(x) }
  #expect(popped.count == 50); #expect(popped.first == 59); #expect(popped.last == 10)
}

@Test func historyRenameMovesLastUsed() {
  var h = History(); h.recordActivation(k(1), group: "api")
  h.renameGroup(from: "api", to: "web")
  #expect(h.lastUsedInGroup["web"] == k(1)); #expect(h.lastUsedInGroup["api"] == nil)
}
