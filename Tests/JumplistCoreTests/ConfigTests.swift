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
  #expect(chordProblem(KeyChord(keyCode: 48, modifiers: [.cmd]), for: .last, in: [:])?.hasPrefix("Reserved") == true)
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

@Test func uiNewKeysDefault() {
  let u = parseConfig("").config.ui
  #expect(u.layout == .columns); #expect(u.jumpLabels); #expect(u.holdToSwitch)
  #expect(parseConfig("").config.groupJump == nil)
}
@Test func uiNewKeysParse() {
  let r = parseConfig("[keys]\ngroup_jump = \"ctrl-alt\"\n[ui]\nlayout = \"strip\"\njump_labels = false\nhold_to_switch = false\n")
  #expect(r.warnings.isEmpty)
  #expect(r.config.ui.layout == .strip); #expect(!r.config.ui.jumpLabels); #expect(!r.config.ui.holdToSwitch)
  #expect(r.config.groupJump == [.ctrl, .alt])
}
@Test func uiNewKeysBadValuesWarn() {
  let r = parseConfig("[keys]\ngroup_jump = \"ctrl-1\"\n[ui]\nlayout = \"grid\"\njump_labels = 1\n")
  #expect(r.warnings.count == 3); #expect(r.config.ui.layout == .columns); #expect(r.config.groupJump == nil)
}
@Test func emptyGroupJumpIsOffWithoutWarning() {
  let r = parseConfig("[keys]\ngroup_jump = \"\"\n"); #expect(r.warnings.isEmpty); #expect(r.config.groupJump == nil)
}
@Test func groupJumpProblems() {
  let keys = Config.defaults.keys
  #expect(groupJumpProblem([.shift], keys: keys) == "Add ⌘, ⌥ or ⌃")
  #expect(groupJumpProblem([.ctrl], keys: keys) == "Clashes with macOS desktop shortcuts (⌃1–9)")
  #expect(groupJumpProblem([.ctrl, .alt], keys: keys) == nil)
}
@Test func groupJumpAlreadyUsed() {
  var keys = Config.defaults.keys
  keys[.last] = KeyChord(keyCode: 20, modifiers: [.cmd])  // cmd-3
  #expect(groupJumpProblem([.cmd], keys: keys) == "Already used by Previous window")
}
@Test func modifiersRoundTrip() throws {
  #expect(formatModifiers(try parseModifiers("alt-ctrl")) == "alt-ctrl")
  #expect(throws: KeyChordError.self) { try parseModifiers("ctrl-a") }
}

@Test func armedGroupJumpSkipsBlockingProblems() {
  let keys = Config.defaults.keys
  #expect(armedGroupJump(nil, keys: keys) == nil)
  #expect(armedGroupJump([.shift], keys: keys) == nil)
  #expect(armedGroupJump([.ctrl], keys: keys) == [.ctrl])  // only a warning
  #expect(armedGroupJump([.ctrl, .alt], keys: keys) == [.ctrl, .alt])
  var clash = keys; clash[.last] = KeyChord(keyCode: digitKeyCodes1to9[1], modifiers: [.alt])
  #expect(armedGroupJump([.alt], keys: clash) == nil)
  clash[.last] = KeyChord(keyCode: digitKeyCodes1to9[0], modifiers: [.ctrl])
  #expect(armedGroupJump([.ctrl], keys: clash) == nil)  // an action clash outranks the warning
}
@Test func lonelyGroupNameAndModeBadgeFlags() {
  #expect(UISettings.defaults.singleGroupName == true); #expect(UISettings.defaults.modeBadge == true)
  let r = parseConfig("[ui]\nsingle_group_name = false\nmode_badge = false\n")
  #expect(r.warnings.isEmpty)
  #expect(r.config.ui.singleGroupName == false); #expect(r.config.ui.modeBadge == false)
  let bad = parseConfig("[ui]\nmode_badge = no\n")
  #expect(bad.warnings == ["line 2: mode_badge must be true or false"]); #expect(bad.config.ui.modeBadge == true)
}

// ⌘⇥ may be the overlay chord: Jumplist then replaces the system switcher.
@Test func commandTabIsAllowedForTheOverlayOnly() {
  #expect(chordProblem(commandTab, for: .overlay, in: [:]) == nil)
  #expect(chordProblem(KeyChord(keyCode: 48, modifiers: [.cmd, .shift]), for: .overlay, in: [:])?.hasPrefix("Reserved") == true)
  #expect(chordProblem(commandTab, for: .nextGroup, in: [:])?.hasPrefix("Reserved") == true)
  var keys = Config.defaults.keys
  #expect(!ownsCommandTab(keys))
  keys[.overlay] = try! parseKeyChord("cmd-tab")
  #expect(ownsCommandTab(keys))
}
