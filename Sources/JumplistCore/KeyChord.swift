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
