import Foundation

public enum OverlayKey: Equatable, Sendable {
    case char(Character), enter, escape, backspace, tab, up, down, left, right, ctrlN, ctrlP
    /// ⇧⇥ and ⇧⏎.
    case backtab, shiftEnter
    /// Text fields: delete the previous word / clear the field.
    case ctrlW, ctrlU
    /// Tag list: delete the highlighted group.
    case ctrlD
}

public func overlayKey(keyCode: UInt16, characters: String?, control: Bool, option: Bool = false,
                        shift: Bool = false) -> OverlayKey? {
    if keyCode == 51, option { return .ctrlW }  // ⌥⌫ deletes a word, as in every macOS text field
    switch keyCode {
    case 36, 76: return shift ? .shiftEnter : .enter
    case 53: return .escape
    case 51: return .backspace
    case 48: return shift ? .backtab : .tab
    case 33 where control: return .escape  // ⌃[
    case 126: return .up
    case 125: return .down
    case 123: return .left
    case 124: return .right
    default: break
    }
    if control {
        switch characters {
        case "n": return .ctrlN
        case "p": return .ctrlP
        case "w": return .ctrlW
        case "u": return .ctrlU
        case "d": return .ctrlD
        case "h": return .backspace
        case "c": return .escape
        case "j": return .down
        case "k": return .up
        default: return nil
        }
    }
    guard let ch = characters?.first,
          !ch.unicodeScalars.contains(where: { (0xF700...0xF8FF).contains($0.value) }),
          !ch.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) else {
        return nil
    }
    return .char(ch)
}
