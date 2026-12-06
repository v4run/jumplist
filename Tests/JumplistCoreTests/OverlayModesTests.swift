import Testing
@testable import JumplistCore

private func it(_ pid: Int32, _ title: String, _ sub: String? = nil, alias: String? = nil) -> Item {
    Item(key: k(pid), title: title, subtitle: sub, alias: alias)
}

private let cols: [Column] = [
    Column(name: "a", isOther: false, items: [it(1, "Ghostty"), it(2, "Chrome", "api")]),
    Column(name: "b", isOther: false, items: [it(4, "Chrome", "staging", alias: "staging")]),
    Column(name: "other", isOther: true, items: [it(5, "Slack"), it(6, "Mail")]),
]

@Test func filterAcrossAllGroupsKeepsStableOrderAndSelectsBest() {
    var s = OverlayState(columns: cols, groupNames: ["a", "b"], selecting: k(5))
    _ = s.handle(.char("/")); for c in "chr" { _ = s.handle(.char(c)) }
    #expect(s.mode == .filter(query: "chr"))
    #expect(s.visibleColumns.map(\.name) == ["a", "b"])
    #expect(s.visibleColumns.flatMap { $0.items.map(\.key) } == [k(2), k(4)])
    _ = s.handle(.ctrlN); #expect(s.selectedKey == k(4))
    _ = s.handle(.ctrlP); #expect(s.selectedKey == k(2))
    #expect(s.handle(.enter) == .switchTo(k(2)))
}

@Test func filterMatchesSubtitleAndGroupName() {
    var s = OverlayState(columns: cols, groupNames: ["a", "b"], selecting: k(1))
    _ = s.handle(.char("/")); for c in "staging" { _ = s.handle(.char(c)) }
    #expect(s.selectedKey == k(4))
    for _ in 0..<7 { _ = s.handle(.backspace) }
    _ = s.handle(.char("o")); _ = s.handle(.char("t")); _ = s.handle(.char("h"))
    #expect(s.visibleColumns.map(\.name) == ["other"])
}

@Test func filterEscapeAndBackspaceOnEmptyReturnToNormal() {
    var s = OverlayState(columns: cols, groupNames: [], selecting: k(1))
    _ = s.handle(.char("/")); #expect(s.handle(.escape) == nil); #expect(s.mode == .normal)
    _ = s.handle(.char("/")); _ = s.handle(.backspace)
    #expect(s.mode == .normal); #expect(s.visibleColumns == cols)
}

@Test func filterNoMatchesEnterDoesNothing() {
    var s = OverlayState(columns: cols, groupNames: [], selecting: k(1))
    _ = s.handle(.char("/")); for c in "zzz" { _ = s.handle(.char(c)) }
    #expect(s.selectedKey == nil); #expect(s.handle(.enter) == nil)
}

@Test func tagExistingViaCompletion() {
    var s = OverlayState(columns: cols, groupNames: ["api", "web"], selecting: k(5))
    _ = s.handle(.char("t")); _ = s.handle(.char("w"))
    #expect(s.handle(.enter) == .tag(k(5), group: "web", alias: nil)); #expect(s.mode == .normal)
}

@Test func tagCreateOptionAndAlias() {
    var s = OverlayState(columns: cols, groupNames: ["api"], selecting: k(5))
    _ = s.handle(.char("t")); _ = s.handle(.char("a")); _ = s.handle(.char("p"))
    guard case .tag(let p) = s.mode else { Issue.record("not tag mode"); return }
    #expect(tagOptions(for: p, groupNames: ["api"]) == [.existing("api"), .create("ap")])
    _ = s.handle(.down); _ = s.handle(.tab); for c in "x" { _ = s.handle(.char(c)) }
    #expect(s.handle(.enter) == .tag(k(5), group: "ap", alias: "x"))
}

@Test func tagPrefillsExistingAliasAndRejectsReserved() {
    var s = OverlayState(columns: cols, groupNames: ["a", "b"], selecting: k(4))
    _ = s.handle(.char("t")); guard case .tag(let p) = s.mode else { Issue.record("not tag mode"); return }
    #expect(p.aliasInput == "staging"); #expect(p.groupInput == "b")
    _ = s.handle(.backspace)  // clear the prefilled current group
    for c in "other" { _ = s.handle(.char(c)) }
    guard case .tag(let p2) = s.mode else { Issue.record("not tag mode"); return }
    #expect(!tagOptions(for: p2, groupNames: ["a", "b"]).contains(.create("other")))
}

@Test func tagEscapeCancels() {
    var s = OverlayState(columns: cols, groupNames: [], selecting: k(1))
    _ = s.handle(.char("t")); #expect(s.handle(.escape) == nil); #expect(s.mode == .normal)
}

@Test func refreshAfterSelectedQuits() {
    var s = OverlayState(columns: cols, groupNames: [], selecting: k(2))
    s.refresh(columns: [col("a", [k(1)]), col("b", [k(4)]), col("other", [k(5), k(6)], other: true)], groupNames: [])
    #expect(s.selectedKey == k(1))
    s.refresh(columns: [col("b", [k(4)]), col("other", [k(5), k(6)], other: true)], groupNames: [])
    #expect(s.selectedKey == k(4))
}

@Test func privateUseKeysAreNotTypable() {
    #expect(overlayKey(keyCode: 122, characters: "\u{F704}", control: false) == nil)
    #expect(overlayKey(keyCode: 126, characters: "\u{F700}", control: false) == .up)
}

@Test func tagPromptPrefillsCurrentGroupAndOtherStartsEmpty() {
    var s = OverlayState(columns: cols, groupNames: ["a", "b"], selecting: k(2))
    _ = s.handle(.char("t")); guard case .tag(let p) = s.mode else { Issue.record("not tag mode"); return }
    #expect(p.groupInput == "a")
    var o = OverlayState(columns: cols, groupNames: ["a", "b"], selecting: k(6))
    _ = o.handle(.char("t")); guard case .tag(let q) = o.mode else { Issue.record("not tag mode"); return }
    #expect(q.groupInput == "")
}

@Test func editingOnlyTheAliasKeepsTheGroup() {
    var s = OverlayState(columns: cols, groupNames: ["a", "b"], selecting: k(4))
    _ = s.handle(.char("t")); _ = s.handle(.tab)
    for _ in 0..<7 { _ = s.handle(.backspace) }
    for c in "prod" { _ = s.handle(.char(c)) }
    #expect(s.handle(.enter) == .tag(k(4), group: "b", alias: "prod"))
}

@Test func exactGroupMatchIsOfferedFirst() {
    let cs = [Column(name: "api", isOther: false, items: [it(1, "Ghostty")])]
    var s = OverlayState(columns: cs, groupNames: ["api-v2", "api"], selecting: k(1))
    _ = s.handle(.char("t")); _ = s.handle(.tab)
    #expect(s.handle(.enter) == .tag(k(1), group: "api", alias: nil))
}

@Test func ctrlWDeletesWordAndCtrlUClearsInFilter() {
    var s = OverlayState(columns: cols, groupNames: [], selecting: k(1))
    _ = s.handle(.char("/")); for c in "chrome  sta" { _ = s.handle(.char(c)) }
    _ = s.handle(.ctrlW); #expect(s.mode == .filter(query: "chrome  "))
    _ = s.handle(.ctrlW); #expect(s.mode == .filter(query: ""))
    _ = s.handle(.ctrlW); #expect(s.mode == .filter(query: ""))  // stays in filter
    for c in "ab cd" { _ = s.handle(.char(c)) }
    _ = s.handle(.ctrlU); #expect(s.mode == .filter(query: ""))
}

@Test func ctrlWAndCtrlUEditTheActiveTagField() {
    var s = OverlayState(columns: cols, groupNames: ["a", "b"], selecting: k(4))
    _ = s.handle(.char("t")); _ = s.handle(.right)  // group "b" (deselected), alias "staging"
    for c in " two" { _ = s.handle(.char(c)) }
    _ = s.handle(.ctrlW)
    guard case .tag(let p) = s.mode else { Issue.record("not tag mode"); return }
    #expect(p.groupInput == "b "); #expect(p.aliasInput == "staging")
    _ = s.handle(.tab); _ = s.handle(.ctrlU)
    guard case .tag(let p2) = s.mode else { Issue.record("not tag mode"); return }
    #expect(p2.aliasInput == ""); #expect(p2.groupInput == "b ")
}

@Test func emptyGroupNameUntagsKeepingTheAlias() {
    var s = OverlayState(columns: cols, groupNames: ["a", "b"], selecting: k(4))
    _ = s.handle(.char("t")); _ = s.handle(.ctrlU)
    guard case .tag(let p) = s.mode else { Issue.record("not tag mode"); return }
    #expect(tagOptions(for: p, groupNames: ["a", "b"]).first == .untag)
    #expect(s.handle(.enter) == .tag(k(4), group: "other", alias: "staging")); #expect(s.mode == .normal)
}

@Test func emptyGroupNameCanStillPickAGroupFromTheList() {
    var s = OverlayState(columns: cols, groupNames: ["a", "b"], selecting: k(1))
    _ = s.handle(.char("t")); _ = s.handle(.ctrlU); _ = s.handle(.ctrlN)
    #expect(s.handle(.enter) == .tag(k(1), group: "a", alias: nil))
}

@Test func typingOtherOffersUntagFirst() {
    let p = TagPrompt(key: k(1), groupInput: "Other", aliasInput: "", editingAlias: false, highlighted: 0)
    #expect(tagOptions(for: p, groupNames: ["a"]).first == .untag)
}

@Test func shiftEnterSwitchesAndReopensInNormalAndFilter() {
    var s = OverlayState(columns: cols, groupNames: [], selecting: k(5))
    #expect(s.handle(.shiftEnter) == .switchTo(k(5), reopen: true))
    #expect(s.handle(.enter) == .switchTo(k(5), reopen: false))
    _ = s.handle(.char("/")); for c in "sla" { _ = s.handle(.char(c)) }
    #expect(s.handle(.shiftEnter) == .switchTo(k(5), reopen: true)); #expect(s.mode == .normal)
}
