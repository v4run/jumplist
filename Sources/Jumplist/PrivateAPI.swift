import ApplicationServices
import CoreGraphics
import Darwin

/// Private SkyLight / HIServices symbols, resolved once via dlopen/dlsym. Every symbol is optional:
/// a missing one is nil and callers degrade instead of crashing. Signatures follow AltTab
/// (lwouis/alt-tab-macos, src/macos/api-wrappers/SkyLight.framework.swift and
/// ApplicationServices.HIServices.framework.swift).
enum PrivateAPI {
  typealias ConnectionID = UInt32
  typealias SpaceID = UInt64

  typealias AXGetWindowFn = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
  /// Token: pid (4 bytes) + 0 (4) + 0x636f636f "coco" (4) + AXUIElementID (8). Returns +1.
  typealias AXCreateWithRemoteTokenFn = @convention(c) (CFData) -> Unmanaged<AXUIElement>?
  typealias MainConnectionIDFn = @convention(c) () -> ConnectionID
  /// Returns +1 (Copy rule).
  typealias CopyManagedDisplaySpacesFn = @convention(c) (ConnectionID) -> Unmanaged<CFArray>?
  /// (cid, owner, spaces, options, setTags, clearTags); returns +1 (Copy rule).
  typealias CopyWindowsWithOptionsAndTagsFn = @convention(c) (
    ConnectionID, Int, CFArray, Int, UnsafeMutablePointer<Int>, UnsafeMutablePointer<Int>
  ) -> Unmanaged<CFArray>?
  typealias SetFrontProcessFn = @convention(c) (
    UnsafeMutablePointer<ProcessSerialNumber>, CGWindowID, UInt32
  ) -> CGError
  typealias PostEventRecordToFn = @convention(c) (
    UnsafeMutablePointer<ProcessSerialNumber>, UnsafeMutablePointer<UInt8>
  ) -> CGError
  /// (symbolic hot key id, enabled). Ids: 1 ⌘⇥, 2 ⌘⇧⇥ (AltTab's CGSSymbolicHotKey).
  typealias SetSymbolicHotKeyEnabledFn = @convention(c) (Int, Bool) -> CGError
  // Resolved via dlsym to avoid the deprecation warning on the public declaration.
  typealias GetProcessForPIDFn = @convention(c) (
    pid_t, UnsafeMutablePointer<ProcessSerialNumber>
  ) -> OSStatus

  // Handles are fetched per lookup (dlopen of a loaded image is a refcount bump) so no
  // non-Sendable pointer is stored; each symbol is resolved once by its `static let`.
  private static func sky<T>(_ name: String, _: T.Type) -> T? {
    guard let h = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
      let p = dlsym(h, name)
    else { return nil }
    return unsafeBitCast(p, to: T.self)
  }

  private static func global<T>(_ name: String, _: T.Type) -> T? {
    guard let p = dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) else { return nil }  // RTLD_DEFAULT
    return unsafeBitCast(p, to: T.self)
  }

  static let axGetWindow = global("_AXUIElementGetWindow", AXGetWindowFn.self)
  static let axCreateWithRemoteToken = global(
    "_AXUIElementCreateWithRemoteToken", AXCreateWithRemoteTokenFn.self)
  static let getProcessForPID = global("GetProcessForPID", GetProcessForPIDFn.self)
  static let mainConnectionID = sky("SLSMainConnectionID", MainConnectionIDFn.self)
  static let copyManagedDisplaySpaces = sky(
    "SLSCopyManagedDisplaySpaces", CopyManagedDisplaySpacesFn.self)
  static let copyWindowsWithOptionsAndTags = sky(
    "SLSCopyWindowsWithOptionsAndTags", CopyWindowsWithOptionsAndTagsFn.self)
  static let setFrontProcess = sky("_SLPSSetFrontProcessWithOptions", SetFrontProcessFn.self)
  static let postEventRecordTo = sky("SLPSPostEventRecordTo", PostEventRecordToFn.self)
  static let setSymbolicHotKeyEnabled =
    global("CGSSetSymbolicHotKeyEnabled", SetSymbolicHotKeyEnabledFn.self)
    ?? sky("SLSSetSymbolicHotKeyEnabled", SetSymbolicHotKeyEnabledFn.self)
}
