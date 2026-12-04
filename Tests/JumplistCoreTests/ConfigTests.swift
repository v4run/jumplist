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
  let out = updatingGroups(in: "[keys]\n", to: ["x"])
  #expect(parseConfig(out).config.groups == ["x"]); #expect(out.hasSuffix("[keys]\n"))
}
@Test func updatingGroupsEscapesQuotes() {
  let out = updatingGroups(in: "", to: ["a\"b\\c"])
  #expect(parseConfig(out).config.groups == ["a\"b\\c"])
}
