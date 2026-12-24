import Foundation
import AppKit
import CoreGraphics

/// Native 60fps continuous smooth-scroll engine for Alfred ("scroll together", "keep scrolling", "faster", "slower", "stop").
/// Runs completely locally via continuous pixel-level `CGEvent` scroll ticks with zero LLM round trips.
public final class SmoothScrollController: @unchecked Sendable {
    public static let shared = SmoothScrollController()

    public enum Direction: Int, Sendable {
        case down = -1
        case up = 1
    }

    private let lock = NSLock()
    private let queue = DispatchQueue(label: "com.fieldsignal.alfred.smoothscroll", qos: .userInteractive)
    private var timer: DispatchSourceTimer?
    private let eventSource = CGEventSource(stateID: .hidSystemState)
    private var _isActive = false
    private var _direction: Direction = .down
    private var _pixelsPerSecond: Double = 210.0
    private var remainder: Double = 0.0
    private var startedAt: CFAbsoluteTime = 0
    private let maxDurationSeconds: Double = 120.0

    private init() {}

    public var isActive: Bool {
        lock.withLock { _isActive }
    }

    /// Ensures the cursor is inside the frontmost app's main window so macOS routes scroll events to it
    /// (instead of scrolling nothing if the pointer is parked on the menu bar, Dock, or Alfred's floating pill).
    private static func ensureCursorInsideFrontWindow() {
        guard let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              frontPID != ProcessInfo.processInfo.processIdentifier else { return }
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return }
        guard let win = list.first(where: {
            ($0[kCGWindowOwnerPID as String] as? pid_t) == frontPID &&
            (($0[kCGWindowLayer as String] as? Int) ?? 1) == 0 &&
            (($0[kCGWindowBounds as String] as? [String: Any]) != nil)
        }),
              let boundsDict = win[kCGWindowBounds as String] as? NSDictionary,
              let rect = CGRect(dictionaryRepresentation: boundsDict),
              rect.width > 120, rect.height > 120 else { return }

        let current = InputInjector.shared.currentMouseLocation()
        let safeInset = rect.insetBy(dx: 24, dy: 64)
        let targetRect = safeInset.isNull || safeInset.isEmpty ? rect : safeInset
        if !targetRect.contains(current) {
            let center = CGPoint(x: rect.midX, y: rect.midY)
            InputInjector.shared.moveMouse(to: center)
        }
    }

    public func start(direction: Direction = .down, pixelsPerSecond: Double? = nil) {
        Self.ensureCursorInsideFrontWindow()

        lock.lock()
        _direction = direction
        if let speed = pixelsPerSecond {
            _pixelsPerSecond = min(900.0, max(60.0, speed))
        } else if !_isActive {
            _pixelsPerSecond = 210.0
        }
        startedAt = CFAbsoluteTimeGetCurrent()
        remainder = 0.0

        if _isActive, timer != nil {
            lock.unlock()
            return
        }
        _isActive = true
        timer?.cancel()
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: .milliseconds(16), leeway: .milliseconds(2))
        t.setEventHandler { [weak self] in
            self?.tick()
        }
        timer = t
        lock.unlock()
        t.resume()
    }

    @discardableResult
    public func faster() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard _isActive else { return false }
        _pixelsPerSecond = min(900.0, _pixelsPerSecond * 1.45)
        startedAt = CFAbsoluteTimeGetCurrent()
        return true
    }

    @discardableResult
    public func slower() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard _isActive else { return false }
        _pixelsPerSecond = max(60.0, _pixelsPerSecond * 0.65)
        startedAt = CFAbsoluteTimeGetCurrent()
        return true
    }

    public func stop() {
        lock.lock()
        let t = timer
        timer = nil
        _isActive = false
        remainder = 0.0
        lock.unlock()
        t?.cancel()
    }

    private func tick() {
        lock.lock()
        guard _isActive else {
            lock.unlock()
            return
        }
        if CFAbsoluteTimeGetCurrent() - startedAt > maxDurationSeconds {
            let t = timer
            timer = nil
            _isActive = false
            lock.unlock()
            t?.cancel()
            return
        }
        let delta = (_pixelsPerSecond / 60.0) + remainder
        let whole = Int32(delta.rounded(.towardZero))
        remainder = delta - Double(whole)
        let signedPixels = whole * Int32(_direction.rawValue)
        let src = eventSource
        lock.unlock()

        guard signedPixels != 0 else { return }
        if let ev = CGEvent(
            scrollWheelEvent2Source: src,
            units: .pixel,
            wheelCount: 2,
            wheel1: signedPixels,
            wheel2: 0,
            wheel3: 0
        ) {
            ev.flags = []
            ev.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            ev.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: Int64(signedPixels))
            ev.post(tap: .cghidEventTap)
        }
    }
}
