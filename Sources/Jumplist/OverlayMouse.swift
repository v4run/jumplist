import AppKit
import JumplistCore
import SwiftUI

/// The overlay's coordinate space: the hosting view's bounds, top-left origin.
let overlaySpace = "jumplist.overlay"

/// Frames of drawn items and groups, reported by the views, read by the mouse tracking. Not
/// observed: writing it never re-renders.
@MainActor
final class FrameStore {
  /// Every live view's frame per key, newest last. Views come and go in any order (a transient
  /// view can appear and vanish after its replacement wrote), so each view removes only its own
  /// entry and the newest remaining one wins.
  private var itemEntries: [WindowKey: [(owner: UUID, rect: CGRect)]] = [:]
  private var groupEntries: [String: [(owner: UUID, rect: CGRect)]] = [:]

  var items: [WindowKey: CGRect] { itemEntries.compactMapValues { $0.last?.rect } }
  /// By group name; `other` under `otherGroupName`.
  var groups: [String: CGRect] { groupEntries.compactMapValues { $0.last?.rect } }

  func setItem(_ key: WindowKey, _ rect: CGRect?, owner: UUID) { Self.set(&itemEntries, key, rect, owner) }
  func setGroup(_ name: String, _ rect: CGRect?, owner: UUID) { Self.set(&groupEntries, name, rect, owner) }

  private static func set<K: Hashable>(
    _ entries: inout [K: [(owner: UUID, rect: CGRect)]], _ key: K, _ rect: CGRect?, _ owner: UUID
  ) {
    var list = entries[key] ?? []
    list.removeAll { $0.owner == owner }
    if let rect { list.append((owner, rect)) }
    entries[key] = list.isEmpty ? nil : list
  }
}

private struct FrameStoreKey: EnvironmentKey {
  static let defaultValue: FrameStore? = nil
}

extension EnvironmentValues {
  var frameStore: FrameStore? {
    get { self[FrameStoreKey.self] }
    set { self[FrameStoreKey.self] = newValue }
  }
}

/// The group id a drop uses: nil for `other`.
func dropGroup(_ column: Column) -> String? { column.isOther ? nil : column.name }

private struct ReportFrame: ViewModifier {
  enum Kind: Equatable { case item(WindowKey), group(String) }
  let kind: Kind
  @Environment(\.frameStore) private var store
  @State private var owner = UUID()

  /// What this view last wrote: views are reused by position (strip, list), so the window a view
  /// shows can change while its frame stays the same.
  private struct Report: Equatable {
    var kind: Kind
    var rect: CGRect
  }

  func body(content: Content) -> some View {
    // Hiding the panel makes views disappear and showing it makes them appear again with the
    // same geometry (no change event), so the frame is also written on every appear.
    content
      .background(
        GeometryReader { g in
          let report = Report(kind: kind, rect: g.frame(in: .named(overlaySpace)))
          Color.clear
            .onAppear { write(report.kind, report.rect) }
            .onChange(of: report) { old, new in
              if old.kind != new.kind { write(old.kind, nil) }
              write(new.kind, new.rect)
            }
        }
      )
      .onDisappear { write(kind, nil) }
  }

  private func write(_ kind: Kind, _ rect: CGRect?) {
    switch kind {
    case .item(let key): store?.setItem(key, rect, owner: owner)
    case .group(let name): store?.setGroup(name, rect, owner: owner)
    }
  }
}

/// The insertion marker around one item: before it (top / left edge) or after it.
private struct DropMarker: ViewModifier {
  let before: Bool
  let after: Bool
  let axis: DropAxis

  func body(content: Content) -> some View {
    content.overlay(alignment: alignment) {
      if before || after {
        Capsule()
          .fill(Color.accentColor)
          .frame(width: axis == .vertical ? nil : 3, height: axis == .vertical ? 3 : nil)
          .offset(x: axis == .horizontal ? (before ? -4 : 4) : 0, y: axis == .vertical ? (before ? -2 : 2) : 0)
      }
    }
  }

  private var alignment: Alignment {
    switch axis {
    case .vertical: return before ? .top : .bottom
    case .horizontal: return before ? .leading : .trailing
    }
  }
}

extension View {
  func reportsFrame(of key: WindowKey) -> some View { modifier(ReportFrame(kind: .item(key))) }
  func reportsGroupFrame(_ column: Column) -> some View { modifier(ReportFrame(kind: .group(column.name))) }

  /// Draws `drag`'s marker on `item` (one of `shown`, the drawn items of its group, in order) and
  /// dims the dragged window.
  func dragDecoration(_ item: Item, in column: Column, shown: [WindowKey], drag: OverlayDrag?, axis: DropAxis)
    -> some View
  {
    let target = drag?.target
    let markerAfter = drag?.markerAfter
    let before = markerAfter == nil && (target.map { $0.before == item.key && $0.group == dropGroup(column) } ?? false)
    let after = markerAfter.map { $0 == item.key }
      ?? (target.map { $0.before == nil && $0.group == dropGroup(column) && shown.last == item.key } ?? false)
    return modifier(DropMarker(before: before, after: after, axis: axis))
      .opacity(drag?.key == item.key ? 0.35 : 1)
  }
}

/// A drag in progress: the window, the pointer (overlay space) and where it would land.
struct OverlayDrag: Equatable {
  var key: WindowKey
  var point: CGPoint
  var target: DropTarget?
  /// The drawn item the marker goes after (the pointer is on its second half); nil: the marker
  /// goes before `target.before`, or after the group's last drawn item at its end.
  var markerAfter: WindowKey?
}

/// The overlay's hosting view, which also tracks the mouse: a press pins the overlay, a click
/// switches, a drag (normal mode only) moves a window to the marked place.
final class OverlayHostingView: NSHostingView<OverlayView> {
  var model: OverlayModel!
  var onPress: (() -> Void)?
  var onClick: ((WindowKey) -> Void)?
  var onDrop: ((WindowKey, DropTarget) -> Void)?

  private var pressed: (key: WindowKey, point: CGPoint)?

  var isDragging: Bool { model.drag != nil }

  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  /// The event's point in the overlay space (top-left origin).
  private func point(_ event: NSEvent) -> CGPoint {
    let p = convert(event.locationInWindow, from: nil)
    return isFlipped ? p : CGPoint(x: p.x, y: bounds.height - p.y)
  }

  /// Shown items in display order, with their drawn frames.
  private func dropItems() -> [DropItem] {
    model.state.visibleColumns.flatMap { column in
      column.items.compactMap { item in
        model.frames.items[item.key].map { DropItem(key: item.key, group: dropGroup(column), rect: $0) }
      }
    }
  }

  private func dropGroups() -> [DropGroup] {
    model.state.visibleColumns.compactMap { column in
      model.frames.groups[column.name].map { DropGroup(group: dropGroup(column), rect: $0) }
    }
  }

  override func mouseDown(with event: NSEvent) {
    let p = point(event)
    onPress?()
    pressed = dropItems().first { $0.rect.contains(p) }.map { ($0.key, p) }
  }

  override func mouseDragged(with event: NSEvent) {
    guard let pressed else { return }
    let p = point(event)
    if model.drag == nil {
      guard case .normal = model.state.mode, hypot(p.x - pressed.point.x, p.y - pressed.point.y) > 4 else { return }
      model.drag = OverlayDrag(key: pressed.key, point: p, target: nil)
    }
    model.drag?.point = p
    retarget(p, inside: bounds.contains(convert(event.locationInWindow, from: nil)))
  }

  /// The drop target (and where its marker goes) for `p`. In a gap between items the last target
  /// stays; outside the overlay there is none.
  private func retarget(_ p: CGPoint, inside: Bool) {
    guard inside else {
      model.drag?.target = nil
      model.drag?.markerAfter = nil
      return
    }
    let axis: DropAxis = model.layout == .strip ? .horizontal : .vertical
    let items = dropItems()
    // Next in each group's full order, so a drop after the last drawn row of a group with rows
    // hidden below lands before the first hidden one (where the marker shows), not at the end.
    var following: [WindowKey: WindowKey] = [:]
    for column in model.state.visibleColumns {
      for (a, b) in zip(column.items, column.items.dropFirst()) { following[a.key] = b.key }
    }
    guard let target = dropTarget(at: p, items: items, groups: dropGroups(), axis: axis, following: following)
    else { return }
    let hovered = items.first { $0.rect.contains(p) }
    let secondHalf = hovered.map { axis == .vertical ? p.y >= $0.rect.midY : p.x >= $0.rect.midX } ?? false
    model.drag?.target = target
    model.drag?.markerAfter = secondHalf ? hovered?.key : nil
  }

  override func mouseUp(with event: NSEvent) {
    defer { pressed = nil }
    if model.drag != nil {
      // The overlay may have redrawn since the last move: aim at what is under the pointer now.
      retarget(point(event), inside: bounds.contains(convert(event.locationInWindow, from: nil)))
      let drag = model.drag
      model.drag = nil
      if let drag, let target = drag.target { onDrop?(drag.key, target) }
      return
    }
    guard let pressed, case .normal = model.state.mode,
      dropItems().first(where: { $0.rect.contains(point(event)) })?.key == pressed.key
    else { return }
    onClick?(pressed.key)
  }

  func cancelDrag() {
    model.drag = nil
    pressed = nil
  }
}

/// What follows the pointer while dragging: the app icon and its name on a small tile.
struct DragGhost: View {
  let item: Item

  var body: some View {
    HStack(spacing: 6) {
      Image(nsImage: AppIcons.icon(for: item.pid)).resizable().interpolation(.high)
        .frame(width: 28, height: 28)
      Text(item.title).font(.system(size: 12, weight: .medium)).lineLimit(1).fixedSize()
    }
    .padding(.horizontal, 8)
    .padding(.vertical, 5)
    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.regularMaterial))
    .shadow(radius: 6, y: 2)
    .allowsHitTesting(false)
  }
}
