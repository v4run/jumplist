import CoreGraphics
import Foundation
import Testing
@testable import JumplistCore

/// a: [1, 2], b: [3], other: [4, 5, 6] (launch order).
private func fixture() -> (GroupStore, [Instance]) {
  var s = GroupStore(groupNames: ["a", "b"])
  s.tag(k(1), into: "a", alias: "one"); s.tag(k(2), into: "a", alias: nil); s.tag(k(3), into: "b", alias: nil)
  return (s, (1...6).map { inst(Int32($0), "App\($0)", launched: Double($0)) })
}
private func keys(_ s: GroupStore, _ i: [Instance]) -> [[WindowKey]] { s.columns(for: i).map { $0.items.map(\.key) } }
private func shown(_ s: GroupStore, _ i: [Instance], _ name: String) -> [WindowKey] {
  s.columns(for: i).first { $0.name == name }?.items.map(\.key) ?? []
}

@Test func placeWithinAGroup() {
  var (s, i) = fixture()
  s.place(k(2), inGroup: "a", before: k(1), shown: shown(s, i, "a"))
  #expect(keys(s, i)[0] == [k(2), k(1)])
  s.place(k(2), inGroup: "a", before: nil, shown: shown(s, i, "a"))
  #expect(keys(s, i)[0] == [k(1), k(2)])
}
@Test func placeIntoAnotherGroupKeepsAlias() {
  var (s, i) = fixture()
  s.place(k(1), inGroup: "b", before: k(3), shown: shown(s, i, "b"))
  #expect(keys(s, i) == [[k(2)], [k(1), k(3)], [k(4), k(5), k(6)]])
  #expect(s.alias(of: k(1)) == "one")
}
@Test func placeIntoAndWithinOther() {
  var (s, i) = fixture()
  s.place(k(3), inGroup: nil, before: k(5), shown: shown(s, i, "other"))
  #expect(keys(s, i) == [[k(1), k(2)], [k(4), k(3), k(5), k(6)]])
  #expect(s.group(of: k(3)) == nil)
  s.place(k(6), inGroup: nil, before: k(4), shown: shown(s, i, "other"))
  #expect(keys(s, i)[1] == [k(6), k(4), k(3), k(5)])
  s.place(k(6), inGroup: "a", before: nil, shown: shown(s, i, "a"))
  #expect(keys(s, i) == [[k(1), k(2), k(6)], [k(4), k(3), k(5)]])
}

// Items in a column at x 0–100: rows 0–30 (k1), 32–62 (k2); group "a" header 0–20 above at y −20.
private let items: [DropItem] = [
  DropItem(key: k(1), group: "a", rect: CGRect(x: 0, y: 0, width: 100, height: 30)),
  DropItem(key: k(2), group: "a", rect: CGRect(x: 0, y: 32, width: 100, height: 30)),
  DropItem(key: k(3), group: nil, rect: CGRect(x: 120, y: 0, width: 100, height: 30)),
]
private let groups: [DropGroup] = [
  DropGroup(group: "a", rect: CGRect(x: 0, y: -20, width: 100, height: 100)),
  DropGroup(group: nil, rect: CGRect(x: 120, y: -20, width: 100, height: 100)),
]

@Test func dropTargetBeforeOrAfterTheHoveredItem() {
  #expect(dropTarget(at: CGPoint(x: 50, y: 10), items: items, groups: groups, axis: .vertical)
    == DropTarget(group: "a", before: k(1)))
  #expect(dropTarget(at: CGPoint(x: 50, y: 20), items: items, groups: groups, axis: .vertical)
    == DropTarget(group: "a", before: k(2)))   // lower half of k1
  #expect(dropTarget(at: CGPoint(x: 50, y: 55), items: items, groups: groups, axis: .vertical)
    == DropTarget(group: "a", before: nil))     // lower half of the last
}
@Test func dropTargetInAGroupsEmptySpaceUsesTheNearestItem() {
  // Above the first row (header): before it. Below the last: the end. Between groups: nothing.
  #expect(dropTarget(at: CGPoint(x: 50, y: -10), items: items, groups: groups, axis: .vertical)
    == DropTarget(group: "a", before: k(1)))
  #expect(dropTarget(at: CGPoint(x: 50, y: 75), items: items, groups: groups, axis: .vertical)
    == DropTarget(group: "a", before: nil))
  #expect(dropTarget(at: CGPoint(x: 150, y: 70), items: items, groups: groups, axis: .vertical)
    == DropTarget(group: nil, before: nil))
  #expect(dropTarget(at: CGPoint(x: 110, y: 10), items: items, groups: groups, axis: .vertical) == nil)
}
// The strip's marker sits in the gap between icons: hovering it must not jump to the group's end.
@Test func dropTargetInTheGapBetweenIconsStaysBetweenThem() {
  let icons = [
    DropItem(key: k(1), group: nil, rect: CGRect(x: 0, y: 0, width: 100, height: 100)),
    DropItem(key: k(2), group: nil, rect: CGRect(x: 106, y: 0, width: 100, height: 100)),
    DropItem(key: k(3), group: nil, rect: CGRect(x: 212, y: 0, width: 100, height: 100)),
  ]
  let cluster = [DropGroup(group: nil, rect: CGRect(x: 0, y: -20, width: 312, height: 120))]
  for x in [101.0, 103.0, 105.0] {
    #expect(dropTarget(at: CGPoint(x: x, y: 50), items: icons, groups: cluster, axis: .horizontal)
      == DropTarget(group: nil, before: k(2)))
  }
  #expect(dropTarget(at: CGPoint(x: 150, y: -10), items: icons, groups: cluster, axis: .horizontal)
    == DropTarget(group: nil, before: k(2)))  // header above an icon: by x
}
@Test func dropTargetHorizontalUsesX() {
  #expect(dropTarget(at: CGPoint(x: 130, y: 25), items: items, groups: groups, axis: .horizontal)
    == DropTarget(group: nil, before: k(3)))
  #expect(dropTarget(at: CGPoint(x: 210, y: 5), items: items, groups: groups, axis: .horizontal)
    == DropTarget(group: nil, before: nil))
}
@Test func pinAndSelect() {
  var s = OverlayState(columns: [col("a", [k(1), k(2)])], groupNames: ["a"], selecting: k(1))
  #expect(!s.keepsOpen); s.pin(); #expect(s.keepsOpen)
  s.select(k(2)); #expect(s.selectedKey == k(2))
  s.select(k(9)); #expect(s.selectedKey == k(2))
}

// A group with rows hidden below the drawn ones: dropping after the last drawn row goes before
// the first hidden one, not to the end of the whole group.
@Test func dropTargetAfterTheLastDrawnRowUsesTheFullOrder() {
  let drawn = [DropItem(key: k(1), group: "a", rect: CGRect(x: 0, y: 0, width: 100, height: 30))]
  let t = dropTarget(at: CGPoint(x: 50, y: 25), items: drawn, groups: [], axis: .vertical,
                     following: [k(1): k(2), k(2): k(3)])
  #expect(t == DropTarget(group: "a", before: k(2)))
}
@Test func noOpDropInOtherKeepsLaunchOrder() {
  var (s, i) = fixture()
  let before = s
  s.place(k(4), inGroup: nil, before: k(5), shown: shown(s, i, "other"))
  s.place(k(5), inGroup: nil, before: k(6), shown: shown(s, i, "other"))
  #expect(s == before)
}
