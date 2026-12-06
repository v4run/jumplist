import Testing
@testable import JumplistCore

private func item(_ pid: Int32, _ app: String, _ subtitle: String? = nil, alias: String? = nil) -> Item {
  Item(key: k(pid, UInt32(pid)), title: app, subtitle: subtitle, alias: alias)
}

@Test func uniqueAppShowsItsName() {
  let a = item(1, "Ghostty", "~/src/api"), b = item(2, "Google Chrome", "Docs")
  #expect(displayName(of: a, among: [a, b]) == "Ghostty")
}
@Test func repeatedAppShowsTheWindowTitle() {
  let a = item(1, "Google Chrome", "Jumplist PR #42"), b = item(2, "Google Chrome", "Gmail")
  #expect(displayName(of: a, among: [a, b]) == "Jumplist PR #42")
  #expect(displayName(of: b, among: [a, b]) == "Gmail")
}
@Test func aliasAlwaysWins() {
  let a = item(1, "Google Chrome", "work", alias: "work"), b = item(2, "Ghostty", "x", alias: "term")
  #expect(displayName(of: a, among: [a]) == "work")
  #expect(displayName(of: b, among: [a, b]) == "term")
}
@Test func repeatedAppWithoutTitleShowsNameAndNumber() {
  let a = item(1, "Google Chrome", "#1"), b = item(1, "Google Chrome", "#2"), c = item(2, "Google Chrome")
  #expect(displayName(of: a, among: [a, b, c]) == "Google Chrome #1")
  #expect(displayName(of: c, among: [a, b, c]) == "Google Chrome")
}
