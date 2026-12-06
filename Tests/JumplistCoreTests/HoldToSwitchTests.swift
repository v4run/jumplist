import Testing
@testable import JumplistCore

// Release always picks (no arming): ⌘⇥-style.
@Test func tapAndReleaseSwitches() {
  var h = HoldToSwitch(); h.opened(holding: [.alt]); #expect(h.isHolding)
  #expect(h.modifiersChanged(to: [.alt, .shift]) == false)  // still held (⇧ added to step back)
  #expect(h.modifiersChanged(to: []) == true)
  #expect(h.modifiersChanged(to: []) == false); #expect(!h.isHolding)  // once
}
// A quick tap can be released before the opener runs: it must still see a held open.
@Test func openedHeldOutlivesTheRelease() {
  var h = HoldToSwitch(); h.opened(holding: [.alt]); _ = h.modifiersChanged(to: [])
  #expect(!h.isHolding); #expect(h.openedHeld)
  h.reset(); #expect(!h.openedHeld)
  h.opened(holding: []); #expect(!h.openedHeld)
}
@Test func noModifierNeverSwitches() {
  var h = HoldToSwitch(); h.opened(holding: []); #expect(!h.isHolding)
  #expect(h.modifiersChanged(to: []) == false)
}
@Test func resetEndsTheHold() {
  var h = HoldToSwitch(); h.opened(holding: [.cmd]); h.reset(); #expect(h.modifiersChanged(to: []) == false)
}
// Entering a mode keeps the overlay open past the release, even after leaving the mode.
@Test func modesKeepTheOverlayOpen() {
  for key: Character in ["/", "t", "R", "?"] {
    var s = OverlayState(columns: [col("g", [k(1), k(2)])], groupNames: ["g"], selecting: k(1))
    #expect(!s.keepsOpen)
    _ = s.handle(.char("l")); _ = s.handle(.char("x")); #expect(!s.keepsOpen)
    _ = s.handle(.char(key)); #expect(s.keepsOpen)
    _ = s.handle(.escape); #expect(s.keepsOpen)
  }
}
@Test func hudStripWindowsAroundTarget() {
  let c = col("a", (1...12).map { k(Int32($0), UInt32($0)) }, number: 1)
  guard case .strip(let s) = hudMessage(action: .nextInGroup, from: k(10,10), target: k(11,11), columns: [c])
  else { Issue.record("no strip"); return }
  #expect(s.items.count == 9); #expect(s.items[s.selected].key == k(11,11))
  #expect(s.hiddenBefore + s.items.count + s.hiddenAfter == 12); #expect(s.number == 1)
}
