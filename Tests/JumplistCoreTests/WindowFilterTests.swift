import Testing
@testable import JumplistCore

private func cand(
    hasAX: Bool = true, role: String? = "AXWindow", subrole: String? = "AXStandardWindow",
    width: Double = 800, height: Double = 600, level: Int = 0,
    isMinimized: Bool = false, isFullScreen: Bool = false
) -> WindowCandidate {
    WindowCandidate(hasAX: hasAX, role: role, subrole: subrole, title: "t",
                    width: width, height: height, level: level,
                    isMinimized: isMinimized, isFullScreen: isFullScreen)
}

@Suite struct WindowFilterTests {
    @Test func standardWindowIsSwitchable() {
        #expect(isSwitchable(cand()) == true)
    }
    @Test func chromePopupBubbleRejected() {
        #expect(isSwitchable(cand(subrole: "AXUnknown", width: 300, height: 40)) == false)
    }
    @Test func floatingPanelRejected() {
        #expect(isSwitchable(cand(subrole: "AXFloatingWindow")) == false)
    }
    @Test func tinyOffscreenWindowRejected() {
        #expect(isSwitchable(cand(width: 1, height: 1)) == false)
    }
    @Test func highLevelWindowRejected() {
        #expect(isSwitchable(cand(level: 3)) == false)
    }
    @Test func minimizedWindowAccepted() {
        #expect(isSwitchable(cand(subrole: nil, isMinimized: true)) == true)
    }
    @Test func fullScreenAccepted() {
        #expect(isSwitchable(cand(subrole: "AXUnknown", isFullScreen: true)) == true)
    }
    @Test func unresolvedLargeWindowIsSwitchable() {
        #expect(isSwitchable(cand(hasAX: false, role: nil, subrole: nil, width: 1440, height: 900)) == true)
    }
    @Test func unresolvedSmallWindowRejected() {
        #expect(isSwitchable(cand(hasAX: false, role: nil, subrole: nil, width: 80, height: 80)) == false)
    }

    @Test func completeResolutionDropsUnresolvedStrips() {
        let cands = [
            cand(isFullScreen: true),
            cand(hasAX: false, role: nil, subrole: nil, width: 1512, height: 158),
            cand(),
        ]
        #expect(switchableWindows(cands, resolutionComplete: true) == [0, 2])
    }
    @Test func incompleteResolutionKeepsLargeUnresolved() {
        let cands = [
            cand(),
            cand(hasAX: false, role: nil, subrole: nil, width: 1440, height: 900),
            cand(hasAX: false, role: nil, subrole: nil, width: 80, height: 80),
        ]
        #expect(switchableWindows(cands, resolutionComplete: false) == [0, 1])
    }
}
