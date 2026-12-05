import ApplicationServices
import Foundation
import os

/// An AX element handed from the observer thread to a background queue.
struct ElementBox: @unchecked Sendable {  // AXUIElement is an immutable CF handle
  let element: AXUIElement
}

/// Owns every per-app `AXObserver` on one dedicated thread with its own CFRunLoop. All mutable
/// state is touched only on that thread (blocks are scheduled onto its run loop), so observer
/// callbacks and add/remove never race. Callbacks do no AX work: they hand off via `handler`.
///
/// Each app's observer watches the application element (window created, focus, hidden/shown,
/// plus destroyed/retitled/minimized as delivered there) and, AltTab-style, every listed window
/// element (destroyed, retitled, minimized, deminiaturized), since apps don't reliably deliver
/// window events to the application element. App-level title changes are handled only for
/// listed windows: some apps (Chrome) send them for web-content descendants.
final class WindowObservers: @unchecked Sendable {
  enum Event: Sendable {
    /// The app's window list may have changed (destroyed, retitled, minimized, hidden/shown).
    case windows
    /// A window was created; it may not be resolvable or switchable yet.
    case windowCreated
    /// The observer attached on its retry; windows and focus may have changed while unobserved.
    case attached
    /// The app's focused window changed to this element.
    case focus(ElementBox)
  }

  private static let notifications: [String] = [
    kAXWindowCreatedNotification, kAXUIElementDestroyedNotification, kAXTitleChangedNotification,
    kAXWindowMiniaturizedNotification, kAXWindowDeminiaturizedNotification,
    kAXFocusedWindowChangedNotification, kAXApplicationHiddenNotification,
    kAXApplicationShownNotification,
  ]
  /// Registered on each listed window element.
  private static let windowNotifications: [String] = [
    kAXUIElementDestroyedNotification, kAXTitleChangedNotification,
    kAXWindowMiniaturizedNotification, kAXWindowDeminiaturizedNotification,
    kAXWindowMovedNotification, kAXWindowResizedNotification,  // keep cached frames (screen choice) fresh
  ]

  /// Per-app callback context; the observer holds it unretained, `attached` keeps it alive.
  /// `perWindow` tells a window-element registration from the application-element one.
  private final class Context {
    let pid: Int32
    let perWindow: Bool
    weak var owner: WindowObservers?
    init(pid: Int32, perWindow: Bool, owner: WindowObservers) {
      self.pid = pid
      self.perWindow = perWindow
      self.owner = owner
    }
  }

  private struct Attachment {
    let observer: AXObserver
    let appContext: Context
    let windowContext: Context
  }

  /// Called on the observer thread; must return quickly. Set by `start` before the thread runs.
  private var handler: @Sendable (Int32, Event) -> Void = { _, _ in }
  private let log = Logger(subsystem: "local.jumplist.Jumplist", category: "tracker")
  private var runLoop: CFRunLoop?  // written once before `start` returns
  // Observer-thread state.
  private var attached: [Int32: Attachment] = [:]
  private var wanted = Set<Int32>()
  /// Per app: the listed windows (from the last publish) and the ones registered per window.
  private var listedWindows: [Int32: [UInt32: AXUIElement]] = [:]
  private var registeredWindows: [Int32: [UInt32: AXUIElement]] = [:]

  /// Spawns the observer thread and waits until its run loop exists.
  func start(handler: @escaping @Sendable (Int32, Event) -> Void) {
    guard runLoop == nil else { return }
    self.handler = handler
    let ready = DispatchSemaphore(value: 0)
    let thread = Thread { [self] in
      runLoop = CFRunLoopGetCurrent()
      // A far-future timer keeps CFRunLoopRun from returning while no observer is attached.
      let keepAlive = CFRunLoopTimerCreateWithHandler(nil, .greatestFiniteMagnitude, 0, 0, 0) { _ in }
      CFRunLoopAddTimer(CFRunLoopGetCurrent(), keepAlive, .defaultMode)
      ready.signal()
      CFRunLoopRun()
    }
    thread.name = "jumplist.ax-observers"
    thread.qualityOfService = .userInitiated
    thread.start()
    ready.wait()
  }

  /// Observes `pid`'s windows. If the app isn't ready (observer or registration fails), retries
  /// once after ~1 s; after that, activation and Space-change re-syncs keep it current.
  func add(pid: Int32) {
    perform { [self] in
      wanted.insert(pid)
      attach(pid: pid, retryOnFailure: true)
    }
  }

  /// Stops observing `pid` (app terminated). Releases its observer and context.
  func remove(pid: Int32) {
    perform { [self] in
      wanted.remove(pid)
      listedWindows[pid] = nil
      registeredWindows[pid] = nil
      guard let entry = attached.removeValue(forKey: pid), let runLoop else { return }
      CFRunLoopRemoveSource(runLoop, AXObserverGetRunLoopSource(entry.observer), .defaultMode)
    }
  }

  /// The windows `pid` lists now (each with an AX element). Registers per-window notifications
  /// for new ones and removes them for windows no longer listed. Before the app's observer is
  /// attached this only records the list; the next publish after attaching registers them.
  func watchWindows(pid: Int32, _ windows: [(UInt32, ElementBox)]) {
    perform { [self] in
      guard wanted.contains(pid) else { return }
      var listed: [UInt32: AXUIElement] = [:]
      for (id, box) in windows { listed[id] = box.element }
      listedWindows[pid] = listed
      guard let entry = attached[pid] else { return }
      var registered = registeredWindows[pid] ?? [:]
      for (id, element) in registered where listed[id] == nil {
        for name in Self.windowNotifications {
          AXObserverRemoveNotification(entry.observer, element, name as CFString)
        }
        registered[id] = nil
      }
      let refcon = Unmanaged.passUnretained(entry.windowContext).toOpaque()
      for (id, element) in listed where registered[id] == nil {
        var ok = true
        for name in Self.windowNotifications {
          let e = AXObserverAddNotification(entry.observer, element, name as CFString, refcon)
          if e != .success && e != .notificationAlreadyRegistered && e != .notificationUnsupported {
            ok = false
            break
          }
        }
        if ok {
          registered[id] = element
        } else {  // not answering: undo, and retry at the next publish
          for name in Self.windowNotifications {
            AXObserverRemoveNotification(entry.observer, element, name as CFString)
          }
        }
      }
      if registered.count != registeredWindows[pid]?.count ?? 0 {
        log.debug("pid \(pid): \(registered.count) window(s) observed")
      }
      registeredWindows[pid] = registered
    }
  }

  private func perform(_ block: @escaping () -> Void) {
    guard let runLoop else { return }
    CFRunLoopPerformBlock(runLoop, CFRunLoopMode.defaultMode.rawValue, block)
    CFRunLoopWakeUp(runLoop)
  }

  /// Observer thread only.
  private func attach(pid: Int32, retryOnFailure: Bool) {
    guard wanted.contains(pid), attached[pid] == nil, let runLoop else { return }
    var created: AXObserver?
    let err = AXObserverCreate(pid, { _, element, notification, refcon in
      guard let refcon else { return }
      let context = Unmanaged<Context>.fromOpaque(refcon).takeUnretainedValue()
      context.owner?.deliver(
        pid: context.pid, notification: notification as String, element: element,
        perWindow: context.perWindow)
    }, &created)
    var ok = err == .success && created != nil
    let appContext = Context(pid: pid, perWindow: false, owner: self)
    if ok, let observer = created {
      let app = AXUIElementCreateApplication(pid)
      AXUIElementSetMessagingTimeout(app, 0.25)
      let refcon = Unmanaged.passUnretained(appContext).toOpaque()
      for name in Self.notifications {
        let e = AXObserverAddNotification(observer, app, name as CFString, refcon)
        // An app may not support a notification; anything else means it isn't answering yet.
        guard e == .success || e == .notificationAlreadyRegistered || e == .notificationUnsupported
        else {
          ok = false
          break
        }
      }
      if ok {
        CFRunLoopAddSource(runLoop, AXObserverGetRunLoopSource(observer), .defaultMode)
        attached[pid] = Attachment(
          observer: observer, appContext: appContext,
          windowContext: Context(pid: pid, perWindow: true, owner: self))
        registeredWindows[pid] = [:]
      }
    }
    if ok {
      if !retryOnFailure {
        log.debug("observer attached for pid \(pid) on retry")
        handler(pid, .attached)
      }
      return
    }
    guard retryOnFailure else {
      log.notice("observer for pid \(pid) failed twice; relying on re-syncs")
      return
    }
    log.debug("observer for pid \(pid) failed; retrying in 1 s")
    DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1) { [self] in
      perform { [self] in attach(pid: pid, retryOnFailure: false) }
    }
  }

  /// Observer thread only (from the AX callback).
  private func deliver(pid: Int32, notification: String, element: AXUIElement, perWindow: Bool) {
    if notification == kAXTitleChangedNotification, !perWindow,
      listedWindows[pid]?.values.contains(where: { CFEqual($0, element) }) != true
    {
      return  // not a listed window (e.g. Chrome web content): no re-enumeration
    }
    log.debug("ax \(notification, privacy: .public) pid \(pid) \(perWindow ? "window" : "app", privacy: .public)")
    if notification == kAXFocusedWindowChangedNotification {
      handler(pid, .focus(ElementBox(element: element)))
    } else if notification == kAXWindowCreatedNotification {
      handler(pid, .windowCreated)
    } else {
      handler(pid, .windows)
    }
  }
}

/// Re-enumerates PIDs on one serial background queue. Coalescing is a fixed delay from the
/// first request (not trailing): a PID runs 50 ms after its first pending request, and requests
/// arriving meanwhile join it. Every flush enumerates all PIDs that are due with one shared
/// WindowServer snapshot. If the snapshot fails, nothing is published (a failed read must not
/// look like "every window closed") and those PIDs are retried once after 500 ms.
final class DebouncedEnumerator: @unchecked Sendable {  // state confined to `queue`
  private let queue = DispatchQueue(label: "local.jumplist.enumerate", qos: .userInitiated)
  private var due: [Int32: DispatchTime] = [:]
  private var publish: (@Sendable ([Int32: AppWindows], Duration) -> Void)?
  /// PIDs whose last flush failed and were re-queued (retried once).
  private var retried = Set<Int32>()
  private let log = Logger(subsystem: "local.jumplist.Jumplist", category: "tracker")
  /// Trailing re-checks after events where the window may not be ready yet (just created,
  /// app just launched or activated, observer just attached).
  static let followUps: [DispatchTimeInterval] = [.milliseconds(250), .seconds(1)]

  /// Sets where results go. Runs on `queue`, so it lands before any later request's flush.
  func setPublisher(_ publish: @escaping @Sendable ([Int32: AppWindows], Duration) -> Void) {
    queue.async { [self] in self.publish = publish }
  }

  /// Enumerates `pids` after `delay`, then again at each of `followUps` (if requested).
  func request(
    _ pids: [Int32], delay: DispatchTimeInterval = .milliseconds(50), followUps: Bool = false
  ) {
    queue.async { [self] in
      schedule(pids, delay: delay)
      guard followUps else { return }
      for f in Self.followUps {
        queue.asyncAfter(deadline: .now() + f) { [self] in schedule(pids, delay: .milliseconds(0)) }
      }
    }
  }

  /// Queue only.
  private func schedule(_ pids: [Int32], delay: DispatchTimeInterval) {
    let when = DispatchTime.now() + delay
    for pid in pids { due[pid] = min(due[pid] ?? when, when) }
    queue.asyncAfter(deadline: when) { [self] in flush() }
  }

  private func flush() {
    let now = DispatchTime.now()
    let ready = due.filter { $0.value <= now }.map(\.key)
    guard !ready.isEmpty else { return }
    for pid in ready { due[pid] = nil }
    let start = ContinuousClock.now
    guard let results = WindowTracker.enumerate(pids: ready) else {
      let retry = ready.filter { retried.insert($0).inserted }
      log.error("WindowServer snapshot failed; keeping cache, retrying \(retry.count) app(s)")
      if !retry.isEmpty { schedule(retry, delay: .milliseconds(500)) }
      return
    }
    retried.removeAll()  // the WindowServer answers again: future failures may retry
    publish?(results, ContinuousClock.now - start)
  }
}

extension Duration {
  var milliseconds: Double {
    Double(components.seconds) * 1000 + Double(components.attoseconds) / 1e15
  }
}
