import AppKit
import JumplistCore
import SwiftUI

/// Observable wrapper the persistent hosting view renders from.
@MainActor
@Observable
final class OverlayModel {
  var state: OverlayState
  /// Needed for `tagOptions`; `OverlayState` keeps its own copy internal.
  var groupNames: [String]
  /// Tallest a column's row list may be before it scrolls.
  var maxListHeight: CGFloat

  init(state: OverlayState, groupNames: [String], maxListHeight: CGFloat = 520) {
    self.state = state
    self.groupNames = groupNames
    self.maxListHeight = maxListHeight
  }
}

/// App icons cached per PID (an `NSRunningApplication` lookup per row per render is wasteful).
@MainActor
enum AppIcons {
  private static var cache: [Int32: NSImage] = [:]
  private static let fallback = NSWorkspace.shared.icon(for: .application)

  static func icon(for pid: Int32) -> NSImage {
    if let hit = cache[pid] { return hit }
    let image = NSRunningApplication(processIdentifier: pid)?.icon ?? fallback
    cache[pid] = image
    return image
  }

  /// Drops icons for PIDs no longer shown (PIDs can be reused by unrelated processes).
  static func prune(keeping pids: Set<Int32>) {
    cache = cache.filter { pids.contains($0.key) }
  }
}

enum OverlayMetrics {
  static let columnWidth: CGFloat = 280
  static let rowHeight: CGFloat = 32
  static let rowSpacing: CGFloat = 2
  static let iconSize: CGFloat = 22
}

private let accent = Color(nsColor: .controlAccentColor)

/// Mockup A: one column per visible group, a mode line at the bottom.
struct OverlayView: View {
  let model: OverlayModel

  var body: some View {
    let state = model.state
    let columns = state.visibleColumns
    VStack(alignment: .leading, spacing: 10) {
      if columns.isEmpty {
        Text(emptyText(state.mode))
          .font(.system(size: 13))
          .foregroundStyle(.secondary)
          .frame(width: OverlayMetrics.columnWidth, height: OverlayMetrics.rowHeight)
      } else {
        HStack(alignment: .top, spacing: 8) {
          ForEach(Array(columns.enumerated()), id: \.offset) { index, column in
            ColumnView(
              number: index + 1, column: column, isCurrent: index == state.col,
              selectedRow: index == state.col ? state.row : nil, maxListHeight: model.maxListHeight)
          }
        }
      }
      ModeLine(state: state, groupNames: model.groupNames)
    }
    .padding(12)
    .background(
      RoundedRectangle(cornerRadius: 14, style: .continuous)
        .fill(Color(white: 0.11).opacity(0.97))
    )
    .overlay(
      RoundedRectangle(cornerRadius: 14, style: .continuous)
        .strokeBorder(Color.white.opacity(0.1), lineWidth: 1)
    )
    .environment(\.colorScheme, .dark)
    .fixedSize()
  }

  private func emptyText(_ mode: OverlayMode) -> String {
    if case .filter = mode { return "No matches" }
    return "No apps running"
  }
}

private struct ColumnView: View {
  let number: Int
  let column: Column
  let isCurrent: Bool
  let selectedRow: Int?
  let maxListHeight: CGFloat

  var body: some View {
    let selectedKey = selectedRow.flatMap { column.items.indices.contains($0) ? column.items[$0].key : nil }
    let naturalHeight =
      CGFloat(column.items.count) * (OverlayMetrics.rowHeight + OverlayMetrics.rowSpacing)
      - OverlayMetrics.rowSpacing
    VStack(alignment: .leading, spacing: 2) {
      Text("\(number) \(column.name)".uppercased())
        .font(.system(size: 10, weight: .semibold))
        .tracking(0.8)
        .foregroundStyle(isCurrent ? accent : Color.secondary)
        .padding(.horizontal, 8)
        .padding(.bottom, 4)
      ScrollViewReader { proxy in
        ScrollView(.vertical, showsIndicators: false) {
          VStack(alignment: .leading, spacing: OverlayMetrics.rowSpacing) {
            ForEach(column.items, id: \.key) { item in
              RowView(item: item, isSelected: item.key == selectedKey).id(item.key)
            }
          }
        }
        .frame(height: min(naturalHeight, maxListHeight))
        .onAppear { reveal(selectedKey, proxy) }
        .onChange(of: selectedKey) { _, key in reveal(key, proxy) }
        .onChange(of: column.items.count) { _, _ in reveal(selectedKey, proxy) }
      }
    }
    .padding(6)
    .frame(width: OverlayMetrics.columnWidth, alignment: .topLeading)
    .background(
      RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.04))
    )
    .overlay(
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .strokeBorder(isCurrent ? accent : Color.clear, lineWidth: 1.5)
    )
  }

  /// Minimal scroll (no animation) that keeps the selected row visible.
  private func reveal(_ key: WindowKey?, _ proxy: ScrollViewProxy) {
    guard let key else { return }
    proxy.scrollTo(key, anchor: nil)
  }
}

private struct RowView: View {
  let item: Item
  let isSelected: Bool

  var body: some View {
    HStack(spacing: 8) {
      Image(nsImage: AppIcons.icon(for: item.pid))
        .resizable()
        .interpolation(.high)
        .frame(width: OverlayMetrics.iconSize, height: OverlayMetrics.iconSize)
      line
        .font(.system(size: 13))
        .lineLimit(1)
        .truncationMode(.tail)
      Spacer(minLength: 0)
    }
    .padding(.horizontal, 8)
    .frame(height: OverlayMetrics.rowHeight)
    .background(
      RoundedRectangle(cornerRadius: 7, style: .continuous)
        .fill(isSelected ? accent : Color.clear)
    )
  }

  /// `App · subtitle`, the subtitle in secondary colour.
  private var line: Text {
    let name = Text(item.title).fontWeight(.medium).foregroundStyle(Color.white)
    guard let subtitle = item.subtitle, !subtitle.isEmpty else { return name }
    let rest = Text(" · " + subtitle)
      .foregroundStyle(isSelected ? Color.white.opacity(0.8) : Color.white.opacity(0.5))
    return Text("\(name)\(rest)")
  }
}

private struct ModeLine: View {
  let state: OverlayState
  let groupNames: [String]

  var body: some View {
    switch state.mode {
    case .normal:
      HStack(spacing: 6) {
        modeBadge("NORMAL")
        if let n = state.pendingCount {
          Text("\(n)").font(.system(size: 11, weight: .semibold, design: .monospaced))
            .foregroundStyle(accent)
        }
        hintText("h l group · j k item · / filter · t tag")
      }
    case .filter(let query):
      HStack(spacing: 6) {
        modeBadge("FILTER")
        Text("/" + query + "▏")
          .font(.system(size: 12, design: .monospaced))
          .foregroundStyle(Color.white)
        Spacer(minLength: 12)
        hintText("⏎ switch · esc back")
      }
    case .tag(let prompt):
      TagLine(state: state, prompt: prompt, groupNames: groupNames)
    case .help:
      hintText("help — press ? or esc")
    case .rename(let prompt):
      HStack(spacing: 6) {
        modeBadge("RENAME")
        Text(prompt.group).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
        Text("→ " + prompt.input + "▏")
          .font(.system(size: 12, design: .monospaced))
          .foregroundStyle(Color.white)
          .background(prompt.selected ? accent.opacity(0.35) : Color.clear)
        Spacer(minLength: 12)
        hintText("⏎ rename · esc cancel")
      }
    }
  }
}

private struct TagLine: View {
  let state: OverlayState
  let prompt: TagPrompt
  let groupNames: [String]

  var body: some View {
    let options = tagOptions(for: prompt, groupNames: groupNames)
    let highlighted = options.isEmpty ? nil : min(max(prompt.highlighted, 0), options.count - 1)
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 8) {
        modeBadge("TAG")
        if let title = appTitle() {
          Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(Color.white)
        }
        field("group", prompt.groupInput, active: !prompt.editingAlias)
        field("alias", prompt.aliasInput, active: prompt.editingAlias)
      }
      if options.isEmpty {
        hintText(groupNames.isEmpty ? "type a new group name" : "no matching group")
      } else {
        VStack(alignment: .leading, spacing: 1) {
          ForEach(Array(options.enumerated()), id: \.offset) { i, option in
            Text(label(option))
              .font(.system(size: 12))
              .foregroundStyle(Color.white)
              .padding(.horizontal, 8)
              .padding(.vertical, 3)
              .frame(width: 240, alignment: .leading)
              .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                  .fill(i == highlighted ? accent : Color.clear))
          }
        }
      }
      hintText("⇥ group/alias · ↑ ↓ choose · ⏎ apply · esc cancel")
    }
  }

  private func appTitle() -> String? {
    state.visibleColumns.lazy.flatMap(\.items).first { $0.key == prompt.key }?.title
  }

  private func label(_ option: TagOption) -> String {
    switch option {
    case .untag: return "no group (other)"
    case .existing(let name): return name
    case .create(let name): return "create “\(name)”"
    }
  }

  private func field(_ name: String, _ value: String, active: Bool) -> some View {
    HStack(spacing: 4) {
      Text(name).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
      Text(value + (active ? "▏" : ""))
        .font(.system(size: 12, design: .monospaced))
        .foregroundStyle(Color.white)
        .frame(minWidth: 70, alignment: .leading)
    }
    .padding(.horizontal, 6)
    .padding(.vertical, 3)
    .background(
      RoundedRectangle(cornerRadius: 5, style: .continuous)
        .fill(Color.white.opacity(active ? 0.12 : 0.05))
    )
    .overlay(
      RoundedRectangle(cornerRadius: 5, style: .continuous)
        .strokeBorder(active ? accent : Color.clear, lineWidth: 1)
    )
  }
}

private func modeBadge(_ text: String) -> some View {
  Text(text)
    .font(.system(size: 10, weight: .bold))
    .tracking(0.6)
    .foregroundStyle(Color.white)
    .padding(.horizontal, 6)
    .padding(.vertical, 2)
    .background(RoundedRectangle(cornerRadius: 4).fill(accent.opacity(0.85)))
}

private func hintText(_ text: String) -> some View {
  Text(text)
    .font(.system(size: 11))
    .foregroundStyle(.secondary)
}
