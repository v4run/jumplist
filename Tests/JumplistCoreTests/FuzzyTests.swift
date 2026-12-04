import Testing
@testable import JumplistCore

@Test func subsequenceCaseInsensitive() {
    #expect(fuzzyScore("chr", "Google Chrome") != nil)
    #expect(fuzzyScore("xyz", "Chrome") == nil)
}

@Test func prefixBeatsContiguousBeatsScattered() {
    #expect(fuzzyScore("ap", "api")! > fuzzyScore("ap", "staging-api")!)
    #expect(fuzzyScore("ap", "staging-api")! > fuzzyScore("ap", "a-x-p")!)
}

@Test func emptyQueryMatchesAll() { #expect(fuzzyScore("", "anything") == 0) }
