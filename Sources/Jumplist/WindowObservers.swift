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

  /// Per-app callback context; the observer holds it unretained, `attached` keeps it alive.
  private final class Context {
    let pid: Int32
    weak var owner: WindowObservers?
    init(pid: Int32, owner: WindowObservers) {
      self.pid = pid
      self.owner = owner
    }
  }

  /// Called on the observer thread; must return quickly. Set by `start` before the thread runs.
  private var handler: @Sendable (Int32, Event) -> Void = { _, _ in }
  private let log = Logger(subsystem: "local.jumplist.Jumplist", category: "tracker")
  private var runLoop: CFRunLoop?  // written once before `start` returns
  // Observer-thread state.
  private var attached: [Int32: (observer: AXObserver, context: Context)] = [:]
  private var wanted = Set<Int32>()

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
      guard let entry = attached.removeValue(forKey: pid), let runLoop else { return }
      CFRunLoopRemoveSource(runLoop, AXObserverGetRunLoopSource(entry.observer), .defaultMode)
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
      context.owner?.deliver(pid: context.pid, notification: notification as String, element: element)
    }, &created)
    var ok = err == .success && created != nil
    let context = Context(pid: pid, owner: self)
    if ok, let observer = created {
      let app = AXUIElementCreateApplication(pid)
      AXUIElementSetMessagingTimeout(app, 0.25)
      let refcon = Unmanaged.passUnretained(context).toOpaque()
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
        attached[pid] = (observer, context)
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
  private func deliver(pid: Int32, notification: String, element: AXUIElement) {
    log.debug("ax \(notification, privacy: .public) pid \(pid)")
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
  private var publish: (@Sendable ([Int32: [TrackedWindow]], Duration) -> Void)?
  /// PIDs whose last flush failed and were re-queued (retried once).
  private var retried = Set<Int32>()
  private let log = Logger(subsystem: "local.jumplist.Jumplist", category: "tracker")
  /// Trailing re-checks after events where the window may not be ready yet (just created,
  /// app just launched or activated, observer just attached).
  static let followUps: [DispatchTimeInterval] = [.milliseconds(250), .seconds(1)]

  /// Sets where results go. Runs on `queue`, so it lands before any later request's flush.
  func setPublisher(_ publish: @escaping @Sendable ([Int32: [TrackedWindow]], Duration) -> Void) {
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
