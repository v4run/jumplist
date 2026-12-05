import Foundation

/// Identifies one switchable item: a window of a process, or the process itself when `windowID` is nil.
public struct WindowKey: Hashable, Sendable, Comparable {
    public var pid: Int32
    public var windowID: UInt32?

    public init(pid: Int32, windowID: UInt32? = nil) {
        self.pid = pid
        self.windowID = windowID
    }

    /// Orders by pid, then window ID with the windowless key first.
    public static func < (a: WindowKey, b: WindowKey) -> Bool {
        if a.pid != b.pid { return a.pid < b.pid }
        switch (a.windowID, b.windowID) {
        case let (x?, y?): return x < y
        case (nil, .some): return true
        default: return false
        }
    }
}
