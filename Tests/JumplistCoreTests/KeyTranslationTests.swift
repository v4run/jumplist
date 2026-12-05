import Testing
@testable import JumplistCore

@Test func specials() {
    #expect(overlayKey(keyCode: 36, characters: "\r", control: false) == .enter)
    #expect(overlayKey(keyCode: 53, characters: nil, control: false) == .escape)
    #expect(overlayKey(keyCode: 51, characters: nil, control: false) == .backspace)
    #expect(overlayKey(keyCode: 48, characters: "\t", control: false) == .tab)
    #expect(overlayKey(keyCode: 125, characters: nil, control: false) == .down)
    #expect(overlayKey(keyCode: 45, characters: "n", control: true) == .ctrlN)
    #expect(overlayKey(keyCode: 35, characters: "p", control: true) == .ctrlP)
}

@Test func printableUsesShiftedCharacters() {
    #expect(overlayKey(keyCode: 4, characters: "H", control: false) == .char("H"))
    #expect(overlayKey(keyCode: 21, characters: "$", control: false) == .char("$"))
    #expect(overlayKey(keyCode: 0, characters: nil, control: false) == nil)
}

@Test func readlineEditingKeys() {
    #expect(overlayKey(keyCode: 13, characters: "w", control: true) == .ctrlW)
    #expect(overlayKey(keyCode: 32, characters: "u", control: true) == .ctrlU)
    #expect(overlayKey(keyCode: 4, characters: "h", control: true) == .backspace)
    #expect(overlayKey(keyCode: 51, characters: nil, control: false, option: true) == .ctrlW)
}
