public enum Modifier: String, Hashable, CaseIterable, Sendable { case cmd, alt, ctrl, shift }

public struct KeyChord: Hashable, Sendable {
  public var keyCode: UInt16
  public var modifiers: Set<Modifier>
  public init(keyCode: UInt16, modifiers: Set<Modifier>) {
    self.keyCode = keyCode
    self.modifiers = modifiers
  }
}

public enum KeyChordError: Error, Equatable {
  case empty
  case unknownKey(String)
  case unknownModifier(String)
}

private let modifierNames: [String: Modifier] = [
  "cmd": .cmd, "command": .cmd,
  "alt": .alt, "opt": .alt, "option": .alt,
  "ctrl": .ctrl, "control": .ctrl,
  "shift": .shift,
]

// US-ANSI virtual key codes.
private let keyCodes: [String: UInt16] = [
  "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9,
  "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17,
  "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "9": 25, "7": 26, "8": 28, "0": 29,
  "o": 31, "u": 32, "i": 34, "p": 35, "l": 37, "j": 38, "k": 40, "n": 45, "m": 46,
  "tab": 48, "space": 49, "return": 36, "escape": 53,
  "`": 50, "-": 27, "=": 24, "[": 33, "]": 30, "\\": 42, ";": 41, "'": 39,
  ",": 43, ".": 47, "/": 44,
]

private let shiftedBase: [String: String] = [
  "~": "`", "_": "-", "+": "=", "{": "[", "}": "]", "|": "\\",
  ":": ";", "\"": "'", "<": ",", ">": ".", "?": "/",
]

public func parseKeyChord(_ s: String) throws -> KeyChord {
  if s.isEmpty { throw KeyChordError.empty }
  // Split on "-" only when followed by more text, so "alt--" keeps "-" as the key.
  var parts: [String] = []
  var current = ""
  let chars = Array(s)
  for (i, ch) in chars.enumerated() {
    if ch == "-" && i < chars.count - 1 {
      parts.append(current)
      current = ""
    } else {
      current.append(ch)
    }
  }
  parts.append(current)

  var modifiers: Set<Modifier> = []
  for name in parts.dropLast() {
    guard let m = modifierNames[name.lowercased()] else { throw KeyChordError.unknownModifier(name) }
    modifiers.insert(m)
  }
  let key = parts[parts.count - 1]
  if key.isEmpty { throw KeyChordError.empty }
  let lower = key.lowercased()
  if let code = keyCodes[lower] { return KeyChord(keyCode: code, modifiers: modifiers) }
  if let base = shiftedBase[key], let code = keyCodes[base] {
    modifiers.insert(.shift)
    return KeyChord(keyCode: code, modifiers: modifiers)
  }
  throw KeyChordError.unknownKey(key)
}

private let keyNames: [UInt16: String] = {
  var m: [UInt16: String] = [:]
  for (name, code) in keyCodes { m[code] = name }
  return m
}()

private let shiftedForBase: [String: String] = {
  var m: [String: String] = [:]
  for (shifted, base) in shiftedBase { m[base] = shifted }
  return m
}()

/// Inverse of `parseKeyChord`. Modifiers are written `cmd-alt-ctrl-shift`, then the key.
/// Shift on a punctuation key is written as the shifted character (`alt-}`), which parses
/// back to the same chord. Returns nil for a key code with no name.
public func formatKeyChord(_ chord: KeyChord) -> String? {
  guard var key = keyNames[chord.keyCode] else { return nil }
  var mods = chord.modifiers
  if mods.contains(.shift), let shifted = shiftedForBase[key] {
    key = shifted
    mods.remove(.shift)
  }
  let order: [Modifier] = [.cmd, .alt, .ctrl, .shift]
  return (order.filter { mods.contains($0) }.map(\.rawValue) + [key]).joined(separator: "-")
}

/// macOS-style display: modifiers in ⌃⌥⇧⌘ order, then the key. Shifted punctuation is shown
/// as ⇧ plus the physical key (`alt-}` is `⌥⇧]`), matching how the parser models it
/// (key code of `]` with Shift) and how menus render key-code bindings.
public func displayString(_ chord: KeyChord) -> String {
  var out = ""
  if chord.modifiers.contains(.ctrl) { out += "⌃" }
  if chord.modifiers.contains(.alt) { out += "⌥" }
  if chord.modifiers.contains(.shift) { out += "⇧" }
  if chord.modifiers.contains(.cmd) { out += "⌘" }
  switch keyNames[chord.keyCode] {
  case "tab": out += "⇥"
  case "space": out += "Space"
  case "return": out += "⏎"
  case "escape": out += "⎋"
  case let name?: out += name.uppercased()
  case nil: out += "?"
  }
  return out
}

/// Parses a modifiers-only spec such as `ctrl-alt`. An empty spec throws `.empty`; any
/// component that is not a modifier name (including a key) throws `.unknownModifier`.
public func parseModifiers(_ s: String) throws -> Set<Modifier> {
  if s.isEmpty { throw KeyChordError.empty }
  var out: Set<Modifier> = []
  for name in s.split(separator: "-", omittingEmptySubsequences: false) {
    guard let m = modifierNames[name.lowercased()] else { throw KeyChordError.unknownModifier(String(name)) }
    out.insert(m)
  }
  return out
}

/// Inverse of `parseModifiers`, in the order `cmd-alt-ctrl-shift`.
public func formatModifiers(_ m: Set<Modifier>) -> String {
  let order: [Modifier] = [.cmd, .alt, .ctrl, .shift]
  return order.filter { m.contains($0) }.map(\.rawValue).joined(separator: "-")
}

/// US-ANSI key codes of the digits 1 through 9, in order (index 0 is "1").
public let digitKeyCodes1to9: [UInt16] = (1...9).compactMap { keyCodes[String($0)] }
