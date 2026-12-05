import Testing
@testable import JumplistCore

@Test func defaultTextParsesToDefaults() {
  let r = parseConfig(defaultConfigText())
  #expect(r.config == .defaults); #expect(r.warnings.isEmpty)
}
@Test func parsesGroupsAndOverrides() {
  let r = parseConfig("groups = [\"api\", \"web\"] # mine\n[keys]\nlast = \"cmd-`\"\n")
  #expect(r.config.groups == ["api", "web"])
  #expect(r.config.keys[.last] == KeyChord(keyCode: 50, modifiers: [.cmd]))
  #expect(r.config.keys[.overlay] == Config.defaults.keys[.overlay])
}
@Test func malformedLinesWarnAndKeepDefaults() {
  let r = parseConfig("groups = nope\n[keys]\noverlay = \"alt-foo\"\nbogus = \"alt-k\"\n")
  #expect(r.config == .defaults); #expect(r.warnings.count == 3)
}
@Test func duplicateAndReservedGroupsDropped() {
  let r = parseConfig("groups = [\"api\", \"API\", \"other\", \"\", \"web\"]")
  #expect(r.config.groups == ["api", "web"]); #expect(r.warnings.count == 3)
}
@Test func emptyTextIsDefaults() { #expect(parseConfig("").config == .defaults) }
@Test func updatingGroupsPreservesOtherLines() {
  let text = "# hi\ngroups = [\"a\"]  # keep\n\n[keys]\nlast = \"alt-`\"\n"
  let out = updatingGroups(in: text, to: ["a", "b c"])
  #expect(out == "# hi\ngroups = [\"a\", \"b c\"]  # keep\n\n[keys]\nlast = \"alt-`\"\n")
}
@Test func updatingGroupsInsertsLineWhenMissing() {
  let out = updatingGroups(in: "[keys]\n", to: ["x"]) ?? ""
  #expect(parseConfig(out).config.groups == ["x"]); #expect(out.hasSuffix("[keys]\n"))
}
@Test func updatingGroupsEscapesQuotes() {
  let out = updatingGroups(in: "", to: ["a\"b\\c"]) ?? ""
  #expect(parseConfig(out).config.groups == ["a\"b\\c"])
}
@Test func multiLineGroupsArrayParses() {
  let text = "groups = [\n  \"api\",  # backend\n  \"web # site\",\n  'ops',\n] # end\n[keys]\nlast = \"cmd-`\"\n"
  let r = parseConfig(text)
  #expect(r.config.groups == ["api", "web # site", "ops"]); #expect(r.warnings.isEmpty)
  #expect(r.config.keys[.last] == KeyChord(keyCode: 50, modifiers: [.cmd]))
}
@Test func unterminatedGroupsArrayWarnsAndKeepsKeys() {
  let r = parseConfig("groups = [\n  \"api\",\n[keys]\nlast = \"cmd-`\"\n")
  #expect(r.config.groups == []); #expect(!r.warnings.isEmpty)
  #expect(r.config.keys[.last] == KeyChord(keyCode: 50, modifiers: [.cmd]))
}
@Test func singleQuotedLiteralStrings() {
  let r = parseConfig("groups = ['a', 'b\\c', \"d\"]\n[keys]\noverlay = 'cmd-tab'\n")
  #expect(r.config.groups == ["a", "b\\c", "d"]); #expect(r.warnings.isEmpty)
  #expect(r.config.keys[.overlay] == KeyChord(keyCode: 48, modifiers: [.cmd]))
}
@Test func updatingGroupsRewritesMultiLineArrayInPlace() {
  let text = "# top\ngroups = [\n  \"a\", # first\n  'b',\n]  # end\n\n[keys]\nlast = \"alt-`\"\n"
  let out = updatingGroups(in: text, to: ["a", "b", "c"])
  #expect(out == "# top\ngroups = [\"a\", \"b\", \"c\"]  # end\n\n[keys]\nlast = \"alt-`\"\n")
}
@Test func updatingGroupsRefusesUnsafeRewrite() {
  #expect(updatingGroups(in: "groups = [\n  \"a\",\n[keys]\n", to: ["a", "b"]) == nil)
  #expect(updatingGroups(in: "groups = nope\n[keys]\n", to: ["a"]) == nil)
  #expect(updatingGroups(in: "groups = [\"a\"] trailing\n", to: ["a"]) == nil)
}

@Test func updatingGroupsToEmptyWritesEmptyArray() {
  let out = updatingGroups(in: "groups = [\"a\", \"b\"]\n\n[keys]\nlast = \"alt-`\"\n", to: [])
  #expect(out == "groups = []\n\n[keys]\nlast = \"alt-`\"\n")
  #expect(parseConfig(out ?? "").config.groups == [])
}

// MARK: - [ui]
@Test func uiDefaultsWhenMissing() {
  #expect(Config.defaults.ui == .defaults)
  #expect(parseConfig("[keys]\n").config.ui == .defaults)
}
@Test func uiParsesValues() {
  let r = parseConfig("[ui]\nswitch_popup = false\nkey_hints = false  # off\noverlay_screen = \"mouse\"\n")
  #expect(r.warnings.isEmpty)
  #expect(r.config.ui == UISettings(switchPopup: false, keyHints: false, overlayScreen: .mouse))
}
@Test func uiBadValueWarnsAndDefaults() {
  let r = parseConfig("[ui]\nswitch_popup = maybe\noverlay_screen = \"moon\"\nbogus = true\nkey_hints = \"true\"\n")
  #expect(r.config.ui == .defaults); #expect(r.warnings.count == 4)
  #expect(r.warnings.allSatisfy { $0.hasPrefix("line ") })
}

// MARK: - updatingSetting
@Test func updatingSettingReplacesKeepingComment() {
  let out = updatingSetting(in: "[keys]\noverlay = \"alt-tab\"  # mine\n", section: "keys", key: "overlay", value: "\"cmd-j\"")
  #expect(out == "[keys]\noverlay = \"cmd-j\"  # mine\n")
}
@Test func updatingSettingAddsKeyToExistingSection() {
  let text = "[ui]\nkey_hints = true\n\n[keys]\nlast = \"alt-`\"\n"
  #expect(updatingSetting(in: text, section: "ui", key: "switch_popup", value: "false")
    == "[ui]\nkey_hints = true\nswitch_popup = false\n\n[keys]\nlast = \"alt-`\"\n")
}
@Test func updatingSettingAppendsMissingSection() {
  #expect(updatingSetting(in: "groups = []", section: "ui", key: "key_hints", value: "false")
    == "groups = []\n\n[ui]\nkey_hints = false\n")
}
@Test func updatingSettingLeavesOtherLinesByteIdentical() {
  let text = """
  # Jumplist configuration
  groups = [
    "api",   # first
    "web",
  ]  # end

  [keys]
  overlay       = "alt-tab"
  next_in_group = 'alt-]'   # single quoted
  last          = "alt-`"

  [ui]
  # hints
  switch_popup = true
  overlay_screen = "focused"  # where

  """
  let out = updatingSetting(in: text, section: "ui", key: "overlay_screen", value: "\"mouse\"")
  #expect(out == text.replacingOccurrences(of: "\"focused\"", with: "\"mouse\""))
  let out2 = updatingSetting(in: text, section: "keys", key: "next_in_group", value: "\"cmd-j\"")
  #expect(out2 == text.replacingOccurrences(of: "'alt-]'", with: "\"cmd-j\""))
  // Adding a key lands after the last non-blank line of [keys], before the blank separator.
  let out3 = updatingSetting(in: text, section: "keys", key: "prev_group", value: "\"alt-{\"")
  #expect(out3 == text.replacingOccurrences(of: "last          = \"alt-`\"\n", with: "last          = \"alt-`\"\nprev_group = \"alt-{\"\n"))
  // Same-named key in another section is untouched.
  let t4 = "[a]\nx = 1\n[b]\nx = 2\n"
  #expect(updatingSetting(in: t4, section: "b", key: "x", value: "9") == "[a]\nx = 1\n[b]\nx = 9\n")
}

@Test func chordsWithQuoteOrBackslashRoundTripThroughUpdatingSetting() throws {
  #expect(tomlStringValue("alt-tab") == "\"alt-tab\"")
  #expect(tomlStringValue("alt-\"") == "'alt-\"'")
  #expect(tomlStringValue("alt-\\") == "'alt-\\'")
  for (text, action) in [("alt-\"", HotkeyAction.last), ("alt-\\", .overlay), ("alt-'", .nextGroup)] {
    let chord = try parseKeyChord(text)
    let formatted = try #require(formatKeyChord(chord))
    let out = updatingSetting(in: defaultConfigText(), section: "keys", key: action.rawValue, value: tomlStringValue(formatted))
    let r = parseConfig(out)
    #expect(r.warnings.isEmpty)
    #expect(r.config.keys[action] == chord)
  }
}

// MARK: - final review fixes
@Test func duplicateKeyWriteLandsOnEffectiveLine() {
  let text = "[ui]\nkey_hints = true\nkey_hints = false\n"
  let out = updatingSetting(in: text, section: "ui", key: "key_hints", value: "true")
  #expect(out == "[ui]\nkey_hints = true\nkey_hints = true\n")
  #expect(parseConfig(out).config.ui.keyHints == true)
}
@Test func duplicateKeyWarns() {
  let r = parseConfig("[ui]\nkey_hints = true\nkey_hints = false\n")
  #expect(r.warnings.contains("line 3: duplicate key key_hints"))
  #expect(parseConfig("[ui]\nkey_hints = true\n[keys]\nlast = \"alt-`\"\n").warnings.isEmpty)
}
@Test func appendSkipsOrphanCommentAboveNextHeader() {
  let out = updatingSetting(in: "[keys]\nx = 1\n\n# UI\n[ui]\n", section: "keys", key: "y", value: "2")
  #expect(out == "[keys]\nx = 1\ny = 2\n\n# UI\n[ui]\n")
}
@Test func appendKeepsCommentsInsideSectionBody() {
  let out = updatingSetting(in: "[keys]\nx = 1\n# note\ny = 2\n", section: "keys", key: "z", value: "3")
  #expect(out == "[keys]\nx = 1\n# note\ny = 2\nz = 3\n")
}
@Test func reservedMacShortcutsRejected() {
  let x = KeyChord(keyCode: 7, modifiers: [.cmd])
  #expect(chordProblem(x, for: .overlay, in: [:]) == "Reserved by macOS (\(displayString(x)))")
  #expect(chordProblem(KeyChord(keyCode: 6, modifiers: [.cmd, .shift]), for: .overlay, in: [:])?.hasPrefix("Reserved by macOS") == true)
  #expect(chordProblem(KeyChord(keyCode: 48, modifiers: [.cmd]), for: .overlay, in: [:])?.hasPrefix("Reserved") == true)
  #expect(chordProblem(KeyChord(keyCode: 43, modifiers: [.cmd]), for: .overlay, in: [:])?.hasPrefix("Reserved") == true)
  #expect(chordProblem(KeyChord(keyCode: 7, modifiers: [.cmd, .alt]), for: .overlay, in: [:]) == nil)
  #expect(chordProblem(KeyChord(keyCode: 38, modifiers: [.cmd]), for: .overlay, in: [:]) == nil)
}

// MARK: - [ui] windowless
@Test func uiWindowlessDefaultsToActivate() {
  #expect(UISettings.defaults.windowless == .activate)
}
@Test func uiWindowlessParsesReopen() {
  let r = parseConfig("[ui]\nwindowless = \"reopen\"\n")
  #expect(r.warnings.isEmpty); #expect(r.config.ui.windowless == .reopen)
}
@Test func uiWindowlessBadValueWarnsAndDefaults() {
  let r = parseConfig("[ui]\nwindowless = \"open\"\n")
  #expect(r.config.ui.windowless == .activate); #expect(r.warnings.count == 1)
}
