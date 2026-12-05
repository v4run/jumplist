/// Facts about a window gathered from AX and SkyLight, used to decide
/// whether it belongs in the switcher. Pure data; no AppKit dependency.
public struct WindowCandidate: Sendable, Equatable {
    public var hasAX: Bool            // resolved to an AX element
    public var role: String?          // kAXRoleAttribute
    public var subrole: String?       // kAXSubroleAttribute
    public var title: String?
    public var width: Double, height: Double
    public var level: Int             // CGWindowLevel (kCGWindowLayer)
    public var isMinimized: Bool
    public var isFullScreen: Bool     // "AXFullScreen"

    public init(hasAX: Bool, role: String?, subrole: String?, title: String?,
                width: Double, height: Double, level: Int,
                isMinimized: Bool, isFullScreen: Bool) {
        self.hasAX = hasAX
        self.role = role
        self.subrole = subrole
        self.title = title
        self.width = width
        self.height = height
        self.level = level
        self.isMinimized = isMinimized
        self.isFullScreen = isFullScreen
    }
}

public func isSwitchable(_ c: WindowCandidate) -> Bool {
    let bigEnough = c.width >= 100 && c.height >= 100
    guard c.hasAX else { return c.level == 0 && bigEnough }
    if c.isMinimized { return c.role == nil || c.role == "AXWindow" }
    guard c.level == 0, bigEnough, c.role == "AXWindow" else { return false }
    return c.isFullScreen || c.subrole == "AXStandardWindow" || c.subrole == "AXDialog"
}
