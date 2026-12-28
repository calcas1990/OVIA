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

/// Read-only snapshot of macOS trackpad gestures that may conflict with OVIA's
/// thumb-and-three-fingers pinch/spread gesture. OVIA never modifies system prefs.
struct TrackpadGestureConflict: Equatable {
    var systemAppsGestureEnabled: Bool
    var showDesktopGestureEnabled: Bool

    var hasAnyConflict: Bool {
        systemAppsGestureEnabled || showDesktopGestureEnabled
    }
}

/// Pure, hardware-independent state machine detecting radial 3-, 4-, or 5-finger
/// pinch/spread gestures with continuous spread progress for crisp interactive dismissal.
/// Three-finger input uses stricter radial dominance to avoid colliding with system
/// three-finger drag, Spaces swipe, or Mission Control.
struct TrackpadPinchDetector {
    enum Action: Equatable {
        case open
        case close
    }

    enum Update: Equatable {
        case none
        case spreadProgress(Float)
        case spreadCancelled
        case action(Action)
    }

    static let minFingers = 3
    static let resetFingers = 2
    static let pinchCloseRatio: Float = 0.82
    static let pinchCloseRatioThree: Float = 0.76
    static let pinchOpenRatio: Float = 1.20
    static let minSpreadDeltaFourFive: Float = 0.045
    static let minSpreadDeltaThree: Float = 0.065
    static let radialDominanceFourFive: Float = 1.35
    static let radialDominanceThree: Float = 1.80
    static let threeFingerConfirmRequired = 2
    static let cooldown: TimeInterval = 0.28

    private var armed = true
    private var lastTrigger: TimeInterval = -.infinity
    private var baselineSpread: Float?
    private var baselineCentroid: (x: Float, y: Float)?
    private var baselineCount: Int?
    private var threeFingerDirection: Int = 0
    private var threeFingerConfirmFrames: Int = 0
    private var reportingSpread = false

    mutating func reset() {
        armed = true
        baselineSpread = nil
        baselineCentroid = nil
        baselineCount = nil
        threeFingerDirection = 0
        threeFingerConfirmFrames = 0
        reportingSpread = false
    }

    mutating func notifyUnderResetFingers() -> Bool {
        let wasSpreading = reportingSpread
        baselineSpread = nil
        baselineCentroid = nil
        baselineCount = nil
        threeFingerDirection = 0
        threeFingerConfirmFrames = 0
        reportingSpread = false
        armed = true
        return wasSpreading
    }

    mutating func processUpdate(points: [(x: Float, y: Float)], timestamp: TimeInterval) -> Update {
        guard points.count >= Self.minFingers else {
            let wasSpreading = reportingSpread
            baselineSpread = nil
            baselineCentroid = nil
            baselineCount = nil
            threeFingerDirection = 0
            threeFingerConfirmFrames = 0
            reportingSpread = false
            if points.count < Self.resetFingers {
                armed = true
            }
            return wasSpreading ? .spreadCancelled : .none
        }
        guard armed, timestamp - lastTrigger >= Self.cooldown else { return .none }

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
        guard spread > 0.01 else { return .none }

        // Reset baseline whenever active finger count changes (e.g. 3↔4 or 4↔5)
        // so landing/lifting one finger never causes a single-frame phantom radial jump.
        guard let baseSpread = baselineSpread,
              let baseCentroid = baselineCentroid,
              baselineCount == points.count else {
            let wasSpreading = reportingSpread
            baselineSpread = spread
            baselineCentroid = (cx, cy)
            baselineCount = points.count
            threeFingerDirection = 0
            threeFingerConfirmFrames = 0
            reportingSpread = false
            return wasSpreading ? .spreadCancelled : .none
        }

        let isThreeFinger = points.count == 3
        let closeRatio = isThreeFinger ? Self.pinchCloseRatioThree : Self.pinchCloseRatio
        let minDelta = isThreeFinger ? Self.minSpreadDeltaThree : Self.minSpreadDeltaFourFive
        let dominance = isThreeFinger ? Self.radialDominanceThree : Self.radialDominanceFourFive

        let spreadDelta = spread - baseSpread
        let centroidShift = hypot(cx - baseCentroid.x, cy - baseCentroid.y)
        guard abs(spreadDelta) > centroidShift * dominance else {
            threeFingerDirection = 0
            threeFingerConfirmFrames = 0
            if reportingSpread {
                reportingSpread = false
                return .spreadCancelled
            }
            return .none
        }

        let ratio = spread / baseSpread
        if ratio <= closeRatio && -spreadDelta >= minDelta {
            if isThreeFinger {
                threeFingerConfirmFrames = (threeFingerDirection == -1) ? threeFingerConfirmFrames + 1 : 1
                threeFingerDirection = -1
                guard threeFingerConfirmFrames >= Self.threeFingerConfirmRequired else { return .none }
            }
            armed = false
            baselineSpread = nil
            baselineCentroid = nil
            baselineCount = nil
            threeFingerDirection = 0
            threeFingerConfirmFrames = 0
            reportingSpread = false
            lastTrigger = timestamp
            return .action(.open)
        }
        if ratio >= Self.pinchOpenRatio && spreadDelta >= minDelta {
            if isThreeFinger {
                threeFingerConfirmFrames = (threeFingerDirection == 1) ? threeFingerConfirmFrames + 1 : 1
                threeFingerDirection = 1
                guard threeFingerConfirmFrames >= Self.threeFingerConfirmRequired else { return .none }
            }
            armed = false
            baselineSpread = nil
            baselineCentroid = nil
            baselineCount = nil
            threeFingerDirection = 0
            threeFingerConfirmFrames = 0
            reportingSpread = false
            lastTrigger = timestamp
            return .action(.close)
        }
        threeFingerDirection = 0
        threeFingerConfirmFrames = 0
        if spreadDelta > 0.012 {
            let ratioProgress = (ratio - 1.0) / (Self.pinchOpenRatio - 1.0)
            let deltaProgress = spreadDelta / minDelta
            let progress = max(0, min(1, min(ratioProgress, deltaProgress)))
            if progress > 0.02 {
                reportingSpread = true
                return .spreadProgress(progress)
            }
        }
        return .none
    }

    mutating func process(points: [(x: Float, y: Float)], timestamp: TimeInterval) -> Action? {
        if case .action(let action) = processUpdate(points: points, timestamp: timestamp) {
            return action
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
    guard count >= TrackpadPinchDetector.minFingers, let touchesPtr else {
        if count < TrackpadPinchDetector.resetFingers {
            let cancelOwner: TrackpadGestureEngine? = sharedLock.withLock { state in
                state.detector.notifyUnderResetFingers() ? state.owner : nil
            }
            if let cancelOwner {
                DispatchQueue.main.async { cancelOwner.onSpreadCancel?() }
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

    guard points.count >= TrackpadPinchDetector.minFingers else {
        if points.count < TrackpadPinchDetector.resetFingers {
            let cancelOwner: TrackpadGestureEngine? = sharedLock.withLock { state in
                state.detector.notifyUnderResetFingers() ? state.owner : nil
            }
            if let cancelOwner {
                DispatchQueue.main.async { cancelOwner.onSpreadCancel?() }
            }
        }
        return 0
    }

    let activePoints = points
    let outcome: (TrackpadPinchDetector.Update, TrackpadGestureEngine)? = sharedLock.withLock { state in
        guard let owner = state.owner else { return nil }
        let update = state.detector.processUpdate(points: activePoints, timestamp: timestamp)
        guard update != .none else { return nil }
        return (update, owner)
    }

    if let (update, owner) = outcome {
        DispatchQueue.main.async {
            switch update {
            case .action(let action): owner.onAction?(action)
            case .spreadProgress(let progress): owner.onSpreadProgress?(CGFloat(progress))
            case .spreadCancelled: owner.onSpreadCancel?()
            case .none: break
            }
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
    var onSpreadProgress: ((CGFloat) -> Void)?
    var onSpreadCancel: (() -> Void)?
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

    /// Deep-links straight to System Settings → Trackpad → More Gestures, falling back to Trackpad root.
    static func openTrackpadGestureSettings() {
        let moreGestures = URL(string: "x-apple.systempreferences:com.apple.Trackpad-Settings.extension?MoreGestures")
        if let moreGestures, NSWorkspace.shared.open(moreGestures) {
            return
        }
        if let fallback = URL(string: "x-apple.systempreferences:com.apple.Trackpad-Settings.extension") {
            NSWorkspace.shared.open(fallback)
        }
    }

    /// Pure read-only conflict detector evaluated against macOS Dock and Multitouch preference dictionaries.
    static func detectSystemConflicts(
        dock: [String: Any],
        builtInTrackpad: [String: Any],
        bluetoothTrackpad: [String: Any]
    ) -> TrackpadGestureConflict {
        func boolValue(_ value: Any?, defaultValue: Bool) -> Bool {
            if let b = value as? Bool { return b }
            if let n = value as? NSNumber { return n.intValue != 0 }
            return defaultValue
        }
        func intValue(_ value: Any?) -> Int? {
            if let i = value as? Int { return i }
            if let n = value as? NSNumber { return n.intValue }
            return nil
        }

        let explicitApps = dock["showLaunchpadGestureEnabled"]
        let fourBuiltIn = intValue(builtInTrackpad["TrackpadFourFingerPinchGesture"])
        let fiveBuiltIn = intValue(builtInTrackpad["TrackpadFiveFingerPinchGesture"])
        let fourBT = intValue(bluetoothTrackpad["TrackpadFourFingerPinchGesture"])
        let fiveBT = intValue(bluetoothTrackpad["TrackpadFiveFingerPinchGesture"])
        let anyPinchKeyPresent = [fourBuiltIn, fiveBuiltIn, fourBT, fiveBT].contains { $0 != nil }
        let anyPinchEnabled = [fourBuiltIn, fiveBuiltIn, fourBT, fiveBT].contains { ($0 ?? 0) != 0 }

        let systemAppsEnabled: Bool
        if explicitApps != nil {
            systemAppsEnabled = boolValue(explicitApps, defaultValue: true)
        } else if anyPinchKeyPresent {
            systemAppsEnabled = anyPinchEnabled
        } else {
            systemAppsEnabled = true
        }

        let showDesktopEnabled = boolValue(dock["showDesktopGestureEnabled"], defaultValue: true)
        return TrackpadGestureConflict(
            systemAppsGestureEnabled: systemAppsEnabled,
            showDesktopGestureEnabled: showDesktopEnabled
        )
    }

    static func currentSystemConflicts() -> TrackpadGestureConflict {
        let dock = UserDefaults(suiteName: "com.apple.dock")?.dictionaryRepresentation() ?? [:]
        let builtIn = UserDefaults.standard.persistentDomain(forName: "com.apple.AppleMultitouchTrackpad") ?? [:]
        let bluetooth = UserDefaults.standard.persistentDomain(forName: "com.apple.driver.AppleBluetoothMultitouch.trackpad") ?? [:]
        return detectSystemConflicts(dock: dock, builtInTrackpad: builtIn, bluetoothTrackpad: bluetooth)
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
