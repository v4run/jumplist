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

/// Removes a trailing `#` comment, ignoring `#` inside quoted strings.
private func stripComment(_ line: String) -> String {
  var inQuote = false
  var escaped = false
  var out = ""
  for ch in line {
    if inQuote {
      if escaped { escaped = false } else if ch == "\\" { escaped = true } else if ch == "\"" { inQuote = false }
    } else if ch == "\"" {
      inQuote = true
    } else if ch == "#" {
      break
    }
    out.append(ch)
  }
  return out
}

/// Parses `"a", "b"` string-array contents (between the brackets). Returns nil if malformed.
private func parseStringArray(_ body: String) -> [String]? {
  var result: [String] = []
  let chars = Array(body)
  var i = 0
  func skipSpace() { while i < chars.count, chars[i] == " " || chars[i] == "\t" { i += 1 } }
  skipSpace()
  if i == chars.count { return [] }
  while true {
    skipSpace()
    guard i < chars.count, chars[i] == "\"" else { return nil }
    i += 1
    var s = ""
    var closed = false
    while i < chars.count {
      let c = chars[i]
      i += 1
      if c == "\\" {
        guard i < chars.count else { return nil }
        s.append(chars[i]); i += 1
      } else if c == "\"" {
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
  guard value.count >= 2, value.hasPrefix("\""), value.hasSuffix("\"") else { return nil }
  let inner = String(value.dropFirst().dropLast())
  return inner.contains("\"") ? nil : inner
}

private func splitAssignment(_ line: String) -> (key: String, value: String)? {
  guard let eq = line.firstIndex(of: "=") else { return nil }
  let key = line[..<eq].trimmingCharacters(in: .whitespaces)
  let value = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
  return key.isEmpty ? nil : (key, value)
}

public func parseConfig(_ text: String) -> (config: Config, warnings: [String]) {
  var config = Config.defaults
  var warnings: [String] = []
  var section = ""
  for (index, raw) in text.components(separatedBy: "\n").enumerated() {
    let lineNo = index + 1
    let line = stripComment(raw).trimmingCharacters(in: .whitespaces)
    if line.isEmpty { continue }
    if line.hasPrefix("[") && line.hasSuffix("]") && !line.contains("=") {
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
      guard value.hasPrefix("["), value.hasSuffix("]"),
        let names = parseStringArray(String(value.dropFirst().dropLast()))
      else {
        warnings.append("line \(lineNo): groups must be an array of strings")
        continue
      }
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

public func updatingGroups(in text: String, to groups: [String]) -> String {
  let literal = groupsArrayLiteral(groups)
  var lines = text.components(separatedBy: "\n")
  var firstSection: Int?
  for (i, raw) in lines.enumerated() {
    let trimmed = raw.trimmingCharacters(in: .whitespaces)
    if trimmed.hasPrefix("[") && !trimmed.contains("=") { firstSection = i; break }
    guard let (key, _) = splitAssignment(stripComment(raw)), key == "groups" else { continue }
    // Replace from the first "[" after "=" through its matching "]" (quote-aware).
    let chars = Array(raw)
    guard let eq = chars.firstIndex(of: "="), let open = chars[eq...].firstIndex(of: "[") else { continue }
    var inQuote = false, escaped = false
    var close: Int?
    for j in open..<chars.count {
      let c = chars[j]
      if inQuote {
        if escaped { escaped = false } else if c == "\\" { escaped = true } else if c == "\"" { inQuote = false }
      } else if c == "\"" { inQuote = true } else if c == "]" { close = j; break }
    }
    guard let close else { continue }
    lines[i] = String(chars[..<open]) + literal + String(chars[(close + 1)...])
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
