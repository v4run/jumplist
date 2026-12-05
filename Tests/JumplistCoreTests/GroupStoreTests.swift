import Testing
import Foundation
@testable import JumplistCore

@Test func untaggedGoToOtherByLaunchDateThenPID() {
  let s = GroupStore(groupNames: ["api"])
  let cols = s.columns(for: [inst(3, "C", launched: 20), inst(1, "A", launched: nil), inst(2, "B", launched: 10)])
  #expect(cols.map(\.name) == ["other"]); #expect(cols[0].items.map(\.key) == [k(2), k(3), k(1)])
}
@Test func tagOrderIsStableAndEmptyGroupsHidden() {
  var s = GroupStore(groupNames: ["api", "web", "comms"])
  s.tag(k(5), into: "comms", alias: nil); s.tag(k(4), into: "api", alias: nil); s.tag(k(6), into: "api", alias: nil)
  let cols = s.columns(for: [inst(4, "G"), inst(5, "S"), inst(6, "C")])
  #expect(cols.map(\.name) == ["api", "comms"]); #expect(cols[0].items.map(\.key) == [k(4), k(6)])
}
@Test func tagNewGroupAppendsAndReportsCreated() {
  var s = GroupStore(groupNames: ["api"])
  #expect(s.tag(k(1), into: "web", alias: nil) == true); #expect(s.groupNames == ["api", "web"])
  #expect(s.tag(k(2), into: "API", alias: nil) == false); #expect(s.group(of: k(2)) == "api")
}
@Test func tagIntoOtherOrBlankUntagsOrNoops() {
  var s = GroupStore(groupNames: ["api"]); s.tag(k(1), into: "api", alias: nil)
  s.tag(k(1), into: "Other", alias: nil); #expect(s.group(of: k(1)) == nil)
  #expect(s.tag(k(1), into: "   ", alias: nil) == false); #expect(s.groupNames == ["api"])
}
@Test func retagMovesToEndOfNewGroupOnly() {
  var s = GroupStore(groupNames: ["a", "b"])
  s.tag(k(1), into: "a", alias: nil); s.tag(k(2), into: "b", alias: nil); s.tag(k(1), into: "b", alias: "x")
  #expect(s.columns(for: [inst(1, "A"), inst(2, "B")]).map { $0.items.map(\.key) } == [[k(2), k(1)]])
  #expect(s.alias(of: k(1)) == "x")
}
@Test func moveAdjacentSkipsHiddenGroupsWhenVisibleGiven() {
  var s = GroupStore(groupNames: ["api", "web", "comms"]); s.tag(k(1), into: "api", alias: nil)
  let shown: Set<String> = ["api", "comms"]  // web is empty/hidden
  s.moveToAdjacentGroup(k(1), delta: 1, visible: shown); #expect(s.group(of: k(1)) == "comms")
  s.moveToAdjacentGroup(k(1), delta: 1, visible: shown); #expect(s.group(of: k(1)) == nil)  // past last visible → other
  s.moveToAdjacentGroup(k(1), delta: -1, visible: shown); #expect(s.group(of: k(1)) == "comms")
  s.moveToAdjacentGroup(k(1), delta: -1, visible: shown); #expect(s.group(of: k(1)) == "api")
}
@Test func moveAdjacentIncludingHiddenGroupsAndOther() {
  var s = GroupStore(groupNames: ["a", "b", "c"]); s.tag(k(1), into: "a", alias: nil)
  s.moveToAdjacentGroup(k(1), delta: 1); #expect(s.group(of: k(1)) == "b")   // b was empty/hidden
  s.moveToAdjacentGroup(k(1), delta: 1); s.moveToAdjacentGroup(k(1), delta: 1); #expect(s.group(of: k(1)) == nil) // past c → other
  s.moveToAdjacentGroup(k(1), delta: 1); #expect(s.group(of: k(1)) == nil) // other is the end
  s.moveToAdjacentGroup(k(1), delta: -1); #expect(s.group(of: k(1)) == "c")
  s.tag(k(1), into: "a", alias: nil); s.moveToAdjacentGroup(k(1), delta: -1); #expect(s.group(of: k(1)) == "a")
}
@Test func reorderWithinGroupClampsAndIgnoresOther() {
  var s = GroupStore(groupNames: ["a"]); for p in [1, 2, 3] as [Int32] { s.tag(k(p), into: "a", alias: nil) }
  s.reorder(k(1), delta: 1); s.reorder(k(3), delta: 5)
  #expect(s.columns(for: [1, 2, 3].map { inst($0, "X\($0)") })[0].items.map(\.key) == [k(2), k(1), k(3)])
  s.reorder(k(9), delta: 1) // untagged: no-op, no crash
}
@Test func pruneDropsDeadPIDsAndAliases() {
  var s = GroupStore(groupNames: ["a"]); s.tag(k(1), into: "a", alias: "z"); s.prune(keeping: [])
  #expect(s.group(of: k(1)) == nil); #expect(s.alias(of: k(1)) == nil); #expect(s.groupNames == ["a"])
}
@Test func setGroupNamesRemovingGroupSendsMembersToOther() {
  var s = GroupStore(groupNames: ["a", "b"]); s.tag(k(1), into: "a", alias: nil); s.setGroupNames(["b"])
  #expect(s.group(of: k(1)) == nil)
}
@Test func aliasWinsOverTitleAndSubtitlesAlwaysShow() {
  var s = GroupStore(groupNames: []); s.tag(k(3, 7), into: "w", alias: "staging")
  let cols = s.columns(for: [
    inst(1, "Chrome", window: 5, launched: 1), inst(2, "Chrome", window: 6, launched: 2, title: "Inbox"),
    inst(3, "Chrome", window: 7, launched: 3, title: "Docs"), inst(4, "Slack", window: 8, title: "general")])
  let other = cols.first { $0.isOther }!.items
  #expect(other.map(\.subtitle) == ["#1", "Inbox", "general"])
  #expect(cols[0].items[0].subtitle == "staging"); #expect(cols[0].items[0].alias == "staging")
}
@Test func retagIntoSameGroupKeepsPositionAndUpdatesAlias() {
  var s = GroupStore(groupNames: ["a"])
  for p in [1, 2, 3] as [Int32] { s.tag(k(p), into: "a", alias: nil) }
  #expect(s.tag(k(1), into: "A", alias: "main") == false)
  #expect(s.columns(for: [1, 2, 3].map { inst($0, "X\($0)") })[0].items.map(\.key) == [k(1), k(2), k(3)])
  #expect(s.alias(of: k(1)) == "main"); #expect(s.group(of: k(1)) == "a")
  s.tag(k(1), into: "a", alias: "  "); #expect(s.alias(of: k(1)) == nil)
  #expect(s.columns(for: [1, 2, 3].map { inst($0, "X\($0)") })[0].items.map(\.key) == [k(1), k(2), k(3)])
}

@Test func windowsOfOneAppInDifferentGroups() {
    var s = GroupStore(groupNames: ["api", "web"])
    s.tag(k(1, 10), into: "api", alias: nil)
    s.tag(k(1, 11), into: "web", alias: nil)
    let cols = s.columns(for: [inst(1, "Chrome", window: 10, title: "PR"), inst(1, "Chrome", window: 11, title: "staging"),
                              inst(1, "Chrome", window: 12, title: "Gmail")])
    #expect(cols.map(\.name) == ["api", "web", "other"])
    #expect(cols[0].items.map(\.key) == [k(1, 10)])
    #expect(cols[2].items.map(\.key) == [k(1, 12)])
}

@Test func otherOrdersByLaunchThenWindowID() {
    let s = GroupStore(groupNames: [])
    let cols = s.columns(for: [inst(2, "B", window: 30, launched: 5), inst(1, "A", window: 21, launched: 1),
                               inst(1, "A", window: 20, launched: 1), inst(3, "C", launched: 3)])
    #expect(cols[0].items.map(\.key) == [k(1, 20), k(1, 21), k(3), k(2, 30)])
}

@Test func titleChangeKeepsOrder() {
    var s = GroupStore(groupNames: ["g"])
    s.tag(k(1, 10), into: "g", alias: nil); s.tag(k(1, 11), into: "g", alias: nil)
    let a = s.columns(for: [inst(1, "C", window: 10, title: "zzz"), inst(1, "C", window: 11, title: "aaa")])
    let b = s.columns(for: [inst(1, "C", window: 10, title: "aaa"), inst(1, "C", window: 11, title: "zzz")])
    #expect(a[0].items.map(\.key) == b[0].items.map(\.key))
}

@Test func subtitlesAlwaysShownWithDuplicateSuffix() {
    let s = GroupStore(groupNames: [])
    let items = s.columns(for: [inst(1, "C", window: 10, title: "New Tab"), inst(1, "C", window: 11, title: "New Tab"),
                                inst(1, "C", window: 12, title: nil), inst(2, "Mail", window: 5, title: "Inbox"),
                                inst(3, "Finder")])[0].items
    #expect(items.map(\.subtitle) == ["New Tab #1", "New Tab #2", "#3", "Inbox", nil])
}

@Test func windowlessTagCarriesToFirstWindow() {
    var s = GroupStore(groupNames: ["comms"])
    s.tag(k(7), into: "comms", alias: "work slack")
    s.prune(keeping: [k(7, 41), k(7, 40)])
    #expect(s.group(of: k(7, 40)) == "comms")
    #expect(s.alias(of: k(7, 40)) == "work slack")
    #expect(s.group(of: k(7, 41)) == nil)
    #expect(s.group(of: k(7)) == nil)
}

@Test func lastWindowClosingLeavesAppItemUntagged() {
    var s = GroupStore(groupNames: ["g"])
    s.tag(k(7, 40), into: "g", alias: nil)
    s.prune(keeping: [k(7)])
    #expect(s.group(of: k(7)) == nil)
}

@Test func pruneRemovesAllWindowsOfQuitApp() {
    var s = GroupStore(groupNames: ["g"])
    s.tag(k(1, 10), into: "g", alias: "x"); s.tag(k(1, 11), into: "g", alias: nil)
    s.prune(keeping: [k(2, 5)])
    #expect(s.group(of: k(1, 10)) == nil && s.alias(of: k(1, 10)) == nil && s.group(of: k(1, 11)) == nil)
}

@Test func tagSurvivesTransientDropWhileWindowServerStillListsIt() {
    var s = GroupStore(groupNames: ["g"])
    s.tag(k(1, 10), into: "g", alias: "main")
    // Window 10 is briefly not switchable (busy app): the app shows as (1, nil), but the
    // WindowServer still lists window 10.
    s.prune(keeping: [k(1)], alive: [k(1), k(1, 10)])
    #expect(s.group(of: k(1, 10)) == "g"); #expect(s.alias(of: k(1, 10)) == "main")
    #expect(s.columns(for: [inst(1, "A")]).map(\.name) == ["other"])  // hidden while not listed
    #expect(s.group(of: k(1)) == nil)
    s.prune(keeping: [k(1, 10)], alive: [k(1), k(1, 10)])
    let cols = s.columns(for: [inst(1, "A", window: 10)])
    #expect(cols.map(\.name) == ["g"]); #expect(cols[0].items[0].alias == "main")
}

@Test func tagDiesWhenWindowIDGoneFromWindowServer() {
    var s = GroupStore(groupNames: ["g"])
    s.tag(k(1, 10), into: "g", alias: "main")
    s.prune(keeping: [k(1, 11)], alive: [k(1), k(1, 11)])
    #expect(s.group(of: k(1, 10)) == nil); #expect(s.alias(of: k(1, 10)) == nil)
    s.prune(keeping: [k(1, 10)], alive: [k(1), k(1, 10)])  // an ID reappearing doesn't revive it
    #expect(s.group(of: k(1, 10)) == nil)
}

@Test func windowlessCarryOverStillWorksWithAliveSet() {
    var s = GroupStore(groupNames: ["comms"])
    s.tag(k(7), into: "comms", alias: "work slack")
    s.prune(keeping: [k(7, 41), k(7, 40)], alive: [k(7), k(7, 40), k(7, 41), k(7, 99)])
    #expect(s.group(of: k(7, 40)) == "comms"); #expect(s.alias(of: k(7, 40)) == "work slack")
    #expect(s.group(of: k(7)) == nil); #expect(s.alias(of: k(7)) == nil)
    #expect(s.group(of: k(7, 41)) == nil)
}

@Test func windowlessTagKeptWhileAppRunsWithoutAnHeir() {
    var s = GroupStore(groupNames: ["g"])
    s.tag(k(7), into: "g", alias: nil)
    s.prune(keeping: [k(8)], alive: [k(7), k(8)])  // app 7 not enumerated yet, still running
    #expect(s.group(of: k(7)) == "g")
    s.prune(keeping: [k(8)], alive: [k(8)])  // app 7 quit
    #expect(s.group(of: k(7)) == nil)
}

@Test func emptiedGroupIsHiddenButKept() {
  var s = GroupStore(groupNames: ["api", "web"])
  s.tag(k(1, 10), into: "api", alias: nil); s.tag(k(2, 20), into: "web", alias: nil)
  s.untag(k(1, 10))
  #expect(s.groupNames == ["api", "web"])
  #expect(s.columns(for: [inst(2, "B", window: 20)]).filter { !$0.isOther }.map(\.name) == ["web"])
  s.prune(keeping: [k(1, 10)])
  #expect(s.groupNames == ["api", "web"])
}

@Test func hiddenButAliveMemberKeepsGroup() {
  var s = GroupStore(groupNames: ["api"])
  s.tag(k(1, 10), into: "api", alias: nil)
  s.prune(keeping: [], alive: [k(1, 10)])
  #expect(s.groupNames == ["api"])
}
@Test func itemFlagsFromInstance() {
  var minimized = inst(1, "A", window: 10); minimized.isMinimized = true
  var hidden = inst(2, "B", window: 20); hidden.isAppHidden = true
  let windowless = inst(3, "C")
  var unresolved = inst(4, "D", window: 40); unresolved.isResolved = false
  var hiddenWindowless = inst(5, "E"); hiddenWindowless.isAppHidden = true
  let plain = inst(6, "F", window: 60)
  #expect(plain.isMinimized == false && plain.isAppHidden == false && plain.isResolved == true && plain.frame == nil)
  let items = GroupStore(groupNames: []).columns(for: [minimized, hidden, windowless, unresolved, hiddenWindowless, plain])
    .flatMap(\.items)
  let flags = Dictionary(uniqueKeysWithValues: items.map { ($0.key, $0.flags) })
  #expect(flags[k(1, 10)] == [.minimized])
  #expect(flags[k(2, 20)] == [.hidden])
  #expect(flags[k(3)] == [.windowless])
  #expect(flags[k(4, 40)] == [.unresolved])
  #expect(flags[k(5)] == [.hidden, .windowless])
  #expect(flags[k(6, 60)] == [])
}
