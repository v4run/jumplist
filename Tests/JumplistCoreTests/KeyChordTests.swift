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

@Test func formatKeyChordRoundTripsAllDefaults() throws {
  for (_, chord) in Config.defaults.keys {
    let s = try #require(formatKeyChord(chord))
    #expect(try parseKeyChord(s) == chord)
  }
  #expect(formatKeyChord(Config.defaults.keys[.nextGroup]!) == "alt-}")
  #expect(formatKeyChord(KeyChord(keyCode: 0, modifiers: [.shift, .ctrl, .alt, .cmd])) == "cmd-alt-ctrl-shift-a")
  #expect(formatKeyChord(KeyChord(keyCode: 200, modifiers: [.alt])) == nil)
}
/// Shifted punctuation is displayed as the physical key plus ⇧ (`⌥⇧]`), the way macOS menus
/// show key-code bindings; this matches the parser, where `alt-}` is keyCode 30 + [.alt, .shift].
@Test func displayStringSymbols() {
  #expect(displayString(Config.defaults.keys[.overlay]!) == "⌥⇥")
  #expect(displayString(Config.defaults.keys[.nextGroup]!) == "⌥⇧]")
  #expect(displayString(Config.defaults.keys[.last]!) == "⌥`")
  #expect(displayString(KeyChord(keyCode: 38, modifiers: [.cmd, .ctrl, .alt, .shift])) == "⌃⌥⇧⌘J")
  #expect(displayString(KeyChord(keyCode: 49, modifiers: [.cmd])) == "⌘Space")
  #expect(displayString(KeyChord(keyCode: 36, modifiers: [.cmd])) == "⌘⏎")
}
@Test func chordProblemNoModifier() {
  #expect(chordProblem(KeyChord(keyCode: 38, modifiers: [.shift]), for: .last, in: Config.defaults.keys) == "Add ⌘, ⌥ or ⌃")
}
@Test func chordProblemDuplicate() {
  #expect(chordProblem(Config.defaults.keys[.overlay]!, for: .last, in: Config.defaults.keys) == "Already used by Open overlay")
}
@Test func chordProblemOK() {
  let keys = Config.defaults.keys
  #expect(chordProblem(KeyChord(keyCode: 38, modifiers: [.cmd]), for: .last, in: keys) == nil)
  #expect(chordProblem(keys[.last]!, for: .last, in: keys) == nil)  // own current binding is fine
  #expect(HotkeyAction.last.title == "Previous window")
}
