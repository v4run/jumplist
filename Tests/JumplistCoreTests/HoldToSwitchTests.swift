import Testing
@testable import JumplistCore

@Test func tapAndReleaseDoesNotSwitch() {
  var h = HoldToSwitch(); h.opened(holding: [.alt]); #expect(h.modifiersChanged(to: []) == false)
  h.chordPressed(); #expect(h.modifiersChanged(to: []) == false)  // hold already ended
}
@Test func secondPressThenReleaseSwitches() {
  var h = HoldToSwitch(); h.opened(holding: [.alt]); h.chordPressed()
  #expect(h.modifiersChanged(to: [.alt, .shift]) == false)  // still held (⇧ added to step back)
  #expect(h.modifiersChanged(to: []) == true); #expect(h.modifiersChanged(to: []) == false)
}
@Test func otherKeyDisarms() {
  var h = HoldToSwitch(); h.opened(holding: [.alt]); h.chordPressed(); h.otherKey()
  #expect(h.modifiersChanged(to: []) == false)
}
@Test func noModifierNeverArms() {
  var h = HoldToSwitch(); h.opened(holding: []); h.chordPressed(); #expect(h.modifiersChanged(to: []) == false)
}
@Test func hudStripWindowsAroundTarget() {
  let c = col("a", (1...12).map { k(Int32($0), UInt32($0)) }, number: 1)
  guard case .strip(let s) = hudMessage(action: .nextInGroup, from: k(10,10), target: k(11,11), columns: [c])
  else { Issue.record("no strip"); return }
  #expect(s.items.count == 9); #expect(s.items[s.selected].key == k(11,11))
  #expect(s.hiddenBefore + s.items.count + s.hiddenAfter == 12); #expect(s.number == 1)
}
