import ApplicationServices
import CoreGraphics
import Foundation
import JumplistCore

/// One switchable window of a process.
struct TrackedWindow: @unchecked Sendable {  // AXUIElement is an immutable CF handle
  var key: WindowKey
  var element: AXUIElement?
  var title: String?
  var isMinimized: Bool
  var isFullScreen: Bool
}

enum WindowTracker {
  private static let axTimeout: Float = 0.25
  /// Wall-clock budget for one app's remote-token scan.
  private static let scanBudget: Duration = .milliseconds(250)

  /// Switchable windows of `pid` across all Spaces (including full-screen and minimized).
  /// Blocking (WindowServer + AX IPC): never call on the main thread. Returns `[]` when no window
  /// passes `isSwitchable`; the caller then shows the windowless `(pid, nil)` app item.
  /// Windows left without an AX element are kept only when resolution was incomplete (AX failed,
  /// a symbol is missing, or the scan hit its budget); see `switchableWindows`.
  nonisolated static func enumerate(pid: Int32) -> [TrackedWindow] {
    let cgWindows = windowServerWindows(pid: pid)
    guard !cgWindows.isEmpty else { return [] }
    let wanted = Set(cgWindows.map(\.id))

    let (published, axAnswered) = axWindows(pid: pid, wanted: wanted)
    var elements = published
    var resolutionComplete = axAnswered
    let unresolved = wanted.subtracting(elements.keys)
    if !unresolved.isEmpty {
      let (found, scanComplete) = remoteTokenWindows(pid: pid, wanted: unresolved)
      elements.merge(found) { a, _ in a }
      resolutionComplete = resolutionComplete && scanComplete
    }

    let candidates = cgWindows.map { w -> WindowCandidate in
      var c = WindowCandidate(
        hasAX: false, role: nil, subrole: nil, title: nil,
        width: w.bounds.width, height: w.bounds.height, level: w.layer,
        isMinimized: false, isFullScreen: false)
      if let el = elements[w.id] {
        c.hasAX = true
        c.role = string(el, kAXRoleAttribute)
        c.subrole = string(el, kAXSubroleAttribute)
        c.title = string(el, kAXTitleAttribute)
        c.isMinimized = bool(el, kAXMinimizedAttribute)
        c.isFullScreen = bool(el, "AXFullScreen")
      }
      return c
    }
    return switchableWindows(candidates, resolutionComplete: resolutionComplete).map { i in
      let id = cgWindows[i].id
      return TrackedWindow(
        key: WindowKey(pid: pid, windowID: id), element: elements[id], title: candidates[i].title,
        isMinimized: candidates[i].isMinimized, isFullScreen: candidates[i].isFullScreen)
    }
  }

  // MARK: - WindowServer

  private struct CGWindow {
    var id: UInt32
    var bounds: CGRect
    var layer: Int
  }

  /// Window IDs of `pid` on every Space, in WindowServer order, with bounds and layer.
  /// Reads only kCGWindowNumber/OwnerPID/Bounds/Layer (no kCGWindowName: no Screen Recording).
  private static func windowServerWindows(pid: Int32) -> [CGWindow] {
    let ids = allSpaceWindowIDs()
    guard !ids.isEmpty else { return [] }
    var pointers = ids.map { UnsafeRawPointer(bitPattern: UInt($0)) }
    let array = pointers.withUnsafeMutableBufferPointer {
      CFArrayCreate(nil, $0.baseAddress, $0.count, nil)
    }
    guard let array,
      let descriptions = CGWindowListCreateDescriptionFromArray(array) as? [[CFString: Any]]
    else { return [] }
    var seen = Set<UInt32>()
    var out: [CGWindow] = []
    for d in descriptions {
      guard (d[kCGWindowOwnerPID] as? NSNumber)?.int32Value == pid,
        let id = (d[kCGWindowNumber] as? NSNumber)?.uint32Value, seen.insert(id).inserted,
        let bdict = d[kCGWindowBounds] as? NSDictionary,
        let bounds = CGRect(dictionaryRepresentation: bdict)
      else { continue }
      out.append(CGWindow(id: id, bounds: bounds, layer: (d[kCGWindowLayer] as? NSNumber)?.intValue ?? 0))
    }
    return out
  }

  /// Every window ID on every managed Space (all displays, including full-screen Spaces), via
  /// SLSCopyManagedDisplaySpaces + SLSCopyWindowsWithOptionsAndTags with AltTab's options
  /// (screenSaverLevel1000 | invisible1 | invisible2, so minimized windows are included).
  /// Falls back to the current Space's on-screen list when the private symbols are missing.
  private static func allSpaceWindowIDs() -> [UInt32] {
    guard let cidFn = PrivateAPI.mainConnectionID,
      let spacesFn = PrivateAPI.copyManagedDisplaySpaces,
      let windowsFn = PrivateAPI.copyWindowsWithOptionsAndTags
    else { return currentSpaceWindowIDs() }
    let cid = cidFn()
    guard let displays = spacesFn(cid)?.takeRetainedValue() as? [NSDictionary] else {
      return currentSpaceWindowIDs()
    }
    let spaceIDs: [NSNumber] = displays.flatMap { display -> [NSNumber] in
      ((display["Spaces"] as? [NSDictionary]) ?? []).compactMap { $0["id64"] as? NSNumber }
    }
    guard !spaceIDs.isEmpty else { return currentSpaceWindowIDs() }
    var setTags = 0
    var clearTags = 0
    let options = (1 << 1) | (1 << 0) | (1 << 2)
    guard
      let ids = windowsFn(cid, 0, spaceIDs as CFArray, options, &setTags, &clearTags)?
        .takeRetainedValue() as? [NSNumber]
    else { return currentSpaceWindowIDs() }
    return ids.map(\.uint32Value)
  }

  private static func currentSpaceWindowIDs() -> [UInt32] {
    guard
      let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        as? [[CFString: Any]]
    else { return [] }
    return list.compactMap { ($0[kCGWindowNumber] as? NSNumber)?.uint32Value }
  }

  // MARK: - Accessibility

  /// Current-Space (and minimized) windows the app publishes in kAXWindowsAttribute, and whether
  /// the app answered (false when not trusted, unresponsive, or `axGetWindow` is missing).
  private static func axWindows(pid: Int32, wanted: Set<UInt32>) -> ([UInt32: AXUIElement], Bool) {
    guard let getWindow = PrivateAPI.axGetWindow else { return ([:], false) }
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, axTimeout)
    var v: CFTypeRef?
    guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &v) == .success,
      let windows = v as? [AXUIElement]
    else { return ([:], false) }
    var out: [UInt32: AXUIElement] = [:]
    for w in windows {
      AXUIElementSetMessagingTimeout(w, axTimeout)
      var wid: CGWindowID = 0
      guard getWindow(w, &wid) == .success, wanted.contains(wid), out[wid] == nil else { continue }
      out[wid] = w
    }
    return (out, true)
  }

  /// Windows the app omits from kAXWindows (other Spaces, full-screen Spaces), found by building
  /// elements from remote tokens (AltTab's layout: pid(4) + 0(4) + 0x636f636f(4) + elementID(8))
  /// for element IDs 0..<1000, stopping once every wanted ID is matched. `_AXUIElementGetWindow`
  /// on a descendant returns its containing window's ID, so only AXWindow roots count.
  /// The Bool is true when the scan finished (all matched, or every ID tried) within `scanBudget`
  /// without the app failing to answer; false when a symbol is missing, the budget ran out, or
  /// AX returned kAXErrorCannotComplete.
  private static func remoteTokenWindows(pid: Int32, wanted: Set<UInt32>) -> ([UInt32: AXUIElement], Bool) {
    guard let create = PrivateAPI.axCreateWithRemoteToken, let getWindow = PrivateAPI.axGetWindow,
      let token = CFDataCreateMutable(kCFAllocatorDefault, 20)
    else { return ([:], false) }
    CFDataSetLength(token, 20)
    guard let bytes = CFDataGetMutableBytePtr(token) else { return ([:], false) }
    memset(bytes, 0, 20)
    var pidField = pid
    memcpy(bytes, &pidField, 4)
    var magic = Int32(0x636f_636f)
    memcpy(bytes + 8, &magic, 4)

    var remaining = wanted
    var out: [UInt32: AXUIElement] = [:]
    let deadline = ContinuousClock.now + scanBudget
    for elementID in UInt64(0)..<1000 {
      if ContinuousClock.now >= deadline { return (out, false) }
      var idField = elementID
      memcpy(bytes + 12, &idField, 8)
      guard let el = create(token)?.takeRetainedValue() else { continue }
      AXUIElementSetMessagingTimeout(el, axTimeout)
      var wid: CGWindowID = 0
      let err = getWindow(el, &wid)
      if err == .cannotComplete { return (out, false) }  // app not answering
      guard err == .success, remaining.contains(wid),
        string(el, kAXRoleAttribute) == kAXWindowRole
      else { continue }
      out[wid] = el
      remaining.remove(wid)
      if remaining.isEmpty { break }
    }
    return (out, true)
  }

  private static func string(_ el: AXUIElement, _ attr: String) -> String? {
    var v: CFTypeRef?
    guard AXUIElementCopyAttributeValue(el, attr as CFString, &v) == .success else { return nil }
    return v as? String
  }

  private static func bool(_ el: AXUIElement, _ attr: String) -> Bool {
    var v: CFTypeRef?
    guard AXUIElementCopyAttributeValue(el, attr as CFString, &v) == .success else { return false }
    return (v as? Bool) ?? false
  }
}
