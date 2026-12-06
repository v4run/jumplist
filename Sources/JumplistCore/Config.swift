import Foundation

public enum HotkeyAction: String, CaseIterable, Sendable {
  case overlay
  case nextInGroup = "next_in_group"
  case prevInGroup = "prev_in_group"
  case nextGroup = "next_group"
  case prevGroup = "prev_group"
  case last
}

public extension HotkeyAction {
  var title: String {
    switch self {
    case .overlay: "Open overlay"
    case .nextInGroup: "Next in group"
    case .prevInGroup: "Previous in group"
    case .nextGroup: "Next group"
    case .prevGroup: "Previous group"
    case .last: "Previous window"
    }
  }
}

public enum OverlayScreen: String, Sendable { case focused, mouse }

/// `[ui] windowless`: what selecting an app with no windows does. `activate` brings it forward
/// like ⌘⇥; `reopen` also asks it to show a window, like clicking its Dock icon.
public enum WindowlessAction: String, Sendable { case activate, reopen }

public enum OverlayLayout: String, Sendable, CaseIterable { case columns, list, strip }

public struct UISettings: Equatable, Sendable {
  public var switchPopup: Bool
  public var keyHints: Bool
  public var overlayScreen: OverlayScreen
  public var windowless: WindowlessAction
  public var layout: OverlayLayout
  public var jumpLabels: Bool
  public var holdToSwitch: Bool
  /// `single_group_name`: false hides the group name when only one group is shown.
  public var singleGroupName: Bool
  /// `mode_badge`: false hides the NORMAL badge (other modes keep theirs).
  public var modeBadge: Bool

  public init(
    switchPopup: Bool, keyHints: Bool, overlayScreen: OverlayScreen, windowless: WindowlessAction = .activate,
    layout: OverlayLayout = .columns, jumpLabels: Bool = true, holdToSwitch: Bool = true,
    singleGroupName: Bool = true, modeBadge: Bool = true
  ) {
    self.switchPopup = switchPopup
    self.keyHints = keyHints
    self.overlayScreen = overlayScreen
    self.windowless = windowless
    self.layout = layout
    self.jumpLabels = jumpLabels
    self.holdToSwitch = holdToSwitch
    self.singleGroupName = singleGroupName
    self.modeBadge = modeBadge
  }

  public static let defaults = UISettings(switchPopup: true, keyHints: true, overlayScreen: .focused)
}

public struct Config: Equatable, Sendable {
  public var keys: [HotkeyAction: KeyChord]
  public var groups: [String]
  public var ui: UISettings = .defaults
  /// `[keys] group_jump`: modifiers that, with a digit 1-9, jump to that group. nil means off.
  public var groupJump: Set<Modifier>?

  public static let defaults = Config(
    keys: [
      .overlay: KeyChord(keyCode: 48, modifiers: [.alt]),
      .nextInGroup: KeyChord(keyCode: 30, modifiers: [.alt]),
      .prevInGroup: KeyChord(keyCode: 33, modifiers: [.alt]),
      .nextGroup: KeyChord(keyCode: 30, modifiers: [.alt, .shift]),
      .prevGroup: KeyChord(keyCode: 33, modifiers: [.alt, .shift]),
      .last: KeyChord(keyCode: 50, modifiers: [.alt]),
    ],
    groups: [],
    ui: .defaults
  )
}

private let reservedGroupName = "other"

/// Removes a trailing `#` comment, ignoring `#` inside basic ("…") or literal ('…') strings.
private func stripComment(_ line: String) -> String {
  var quote: Character?
  var escaped = false
  var out = ""
  for ch in line {
    if let q = quote {
      if escaped { escaped = false } else if q == "\"" && ch == "\\" { escaped = true } else if ch == q { quote = nil }
    } else if ch == "\"" || ch == "'" {
      quote = ch
    } else if ch == "#" {
      break
    }
    out.append(ch)
  }
  return out
}

/// Parses `"a", 'b'` string-array contents (between the brackets). Returns nil if malformed.
/// Basic strings honour `\` escapes; literal (single-quoted) strings are taken verbatim.
private func parseStringArray(_ body: String) -> [String]? {
  var result: [String] = []
  let chars = Array(body)
  var i = 0
  func skipSpace() { while i < chars.count, chars[i] == " " || chars[i] == "\t" { i += 1 } }
  skipSpace()
  if i == chars.count { return [] }
  while true {
    skipSpace()
    guard i < chars.count, chars[i] == "\"" || chars[i] == "'" else { return nil }
    let quote = chars[i]
    i += 1
    var s = ""
    var closed = false
    while i < chars.count {
      let c = chars[i]
      i += 1
      if quote == "\"" && c == "\\" {
        guard i < chars.count else { return nil }
        s.append(chars[i]); i += 1
      } else if c == quote {
        closed = true; break
      } else {
        s.append(c)
      }
    }
    guard closed else { return nil }
    result.append(s)
    skipSpace()
    if i == chars.count { return result }
    guard chars[i] == "," else { return nil }
    i += 1
    skipSpace()
    if i == chars.count { return result }  // trailing comma
  }
}

private func parseQuoted(_ value: String) -> String? {
  for q in ["\"", "'"] where value.count >= 2 && value.hasPrefix(q) && value.hasSuffix(q) {
    let inner = String(value.dropFirst().dropLast())
    return inner.contains(q) ? nil : inner
  }
  return nil
}

private func splitAssignment(_ line: String) -> (key: String, value: String)? {
  guard let eq = line.firstIndex(of: "=") else { return nil }
  let key = line[..<eq].trimmingCharacters(in: .whitespaces)
  let value = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
  return key.isEmpty ? nil : (key, value)
}

/// A `key = [ … ]` array that may span several lines.
private struct ArraySpan {
  var startLine: Int
  /// Character offset of `[` in the start line.
  var open: Int
  var endLine: Int
  /// Character offset of the matching `]` in the end line.
  var close: Int
  /// Array contents with comments removed and line breaks turned into spaces.
  var body: String
}

/// Finds the array whose `[` is the first non-blank character after `=` on `startLine`.
/// Quote- and comment-aware. Returns nil when there is no `[`, the array is not closed, a
/// string runs past the end of a line, a nested `[` appears, or anything but a comment
/// follows the closing `]`.
private func arraySpan(in lines: [String], startLine: Int) -> ArraySpan? {
  let first = Array(lines[startLine])
  guard let eq = first.firstIndex(of: "=") else { return nil }
  var open = eq + 1
  while open < first.count, first[open] == " " || first[open] == "\t" { open += 1 }
  guard open < first.count, first[open] == "[" else { return nil }
  var body = ""
  var line = startLine
  var i = open + 1
  while line < lines.count {
    let chars = Array(lines[line])
    var quote: Character?
    var escaped = false
    lineLoop: while i < chars.count {
      let c = chars[i]
      if let q = quote {
        if escaped { escaped = false } else if q == "\"" && c == "\\" { escaped = true } else if c == q { quote = nil }
        body.append(c)
      } else {
        switch c {
        case "\"", "'":
          quote = c
          body.append(c)
        case "#":
          break lineLoop
        case "[":
          return nil
        case "]":
          let rest = stripComment(String(chars[(i + 1)...])).trimmingCharacters(in: .whitespaces)
          guard rest.isEmpty else { return nil }
          return ArraySpan(startLine: startLine, open: open, endLine: line, close: i, body: body)
        default:
          body.append(c)
        }
      }
      i += 1
    }
    if quote != nil { return nil }  // strings do not span lines
    body.append(" ")
    line += 1
    i = 0
  }
  return nil
}

private func isSectionHeader(_ trimmed: String) -> Bool {
  trimmed.hasPrefix("[") && trimmed.hasSuffix("]") && !trimmed.contains("=")
}

public func parseConfig(_ text: String) -> (config: Config, warnings: [String]) {
  var config = Config.defaults
  var warnings: [String] = []
  var section = ""
  var seenKeys: Set<String> = []
  let lines = text.components(separatedBy: "\n")
  var index = 0
  while index < lines.count {
    let raw = lines[index]
    let lineNo = index + 1
    index += 1
    let line = stripComment(raw).trimmingCharacters(in: .whitespaces)
    if line.isEmpty { continue }
    if isSectionHeader(line) {
      section = String(line.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
      if section != "keys" && section != "ui" { warnings.append("line \(lineNo): unknown section [\(section)]") }
      continue
    }
    guard let (key, value) = splitAssignment(line) else {
      warnings.append("line \(lineNo): cannot parse '\(line)'")
      continue
    }
    if !seenKeys.insert("\(section)\u{0}\(key)").inserted {
      warnings.append("line \(lineNo): duplicate key \(key)")
    }
    switch section {
    case "":
      guard key == "groups" else {
        warnings.append("line \(lineNo): unknown setting '\(key)'")
        continue
      }
      guard let span = arraySpan(in: lines, startLine: lineNo - 1) else {
        warnings.append(
          value.hasPrefix("[")
            ? "line \(lineNo): groups array is malformed or missing its closing ]"
            : "line \(lineNo): groups must be an array of strings")
        continue
      }
      guard let names = parseStringArray(span.body.trimmingCharacters(in: .whitespaces)) else {
        warnings.append("line \(lineNo): groups must be an array of strings")
        continue
      }
      index = span.endLine + 1
      var seen: Set<String> = []
      var groups: [String] = []
      for name in names {
        let folded = name.lowercased()
        if name.isEmpty {
          warnings.append("line \(lineNo): empty group name ignored")
        } else if folded == reservedGroupName {
          warnings.append("line \(lineNo): group name '\(name)' is reserved")
        } else if !seen.insert(folded).inserted {
          warnings.append("line \(lineNo): duplicate group name '\(name)'")
        } else {
          groups.append(name)
        }
      }
      config.groups = groups
    case "keys":
      if key == "group_jump" {
        guard let spec = parseQuoted(value) else {
          warnings.append("line \(lineNo): \(key) must be a quoted string")
          continue
        }
        if spec.isEmpty {
          config.groupJump = nil
        } else {
          do {
            config.groupJump = try parseModifiers(spec)
          } catch {
            warnings.append("line \(lineNo): invalid modifiers '\(spec)' for group_jump")
          }
        }
        continue
      }
      guard let action = HotkeyAction(rawValue: key) else {
        warnings.append("line \(lineNo): unknown key binding '\(key)'")
        continue
      }
      guard let spec = parseQuoted(value) else {
        warnings.append("line \(lineNo): \(key) must be a quoted string")
        continue
      }
      do {
        config.keys[action] = try parseKeyChord(spec)
      } catch {
        warnings.append("line \(lineNo): invalid chord '\(spec)' for \(key)")
      }
    case "ui":
      switch key {
      case "switch_popup", "key_hints", "jump_labels", "hold_to_switch", "single_group_name", "mode_badge":
        guard value == "true" || value == "false" else {
          warnings.append("line \(lineNo): \(key) must be true or false")
          continue
        }
        let flag = value == "true"
        switch key {
        case "switch_popup": config.ui.switchPopup = flag
        case "key_hints": config.ui.keyHints = flag
        case "jump_labels": config.ui.jumpLabels = flag
        case "single_group_name": config.ui.singleGroupName = flag
        case "mode_badge": config.ui.modeBadge = flag
        default: config.ui.holdToSwitch = flag
        }
      case "layout":
        guard let spec = parseQuoted(value), let layout = OverlayLayout(rawValue: spec) else {
          warnings.append("line \(lineNo): layout must be \"columns\", \"list\" or \"strip\"")
          continue
        }
        config.ui.layout = layout
      case "overlay_screen":
        guard let spec = parseQuoted(value), let screen = OverlayScreen(rawValue: spec) else {
          warnings.append("line \(lineNo): overlay_screen must be \"focused\" or \"mouse\"")
          continue
        }
        config.ui.overlayScreen = screen
      case "windowless":
        guard let spec = parseQuoted(value), let action = WindowlessAction(rawValue: spec) else {
          warnings.append("line \(lineNo): windowless must be \"activate\" or \"reopen\"")
          continue
        }
        config.ui.windowless = action
      default:
        warnings.append("line \(lineNo): unknown setting '\(key)'")
      }
    default:
      continue  // already warned about the section header
    }
  }
  return (config, warnings)
}

public func defaultConfigText() -> String {
  """
  # Jumplist configuration

  # Named groups, in order. "other" is reserved for ungrouped apps.
  groups = []

  [keys]
  overlay       = "alt-tab"
  next_in_group = "alt-]"
  prev_in_group = "alt-["
  next_group    = "alt-}"
  prev_group    = "alt-{"
  last          = "alt-`"

  """
}

private func groupsArrayLiteral(_ groups: [String]) -> String {
  let items = groups.map { name in
    "\"" + name.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
  }
  return "[" + items.joined(separator: ", ") + "]"
}

/// Rewrites the top-level `groups` array (single- or multi-line) as one line listing `groups`,
/// keeping everything else, including a trailing comment on the closing line. Inserts a
/// `groups` line before the first section when there is none. Returns nil, and never adds a
/// second `groups` key, when an existing one cannot be rewritten safely (e.g. no closing `]`).
public func updatingGroups(in text: String, to groups: [String]) -> String? {
  let literal = groupsArrayLiteral(groups)
  var lines = text.components(separatedBy: "\n")
  var firstSection: Int?
  for (i, raw) in lines.enumerated() {
    let trimmed = stripComment(raw).trimmingCharacters(in: .whitespaces)
    if isSectionHeader(trimmed) { firstSection = i; break }
    guard let (key, _) = splitAssignment(trimmed), key == "groups" else { continue }
    guard let span = arraySpan(in: lines, startLine: i) else { return nil }
    let head = String(Array(lines[span.startLine])[..<span.open])
    let tail = String(Array(lines[span.endLine])[(span.close + 1)...])
    lines.replaceSubrange(span.startLine...span.endLine, with: [head + literal + tail])
    return lines.joined(separator: "\n")
  }
  let newLine = "groups = \(literal)"
  if let s = firstSection {
    lines.insert(contentsOf: [newLine, ""], at: s)
    return lines.joined(separator: "\n")
  }
  var out = text
  if !out.isEmpty && !out.hasSuffix("\n") { out += "\n" }
  return out + newLine + "\n"
}

/// Sets `key = value` in `[section]`, touching nothing else. `value` is the raw TOML value
/// (already quoted where needed). An existing key keeps its spacing and trailing comment; a
/// missing key is added after the section's last non-blank line; a missing section is
/// appended at the end of the file.
public func updatingSetting(in text: String, section: String, key: String, value: String) -> String {
  var lines = text.components(separatedBy: "\n")
  var current = ""
  var sectionStart: Int?
  var sectionEnd = lines.count
  var hitNextHeader = false
  var lastMatch: Int?
  for (i, raw) in lines.enumerated() {
    let code = stripComment(raw).trimmingCharacters(in: .whitespaces)
    if isSectionHeader(code) {
      if current == section, sectionStart != nil { sectionEnd = i; hitNextHeader = true; break }
      current = String(code.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
      if current == section { sectionStart = i }
      continue
    }
    guard current == section, sectionStart != nil else { continue }
    // The last match wins, as in `parseConfig`.
    if let (k, _) = splitAssignment(code), k == key { lastMatch = i }
  }
  if let i = lastMatch {
    let raw = lines[i]
    let stripped = stripComment(raw)
    let comment = String(raw.dropFirst(stripped.count))
    let gap = String(stripped.dropFirst(stripped.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression).count))
    let eq = raw.firstIndex(of: "=")!
    let afterEq = raw[raw.index(after: eq)...]
    let ws = String(afterEq.prefix { $0 == " " || $0 == "\t" })
    lines[i] = String(raw[...eq]) + ws + value + gap + comment
    return lines.joined(separator: "\n")
  }
  if let start = sectionStart {
    var end = sectionEnd
    if hitNextHeader {
      // Comment-only lines directly above the next header belong to that header.
      while end - 1 > start, lines[end - 1].trimmingCharacters(in: .whitespaces).hasPrefix("#") { end -= 1 }
    }
    var at = end - 1
    while at > start, lines[at].trimmingCharacters(in: .whitespaces).isEmpty { at -= 1 }
    lines.insert("\(key) = \(value)", at: at + 1)
    return lines.joined(separator: "\n")
  }
  var out = text
  if !out.isEmpty && !out.hasSuffix("\n") { out += "\n" }
  return out + (out.isEmpty ? "" : "\n") + "[\(section)]\n\(key) = \(value)\n"
}

/// Key codes of the common ⌘ system shortcuts (C V X Z A S W Q T N F P O H M, Tab, Space, `,`).
private let reservedCmdKeyCodes: Set<UInt16> = [8, 9, 7, 6, 0, 1, 13, 12, 17, 45, 3, 35, 31, 4, 46, 48, 49, 43]

/// ⌘⇥, the system app switcher's shortcut.
public let commandTab = KeyChord(keyCode: 48, modifiers: [.cmd])

/// True when the overlay opens with ⌘⇥: the system switcher (⌘⇥, ⌘⇧⇥) must be off meanwhile.
public func ownsCommandTab(_ keys: [HotkeyAction: KeyChord]) -> Bool { keys[.overlay] == commandTab }

/// Why `chord` cannot be bound to `action`, or nil when it is fine.
public func chordProblem(_ chord: KeyChord, for action: HotkeyAction, in keys: [HotkeyAction: KeyChord]) -> String? {
  if chord.modifiers.isDisjoint(with: [.cmd, .alt, .ctrl]) { return "Add ⌘, ⌥ or ⌃" }
  if let other = HotkeyAction.allCases.first(where: { $0 != action && keys[$0] == chord }) {
    return "Already used by \(other.title)"
  }
  // ⌘⇥ may open the overlay: Jumplist then turns the system switcher off (`ownsCommandTab`).
  if action == .overlay, chord == commandTab { return nil }
  if chord.modifiers == [.cmd] || chord.modifiers == [.cmd, .shift], reservedCmdKeyCodes.contains(chord.keyCode) {
    return "Reserved by macOS (\(displayString(chord)))"
  }
  return nil
}

/// `groupJumpProblem`'s one warning (the value still works): ⌃1–9 are macOS desktop shortcuts.
public let groupJumpDesktopClash = "Clashes with macOS desktop shortcuts (⌃1–9)"

/// Why `m` plus a digit 1-9 cannot be the group-jump shortcut, or nil when it is fine.
public func groupJumpProblem(_ m: Set<Modifier>, keys: [HotkeyAction: KeyChord]) -> String? {
  if m.isDisjoint(with: [.cmd, .alt, .ctrl]) { return "Add ⌘, ⌥ or ⌃" }
  let digits = Set(digitKeyCodes1to9.map { KeyChord(keyCode: $0, modifiers: m) })
  if let other = HotkeyAction.allCases.first(where: { keys[$0].map(digits.contains) ?? false }) {
    return "Already used by \(other.title)"
  }
  if m == [.ctrl] { return groupJumpDesktopClash }
  return nil
}

/// The group-jump modifiers the hotkey tap should match: `m` unless it lacks ⌘⌥⌃ or clashes
/// with an action (the ⌃1–9 desktop clash is only a warning, so it stays armed).
public func armedGroupJump(_ m: Set<Modifier>?, keys: [HotkeyAction: KeyChord]) -> Set<Modifier>? {
  guard let m else { return nil }
  let problem = groupJumpProblem(m, keys: keys)
  return problem == nil || problem == groupJumpDesktopClash ? m : nil
}

/// A TOML string value for `text` (a chord or setting written by the app): a literal
/// (single-quoted) string when it contains `"` or `\`, which a basic string would need to
/// escape, else a basic (double-quoted) string. Both forms parse back verbatim.
public func tomlStringValue(_ text: String) -> String {
  text.contains("\"") || text.contains("\\") ? "'\(text)'" : "\"\(text)\""
}
