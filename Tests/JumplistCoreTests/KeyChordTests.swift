import Testing
@testable import JumplistCore

@Test func altTab() throws { #expect(try parseKeyChord("alt-tab") == KeyChord(keyCode: 48, modifiers: [.alt])) }
@Test func shiftedPunctuationAddsShift() throws {
  #expect(try parseKeyChord("alt-}") == KeyChord(keyCode: 30, modifiers: [.alt, .shift]))
  #expect(try parseKeyChord("alt-{") == KeyChord(keyCode: 33, modifiers: [.alt, .shift]))
}
@Test func backtickAndBrackets() throws {
  #expect(try parseKeyChord("alt-`") == KeyChord(keyCode: 50, modifiers: [.alt]))
  #expect(try parseKeyChord("alt-]") == KeyChord(keyCode: 30, modifiers: [.alt]))
}
@Test func multipleModifiersAnyOrder() throws {
  #expect(try parseKeyChord("shift-cmd-k") == KeyChord(keyCode: 40, modifiers: [.cmd, .shift]))
}
@Test func minusKeyParses() throws {
  #expect(try parseKeyChord("alt--") == KeyChord(keyCode: 27, modifiers: [.alt]))
}
@Test func errors() {
  #expect(throws: KeyChordError.unknownKey("foo")) { try parseKeyChord("alt-foo") }
  #expect(throws: KeyChordError.unknownModifier("hyper")) { try parseKeyChord("hyper-k") }
  #expect(throws: KeyChordError.empty) { try parseKeyChord("") }
}
