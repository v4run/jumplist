import Testing
@testable import JumplistCore

private let kcols = [col("api", [k(1), k(2), k(3)], number: 1), col("web", [k(4)], number: 2),
                     col("other", [k(5)], other: true)]

private func tagPrompt(_ s: OverlayState) -> TagPrompt? {
  if case .tag(let p) = s.mode { return p }
  return nil
}

@Test func prefillReplacedByFirstKeystroke() {
  var s = OverlayState(columns: kcols, groupNames: ["api", "web"], selecting: k(1))
  _ = s.handle(.char("t"))
  #expect(tagPrompt(s)?.groupSelected == true)
  for c in "web" { _ = s.handle(.char(c)) }
  #expect(tagPrompt(s)?.groupInput == "web")
}

@Test func prefillBackspaceClearsAll() {
  var s = OverlayState(columns: kcols, groupNames: ["api", "web"], selecting: k(1))
  _ = s.handle(.char("t")); _ = s.handle(.backspace)
  #expect(tagPrompt(s)?.groupInput == ""); #expect(tagPrompt(s)?.groupSelected == false)
  var w = OverlayState(columns: kcols, groupNames: ["api", "web"], selecting: k(1))
  _ = w.handle(.char("t")); _ = w.handle(.ctrlW)
  #expect(tagPrompt(w)?.groupInput == "")
}

@Test func prefillDeselectedByArrowThenAppends() {
  var s = OverlayState(columns: kcols, groupNames: ["api", "web"], selecting: k(1))
  _ = s.handle(.char("t")); _ = s.handle(.right)
  #expect(tagPrompt(s)?.groupSelected == false)
  _ = s.handle(.char("x"))
  #expect(tagPrompt(s)?.groupInput == "apix")
  var o = OverlayState(columns: kcols, groupNames: ["api", "web"], selecting: k(5))
  _ = o.handle(.char("t")); #expect(tagPrompt(o)?.groupSelected == false)
}

@Test func createRankedFirstWhenNoPrefixMatch() {
  let p = TagPrompt(key: k(1), groupInput: "wb", aliasInput: "", editingAlias: false, highlighted: 0)
  #expect(tagOptions(for: p, groupNames: ["webapp"]).first == .create("wb"))
}

@Test func prefixMatchStillFirst() {
  let p = TagPrompt(key: k(1), groupInput: "web", aliasInput: "", editingAlias: false, highlighted: 0)
  #expect(tagOptions(for: p, groupNames: ["webapp"]).first == .existing("webapp"))
}

@Test func shiftEnterUsesLiteral() {
  var s = OverlayState(columns: kcols, groupNames: ["api", "webapp"], selecting: k(5))
  _ = s.handle(.char("t"))
  for c in "web" { _ = s.handle(.char(c)) }
  #expect(s.handle(.shiftEnter) == .tag(k(5), group: "web", alias: nil))
  var e = OverlayState(columns: kcols, groupNames: ["api"], selecting: k(1))
  _ = e.handle(.char("t")); _ = e.handle(.backspace)
  #expect(e.handle(.shiftEnter) == .tag(k(1), group: "other", alias: nil))
}

@Test func ctrlBracketAndCtrlCAreEscape() {
  #expect(overlayKey(keyCode: 33, characters: "[", control: true) == .escape)
  #expect(overlayKey(keyCode: 8, characters: "c", control: true) == .escape)
  #expect(overlayKey(keyCode: 48, characters: "\t", control: false, shift: true) == .backtab)
  #expect(overlayKey(keyCode: 36, characters: "\r", control: false, shift: true) == .shiftEnter)
}

@Test func ctrlJKMove() {
  #expect(overlayKey(keyCode: 38, characters: "j", control: true) == .down)
  #expect(overlayKey(keyCode: 40, characters: "k", control: true) == .up)
}

@Test func tabStepsFlatAndWraps() {
  var s = OverlayState(columns: kcols, groupNames: ["api", "web"], selecting: k(3))
  _ = s.handle(.tab); #expect(s.selectedKey == k(4))
  _ = s.handle(.tab); #expect(s.selectedKey == k(5))
  _ = s.handle(.tab); #expect(s.selectedKey == k(1))
}

@Test func backtabStepsBack() {
  var s = OverlayState(columns: kcols, groupNames: ["api", "web"], selecting: k(1))
  _ = s.handle(.backtab); #expect(s.selectedKey == k(5))
  _ = s.handle(.backtab); #expect(s.selectedKey == k(4))
}

@Test func escClearsPendingCountFirst() {
  var s = OverlayState(columns: kcols, groupNames: ["api", "web"], selecting: k(1))
  _ = s.handle(.char("3"))
  #expect(s.handle(.escape) == nil); #expect(s.pendingCount == nil)
  _ = s.handle(.char("g")); #expect(s.handle(.escape) == nil)
  #expect(s.handle(.escape) == .close)
}

@Test func qCloses() {
  var s = OverlayState(columns: kcols, groupNames: [], selecting: k(1))
  #expect(s.handle(.char("q")) == .close)
}

@Test func countGGoesToRow() {
  var s = OverlayState(columns: kcols, groupNames: [], selecting: k(1))
  _ = s.handle(.char("2")); _ = s.handle(.char("G")); #expect(s.row == 1)
  _ = s.handle(.char("9")); _ = s.handle(.char("G")); #expect(s.row == 2)
  _ = s.handle(.char("G")); #expect(s.row == 2)
}

@Test func countGgGoesToRow() {
  var s = OverlayState(columns: kcols, groupNames: [], selecting: k(3))
  _ = s.handle(.char("2")); _ = s.handle(.char("g")); _ = s.handle(.char("g"))
  #expect(s.row == 1)
  _ = s.handle(.char("g")); _ = s.handle(.char("g")); #expect(s.row == 0)
}

@Test func helpModeToggle() {
  var s = OverlayState(columns: kcols, groupNames: [], selecting: k(1))
  _ = s.handle(.char("?")); #expect(s.mode == .help)
  #expect(s.handle(.char("j")) == nil); #expect(s.mode == .help)
  _ = s.handle(.char("?")); #expect(s.mode == .normal)
  _ = s.handle(.char("?")); _ = s.handle(.escape); #expect(s.mode == .normal)
  _ = s.handle(.char("?")); _ = s.handle(.char("q")); #expect(s.mode == .normal)
}
