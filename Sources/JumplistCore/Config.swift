import Foundation

public enum HotkeyAction: String, CaseIterable, Sendable {
  case overlay
  case nextInGroup = "next_in_group"
  case prevInGroup = "prev_in_group"
  case nextGroup = "next_group"
  case prevGroup = "prev_group"
  case last
}

public struct Config: Equatable, Sendable {
  public var keys: [HotkeyAction: KeyChord]
  public var groups: [String]

  public static let defaults = Config(
    keys: [
      .overlay: KeyChord(keyCode: 48, modifiers: [.alt]),
      .nextInGroup: KeyChord(keyCode: 30, modifiers: [.alt]),
      .prevInGroup: KeyChord(keyCode: 33, modifiers: [.alt]),
      .nextGroup: KeyChord(keyCode: 30, modifiers: [.alt, .shift]),
      .prevGroup: KeyChord(keyCode: 33, modifiers: [.alt, .shift]),
      .last: KeyChord(keyCode: 50, modifiers: [.alt]),
    ],
    groups: []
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
      if section != "keys" { warnings.append("line \(lineNo): unknown section [\(section)]") }
      continue
    }
    guard let (key, value) = splitAssignment(line) else {
      warnings.append("line \(lineNo): cannot parse '\(line)'")
      continue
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
