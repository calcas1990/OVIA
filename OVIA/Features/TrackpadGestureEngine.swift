import AppKit
import CoreGraphics
import Darwin
import Foundation
import os

/// C-compatible layout for MultitouchSupport touch contacts (96 bytes on 64-bit arm64).
struct MTTouch {
    var frame: Int32
    var timestamp: Double
    var pathIndex: Int32
    var state: Int32
    var fingerID: Int32
    var handID: Int32
    var normalizedPos: (Float, Float)
    var normalizedVel: (Float, Float)
    var size: Float
    var zero1: Int32
    var angle: Float
    var majorAxis: Float
    var minorAxis: Float
    var mmPos: (Float, Float)
    var mmVel: (Float, Float)
    var zero2: Int32
    var zero3: Int32
    var density: Float
}

/// Pure, hardware-independent state machine detecting radial thumb-and-three-fingers
/// (4-contact primary path, 5-contact compatible) pinch/spread gestures.
struct TrackpadPinchDetector {
    enum Action: Equatable {
        case open
        case close
    }

    static let minFingers = 4
    static let resetFingers = 3
    static let pinchCloseRatio: Float = 0.72
    static let pinchOpenRatio: Float = 1.32
    static let minSpreadDelta: Float = 0.08
    static let radialDominance: Float = 1.4
    static let cooldown: TimeInterval = 0.55

    private var armed = true
    private var lastTrigger: TimeInterval = -.infinity
    private var baselineSpread: Float?
    private var baselineCentroid: (x: Float, y: Float)?

    mutating func reset() {
        armed = true
        baselineSpread = nil
        baselineCentroid = nil
    }

    mutating func notifyUnderThreeFingers() {
        baselineSpread = nil
        baselineCentroid = nil
        armed = true
    }

    mutating func process(points: [(x: Float, y: Float)], timestamp: TimeInterval) -> Action? {
        guard points.count >= Self.minFingers else {
            baselineSpread = nil
            baselineCentroid = nil
            if points.count < Self.resetFingers {
                armed = true
            }
            return nil
        }
        guard armed, timestamp - lastTrigger >= Self.cooldown else { return nil }

        let count = Float(points.count)
        var cx: Float = 0
        var cy: Float = 0
        for p in points {
            cx += p.x
            cy += p.y
        }
        cx /= count
        cy /= count

        var totalDist: Float = 0
        for p in points {
            totalDist += hypot(p.x - cx, p.y - cy)
        }
        let spread = totalDist / count
        guard spread > 0.01 else { return nil }

        guard let baseSpread = baselineSpread, let baseCentroid = baselineCentroid else {
            baselineSpread = spread
            baselineCentroid = (cx, cy)
            return nil
        }

        let spreadDelta = spread - baseSpread
        let centroidShift = hypot(cx - baseCentroid.x, cy - baseCentroid.y)
        guard abs(spreadDelta) > centroidShift * Self.radialDominance else { return nil }

        let ratio = spread / baseSpread
        if ratio <= Self.pinchCloseRatio && -spreadDelta >= Self.minSpreadDelta {
            armed = false
            baselineSpread = nil
            baselineCentroid = nil
            lastTrigger = timestamp
            return .open
        }
        if ratio >= Self.pinchOpenRatio && spreadDelta >= Self.minSpreadDelta {
            armed = false
            baselineSpread = nil
            baselineCentroid = nil
            lastTrigger = timestamp
            return .close
        }
        return nil
    }
}

private typealias MTContactCallback = @convention(c) (
    UnsafeMutableRawPointer?,
    UnsafeMutableRawPointer?,
    Int32,
    Double,
    Int32
) -> Int32

private struct MultitouchAPI {
    typealias CreateListFn = @convention(c) () -> Unmanaged<CFArray>?
    typealias CreateDefaultFn = @convention(c) () -> UnsafeMutableRawPointer?
    typealias StartFn = @convention(c) (UnsafeMutableRawPointer, Int32) -> Int32
    typealias StopFn = @convention(c) (UnsafeMutableRawPointer) -> Int32
    typealias ReleaseFn = @convention(c) (UnsafeMutableRawPointer) -> Void
    typealias RegisterFn = @convention(c) (UnsafeMutableRawPointer, MTContactCallback) -> Void
    typealias UnregisterFn = @convention(c) (UnsafeMutableRawPointer, MTContactCallback) -> Void
    typealias IsBuiltInFn = @convention(c) (UnsafeMutableRawPointer) -> Bool

    let handle: UnsafeMutableRawPointer
    let createList: CreateListFn
    let createDefault: CreateDefaultFn
    let start: StartFn
    let stop: StopFn
    let release: ReleaseFn
    let registerCallback: RegisterFn
    let unregisterCallback: UnregisterFn
    let isBuiltIn: IsBuiltInFn

    static func load() -> MultitouchAPI? {
        let path = "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport"
        guard let handle = dlopen(path, RTLD_LAZY) else { return nil }
        func sym<T>(_ name: String, as type: T.Type) -> T? {
            guard let ptr = dlsym(handle, name) else { return nil }
            return unsafeBitCast(ptr, to: type)
        }
        guard
            let createList = sym("MTDeviceCreateList", as: CreateListFn.self),
            let createDefault = sym("MTDeviceCreateDefault", as: CreateDefaultFn.self),
            let start = sym("MTDeviceStart", as: StartFn.self),
            let stop = sym("MTDeviceStop", as: StopFn.self),
            let release = sym("MTDeviceRelease", as: ReleaseFn.self),
            let registerCallback = sym("MTRegisterContactFrameCallback", as: RegisterFn.self),
            let unregisterCallback = sym("MTUnregisterContactFrameCallback", as: UnregisterFn.self),
            let isBuiltIn = sym("MTDeviceIsBuiltIn", as: IsBuiltInFn.self)
        else {
            dlclose(handle)
            return nil
        }
        return MultitouchAPI(
            handle: handle,
            createList: createList,
            createDefault: createDefault,
            start: start,
            stop: stop,
            release: release,
            registerCallback: registerCallback,
            unregisterCallback: unregisterCallback,
            isBuiltIn: isBuiltIn
        )
    }
}

private let sharedLock = OSAllocatedUnfairLock(initialState: TrackpadGestureEngine.CallbackState())

private func trackpadContactCallback(
    _ device: UnsafeMutableRawPointer?,
    _ touchesPtr: UnsafeMutableRawPointer?,
    _ count: Int32,
    _ timestamp: Double,
    _ frame: Int32
) -> Int32 {
    guard count >= 4, let touchesPtr else {
        if count < 3 {
            sharedLock.withLock { state in
                state.detector.notifyUnderThreeFingers()
            }
        }
        return 0
    }
    let touches = touchesPtr.assumingMemoryBound(to: MTTouch.self)

    var points: [(x: Float, y: Float)] = []
    points.reserveCapacity(Int(count))
    for i in 0..<Int(count) {
        let touch = touches[i]
        // Touch states 3 (touching/make) and 4 (moving/staying) are active contacts.
        if touch.state == 3 || touch.state == 4 {
            points.append((touch.normalizedPos.0, touch.normalizedPos.1))
        }
    }

    guard points.count >= 4 else {
        if points.count < 3 {
            sharedLock.withLock { state in
                state.detector.notifyUnderThreeFingers()
            }
        }
        return 0
    }

    let activePoints = points
    let fired: (TrackpadPinchDetector.Action, TrackpadGestureEngine)? = sharedLock.withLock { state in
        guard let owner = state.owner else { return nil }
        guard let action = state.detector.process(points: activePoints, timestamp: timestamp) else { return nil }
        return (action, owner)
    }

    if let (action, owner) = fired {
        DispatchQueue.main.async {
            owner.onAction?(action)
        }
    }
    return 0
}

/// Optional native Multitouch trackpad gesture engine (disabled by default, zero idle CPU).
final class TrackpadGestureEngine {
    struct CallbackState {
        weak var owner: TrackpadGestureEngine?
        var detector = TrackpadPinchDetector()
    }

    var onAction: ((TrackpadPinchDetector.Action) -> Void)?
    private(set) var isAvailable = true
    private var enabled = false
    private var running = false
    private var api: MultitouchAPI?
    private var devices: [UnsafeMutableRawPointer] = []
    private var sleepObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?

    static var hasInputMonitoringPermission: Bool {
        CGPreflightListenEventAccess()
    }

    static func requestInputMonitoringPermission() {
        _ = CGRequestListenEventAccess()
    }

    static func openInputMonitoringSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") {
            NSWorkspace.shared.open(url)
        }
    }

    static func openTrackpadGestureSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Trackpad-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    deinit {
        setEnabled(false)
    }

    func setEnabled(_ newValue: Bool) {
        guard newValue != enabled else { return }
        enabled = newValue
        if newValue {
            installPowerObservers()
            startDevices()
        } else {
            removePowerObservers()
            stopDevices()
        }
    }

    private func installPowerObservers() {
        let nc = NSWorkspace.shared.notificationCenter
        if sleepObserver == nil {
            sleepObserver = nc.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                self?.stopDevices()
            }
        }
        if wakeObserver == nil {
            wakeObserver = nc.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                guard let self, self.enabled else { return }
                self.startDevices()
            }
        }
    }

    private func removePowerObservers() {
        let nc = NSWorkspace.shared.notificationCenter
        if let sleepObserver { nc.removeObserver(sleepObserver) }
        if let wakeObserver { nc.removeObserver(wakeObserver) }
        sleepObserver = nil
        wakeObserver = nil
    }

    private func startDevices() {
        guard !running else { return }
        if api == nil {
            api = MultitouchAPI.load()
        }
        guard let api else {
            isAvailable = false
            return
        }
        isAvailable = true

        var found: [UnsafeMutableRawPointer] = []
        if let array = api.createList()?.takeRetainedValue() {
            let count = CFArrayGetCount(array)
            for i in 0..<count {
                if let ptr = CFArrayGetValueAtIndex(array, i) {
                    let dev = UnsafeMutableRawPointer(mutating: ptr)
                    // Keep built-in and external trackpads; skip unused non-opaque surfaces.
                    let retained = Unmanaged<AnyObject>.fromOpaque(dev).retain().toOpaque()
                    _ = api.isBuiltIn(retained)
                    found.append(retained)
                }
            }
        }
        if found.isEmpty, let def = api.createDefault() {
            found.append(def)
        }
        guard !found.isEmpty else { return }

        sharedLock.withLock { state in
            state.owner = self
            state.detector.reset()
        }

        for dev in found {
            api.registerCallback(dev, trackpadContactCallback)
            _ = api.start(dev, 0)
        }
        devices = found
        running = true
    }

    private func stopDevices() {
        guard running || !devices.isEmpty else { return }
        if let api {
            for dev in devices {
                api.unregisterCallback(dev, trackpadContactCallback)
                _ = api.stop(dev)
                api.release(dev)
            }
        }
        devices.removeAll()
        running = false
        sharedLock.withLock { state in
            if state.owner === self {
                state.owner = nil
            }
            state.detector.reset()
        }
    }
}
