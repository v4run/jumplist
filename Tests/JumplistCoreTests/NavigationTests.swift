import Testing
@testable import JumplistCore

private let cols = [col("a", [k(1), k(2), k(3)]), col("b", [k(4)]), col("other", [k(5), k(6)], other: true)]

@Test func inGroupWraps() {
    #expect(targetInGroup(frontmost: k(3), columns: cols, .next) == k(1))
    #expect(targetInGroup(frontmost: k(1), columns: cols, .prev) == k(3))
    #expect(targetInGroup(frontmost: k(5), columns: cols, .next) == k(6))
}

@Test func unknownFrontmostTargetsFirst() {
    #expect(targetInGroup(frontmost: k(99), columns: cols, .next) == k(1))
    #expect(targetInGroup(frontmost: nil, columns: cols, .prev) == k(1))
    #expect(targetGroup(frontmost: k(99), columns: cols, history: History(), .next) == k(1))
    #expect(targetInGroup(frontmost: nil, columns: [], .next) == nil)
}

@Test func groupJumpUsesLastUsedElseFirstAndWraps() {
    var h = History(); h.recordActivation(k(6), group: "other"); h.recordActivation(k(2), group: "a")
    #expect(targetGroup(frontmost: k(2), columns: cols, history: h, .next) == k(4))
    #expect(targetGroup(frontmost: k(4), columns: cols, history: h, .next) == k(6))
    #expect(targetGroup(frontmost: k(6), columns: cols, history: h, .next) == k(2))
    #expect(targetGroup(frontmost: k(2), columns: cols, history: h, .prev) == k(6))
}

@Test func lastUsedIgnoredIfNoLongerInThatColumn() {
    var h = History(); h.recordActivation(k(4), group: "a")
    #expect(targetGroup(frontmost: k(5), columns: cols, history: h, .next) == k(1))
}

@Test func historyTracksPreviousAndToggle() {
    var h = History(); h.recordActivation(k(1), group: "a"); h.recordActivation(k(1), group: "a"); h.recordActivation(k(4), group: "b")
    #expect(h.previous == k(1)); #expect(toggleTarget(history: h, columns: cols) == k(1))
    h.forget(k(1)); #expect(h.previous == nil); #expect(toggleTarget(history: h, columns: cols) == nil)  // nothing older
}

@Test func historyForgetsPrunedKeys() {
    var h = History()
    h.recordActivation(k(1, 10), group: "g"); h.recordActivation(k(1, 11), group: "g")
    h.forget(k(1, 10))
    #expect(h.previous == nil && h.current == k(1, 11))
}

@Test func toggleBetweenWindowsOfSameApp() {
    var h = History()
    h.recordActivation(k(1, 10), group: "other"); h.recordActivation(k(1, 11), group: "other")
    #expect(toggleTarget(history: h, columns: [col("other", [k(1, 10), k(1, 11)], other: true)]) == k(1, 10))
}

private let anchorCols = [col("a", [k(1, 10), k(2, 20)]), col("other", [k(1, 11), k(3)], other: true)]

@Test func anchorIsFocusedKeyWhenListed() {
    #expect(anchorKey(focused: k(1, 11), columns: anchorCols) == k(1, 11))
    #expect(anchorKey(focused: k(3), columns: anchorCols) == k(3))
}

@Test func unlistedFocusAnchorsToAppsFirstListedWindowByColumnOrder() {
    // Filtered or not-yet-cached window, or (pid, nil) for an app that has windows.
    #expect(anchorKey(focused: k(1, 99), columns: anchorCols) == k(1, 10))
    #expect(anchorKey(focused: k(1), columns: anchorCols) == k(1, 10))
    // Windowless app item stands in for an unlisted window of that app.
    #expect(anchorKey(focused: k(3, 5), columns: anchorCols) == k(3))
}

@Test func anchorIsNilForUnknownAppOrNoFocus() {
    #expect(anchorKey(focused: k(9, 1), columns: anchorCols) == nil)
    #expect(anchorKey(focused: nil, columns: anchorCols) == nil)
}

@Test func hotkeysFromUnlistedWindowStayInItsAppsGroup() {
    let a = anchorKey(focused: k(1, 99), columns: anchorCols)
    #expect(targetInGroup(frontmost: a, columns: anchorCols, .next) == k(2, 20))
    let b = anchorKey(focused: k(3, 5), columns: anchorCols)
    #expect(targetInGroup(frontmost: b, columns: anchorCols, .next) == k(1, 11))
}

@Test func regroupingCurrentUpdatesLastUsedInGroup() {
    let cols = [col("a", [k(1), k(2)]), col("b", [k(4)]), col("other", [k(5)], other: true)]
    var h = History()
    h.recordActivation(k(2), group: "other")
    h.noteRegrouped(k(2), group: "a")  // current window tagged into "a"
    #expect(h.lastUsedInGroup["a"] == k(2))
    #expect(targetGroup(frontmost: k(4), columns: cols, history: h, .prev) == k(2))
    h.noteRegrouped(k(5), group: "b")  // not the current window: ignored
    #expect(h.lastUsedInGroup["b"] == nil)
}

@Test func replacingCurrentKeepsPrevious() {
    var h = History()
    h.recordActivation(k(1, 10), group: "other"); h.recordActivation(k(2, 20), group: "other")
    h.replaceCurrent(k(2, 21), group: "g")  // the focused window's anchor resolved to itself
    #expect(h.current == k(2, 21)); #expect(h.previous == k(1, 10))
    #expect(h.lastUsedInGroup["g"] == k(2, 21))
}

@Test func groupNumberLandsOnLastUsed() {
  var h = History(); h.recordActivation(k(3), group: "b")
  let cols = [col("a", [k(1)], number: 1), col("b", [k(2), k(3)], number: 2)]
  #expect(targetGroupNumber(2, columns: cols, history: h) == k(3))
  #expect(targetGroupNumber(1, columns: cols, history: h) == k(1))
  #expect(targetGroupNumber(5, columns: cols, history: h) == nil)
}

@Test func groupNumberEmptyGroupIsNil() {
  let cols = [col("a", [], number: 1)]
  #expect(targetGroupNumber(1, columns: cols, history: History()) == nil)
}

// Toggle target ("previous window") robustness: it must never be the current window, and must
// not get stuck when the previous one goes away.
@Test func toggleFallsBackToOlderWindowsWhenThePreviousCloses() {
  let cols = [col("a", [k(1), k(2), k(3)])]
  var h = History()
  h.recordActivation(k(1), group: "a"); h.recordActivation(k(2), group: "a"); h.recordActivation(k(3), group: "a")
  #expect(toggleTarget(history: h, columns: cols) == k(2))
  h.forget(k(2))
  #expect(toggleTarget(history: h, columns: cols) == k(1))  // was nil: the tap reselected k3
}
@Test func toggleSkipsUnlistedAndCurrentWindows() {
  var h = History()
  h.recordActivation(k(1), group: "a"); h.recordActivation(k(2), group: "a"); h.recordActivation(k(3), group: "a")
  // k2 not listed (e.g. on a filtered-out state): the next older listed one.
  #expect(toggleTarget(history: h, columns: [col("a", [k(1), k(3)])]) == k(1))
  // Back and forth: every toggle alternates, the current window is never the target.
  h.recordActivation(k(2), group: "a")
  #expect(toggleTarget(history: h, columns: [col("a", [k(1), k(2), k(3)])]) == k(3))
  h.recordActivation(k(3), group: "a")
  #expect(toggleTarget(history: h, columns: [col("a", [k(1), k(2), k(3)])]) == k(2))
}
@Test func historyRememberesALimitedRecentList() {
  var h = History()
  for i in 1...40 { h.recordActivation(k(Int32(i)), group: "a") }
  #expect(h.recent.count <= 20); #expect(h.recent.first == k(39)); #expect(h.current == k(40))
  #expect(!h.recent.contains(k(40)))
}
@Test func replaceCurrentDropsTheStandInEverywhere() {
  var h = History()
  h.recordActivation(k(1), group: "a"); h.recordActivation(k(2), group: "a")
  h.replaceCurrent(k(1), group: "a")
  #expect(h.current == k(1)); #expect(!h.recent.contains(k(1)))
}

// No usable history (just launched, or everything older closed): the window just behind the
// current one in the on-screen stacking order, like the system ⌘⇥ — never the current window.
@Test func stackingFallbackPicksTheWindowBehindTheCurrentOne() {
  let cols = [col("a", [k(1, 10), k(2, 20)]), col("other", [k(3, 30), k(4, nil)], other: true)]
  #expect(windowBehind(excluding: [k(1, 10)], stacking: [10, 99, 30, 20], columns: cols) == k(3, 30))
  #expect(windowBehind(excluding: [], stacking: [10, 30], columns: cols) == k(1, 10))
  #expect(windowBehind(excluding: [k(1, 10), k(3, 30)], stacking: [10, 30, 20], columns: cols) == k(2, 20))
  #expect(windowBehind(excluding: [k(1, 10)], stacking: [10], columns: cols) == nil)
}
