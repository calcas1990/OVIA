import XCTest
@testable import OVIA

final class TrackpadGestureTests: XCTestCase {
    func testMTTouchStructSizeMatchesArm64ABI() {
        XCTAssertEqual(MemoryLayout<MTTouch>.size, 96)
    }

    func testFewerThanThreeFingersNeverTrigger() {
        var detector = TrackpadPinchDetector()
        for t in stride(from: 0.0, through: 1.0, by: 0.1) {
            XCTAssertNil(detector.process(points: [(0.2, 0.2), (0.8, 0.8)], timestamp: t))
            XCTAssertNil(detector.process(points: [(0.5, 0.5)], timestamp: t + 0.02))
        }
    }

    func testThreeFingerPinchOpensSpreadClosesAndDragSwipeIgnored() {
        var detector = TrackpadPinchDetector()
        let wide: [(x: Float, y: Float)] = [(0.30, 0.35), (0.50, 0.72), (0.70, 0.35)]
        let tight: [(x: Float, y: Float)] = [(0.45, 0.48), (0.50, 0.58), (0.55, 0.48)]

        // 3-finger horizontal swipe (Spaces) must NOT trigger
        XCTAssertNil(detector.process(points: wide, timestamp: 0.50))
        XCTAssertNil(detector.process(points: wide.map { (x: $0.x + 0.22, y: $0.y) }, timestamp: 0.60))

        // 3-finger vertical swipe (Mission Control) must NOT trigger
        detector.reset()
        XCTAssertNil(detector.process(points: wide, timestamp: 0.70))
        XCTAssertNil(detector.process(points: wide.map { (x: $0.x, y: $0.y + 0.22) }, timestamp: 0.80))

        // 3-finger mild pinch (ratio ~0.79, delta ~0.058) below stricter 3-finger threshold must NOT trigger
        detector.reset()
        let mildWide: [(x: Float, y: Float)] = [(0.25, 0.35), (0.50, 0.78), (0.75, 0.35)]
        let mildTight: [(x: Float, y: Float)] = [(0.30, 0.40), (0.50, 0.72), (0.70, 0.40)]
        XCTAssertNil(detector.process(points: mildWide, timestamp: 0.90))
        XCTAssertNil(detector.process(points: mildTight, timestamp: 0.92))
        XCTAssertNil(detector.process(points: mildTight, timestamp: 0.94))

        // 3-finger radial pinch requires 2 consecutive confirming frames (single frame never triggers)
        detector.reset()
        XCTAssertNil(detector.process(points: wide, timestamp: 1.00))
        XCTAssertNil(detector.process(points: tight, timestamp: 1.04), "Single 3-finger pinch frame must not fire")
        XCTAssertEqual(detector.process(points: tight, timestamp: 1.08), .open)

        // Lifting to 1 finger and waiting cooldown (0.28s) re-arms; 3-finger spread also requires 2 consecutive frames
        XCTAssertNil(detector.process(points: [(0.5, 0.5)], timestamp: 1.15))
        XCTAssertNil(detector.process(points: tight, timestamp: 1.40))
        XCTAssertNil(detector.process(points: wide, timestamp: 1.44), "Single 3-finger spread frame must not fire")
        XCTAssertEqual(detector.process(points: wide, timestamp: 1.48), .close)
    }

    func testFingerCountTransitionResetsBaselineAndPreventsFalseTrigger() {
        var detector = TrackpadPinchDetector()
        // Start with 4 wide contacts, then drop 1 outer thumb so 3 remaining fingers have much smaller spread.
        let fourWide: [(x: Float, y: Float)] = [
            (0.10, 0.20), (0.46, 0.62), (0.50, 0.64), (0.54, 0.62)
        ]
        let threeCluster: [(x: Float, y: Float)] = [
            (0.46, 0.62), (0.50, 0.64), (0.54, 0.62)
        ]
        XCTAssertEqual(detector.processUpdate(points: fourWide, timestamp: 1.00), .none)
        // Finger count changed 4 -> 3: baseline MUST reset instead of firing a phantom pinch!
        XCTAssertEqual(detector.processUpdate(points: threeCluster, timestamp: 1.04), .none)
        XCTAssertEqual(detector.processUpdate(points: threeCluster, timestamp: 1.08), .none)

        // Now add a 4th finger far out (3 -> 4): baseline MUST reset instead of firing a phantom spread!
        XCTAssertEqual(detector.processUpdate(points: fourWide, timestamp: 1.12), .none)
        XCTAssertEqual(detector.processUpdate(points: fourWide, timestamp: 1.16), .none)

        // Adding a 5th finger (4 -> 5) also resets baseline cleanly
        let fiveWide = fourWide + [(0.92, 0.20)]
        XCTAssertEqual(detector.processUpdate(points: fiveWide, timestamp: 1.20), .none)
    }

    func testFourFingerTranslationDoesNotTrigger() {
        var detector = TrackpadPinchDetector()
        let base: [(x: Float, y: Float)] = [(0.3, 0.2), (0.4, 0.2), (0.5, 0.2), (0.6, 0.2)]
        XCTAssertNil(detector.process(points: base, timestamp: 1.0))
        let shifted = base.map { (x: $0.x, y: $0.y + 0.35) }
        XCTAssertNil(detector.process(points: shifted, timestamp: 1.15))
    }

    func testThumbAndThreeFingersPinchOpensAndSpreadCloses() {
        var detector = TrackpadPinchDetector()
        let wide: [(x: Float, y: Float)] = [
            (0.24, 0.30), (0.42, 0.72), (0.56, 0.78), (0.72, 0.68)
        ]
        let tight: [(x: Float, y: Float)] = [
            (0.44, 0.56), (0.49, 0.65), (0.53, 0.66), (0.57, 0.63)
        ]
        XCTAssertNil(detector.process(points: wide, timestamp: 1.00))
        XCTAssertEqual(detector.process(points: tight, timestamp: 1.08), .open)
        // Must not re-fire before releasing (< 2 contacts) and waiting cooldown (0.28s).
        XCTAssertNil(detector.process(points: wide, timestamp: 1.12))
        XCTAssertNil(detector.process(points: [(0.5, 0.5)], timestamp: 1.16))
        XCTAssertNil(detector.process(points: tight, timestamp: 1.20))
        XCTAssertNil(detector.process(points: wide, timestamp: 1.25))
        // After cooldown + finger lift reset, 4-finger spread triggers .close.
        XCTAssertNil(detector.process(points: [(0.5, 0.5)], timestamp: 1.32))
        XCTAssertNil(detector.process(points: tight, timestamp: 1.40))
        XCTAssertEqual(detector.process(points: wide, timestamp: 1.48), .close)
    }

    func testFiveFingerPinchOpensAndRespectsCooldownAndReset() {
        var detector = TrackpadPinchDetector()
        let wide: [(x: Float, y: Float)] = [
            (0.20, 0.50), (0.35, 0.72), (0.50, 0.78), (0.65, 0.72), (0.80, 0.50)
        ]
        let tight: [(x: Float, y: Float)] = [
            (0.42, 0.56), (0.46, 0.62), (0.50, 0.64), (0.54, 0.62), (0.58, 0.56)
        ]
        XCTAssertNil(detector.process(points: wide, timestamp: 1.0))
        XCTAssertEqual(detector.process(points: tight, timestamp: 1.08), .open)
        // Still holding fingers together -> must not re-fire.
        XCTAssertNil(detector.process(points: wide, timestamp: 1.14))
        XCTAssertNil(detector.process(points: tight, timestamp: 1.18))
        // Lifting fingers (< 2) re-arms, but cooldown still blocks until +0.28s.
        XCTAssertNil(detector.process(points: [(0.5, 0.5)], timestamp: 1.22))
        XCTAssertNil(detector.process(points: tight, timestamp: 1.25))
        XCTAssertNil(detector.process(points: wide, timestamp: 1.28))
        // After cooldown and finger release, spread triggers .close.
        XCTAssertNil(detector.process(points: [(0.5, 0.5)], timestamp: 1.40))
        XCTAssertNil(detector.process(points: tight, timestamp: 1.44))
        XCTAssertEqual(detector.process(points: wide, timestamp: 1.50), .close)
    }

    func testInteractiveSpreadProgressAndCancelAndHorizontalIgnore() {
        var detector = TrackpadPinchDetector()
        let tight: [(x: Float, y: Float)] = [
            (0.44, 0.56), (0.48, 0.62), (0.52, 0.63), (0.56, 0.60)
        ]
        XCTAssertEqual(detector.processUpdate(points: tight, timestamp: 2.0), .none)
        // Intermediate radial spread (spreadDelta ~0.02, between 0.012 and 0.045) emits progress strictly between 0 and 1
        let mid: [(x: Float, y: Float)] = [
            (0.419, 0.545), (0.473, 0.626), (0.527, 0.640), (0.581, 0.599)
        ]
        if case .spreadProgress(let p) = detector.processUpdate(points: mid, timestamp: 2.05) {
            XCTAssertGreaterThan(p, 0.0)
            XCTAssertLessThan(p, 1.0)
        } else {
            XCTFail("Expected .spreadProgress for intermediate radial expansion")
        }
        // Lifting fingers before threshold cancels interactive dismissal cleanly
        XCTAssertEqual(detector.processUpdate(points: [(0.5, 0.5)], timestamp: 2.10), .spreadCancelled)

        // Horizontal four-finger space swipe emits zero progress and never triggers
        XCTAssertEqual(detector.processUpdate(points: tight, timestamp: 2.20), .none)
        let swiped = tight.map { (x: $0.x + 0.25, y: $0.y) }
        XCTAssertEqual(detector.processUpdate(points: swiped, timestamp: 2.30), .none)
    }

    func testReadOnlySystemConflictDetectionMatrix() {
        // Default macOS (no explicit showLaunchpadGestureEnabled, pinch=2, desktop=1) -> both conflicts
        let both = TrackpadGestureEngine.detectSystemConflicts(
            dock: ["showDesktopGestureEnabled": 1],
            builtInTrackpad: ["TrackpadFourFingerPinchGesture": 2, "TrackpadFiveFingerPinchGesture": 2],
            bluetoothTrackpad: [:]
        )
        XCTAssertTrue(both.systemAppsGestureEnabled)
        XCTAssertTrue(both.showDesktopGestureEnabled)
        XCTAssertTrue(both.hasAnyConflict)

        // Only Show Desktop enabled
        let desktopOnly = TrackpadGestureEngine.detectSystemConflicts(
            dock: ["showLaunchpadGestureEnabled": 0, "showDesktopGestureEnabled": 1],
            builtInTrackpad: ["TrackpadFourFingerPinchGesture": 2],
            bluetoothTrackpad: [:]
        )
        XCTAssertFalse(desktopOnly.systemAppsGestureEnabled)
        XCTAssertTrue(desktopOnly.showDesktopGestureEnabled)
        XCTAssertTrue(desktopOnly.hasAnyConflict)

        // Both disabled -> clean state
        let clean = TrackpadGestureEngine.detectSystemConflicts(
            dock: ["showLaunchpadGestureEnabled": 0, "showDesktopGestureEnabled": 0],
            builtInTrackpad: ["TrackpadFourFingerPinchGesture": 0, "TrackpadFiveFingerPinchGesture": 0],
            bluetoothTrackpad: [:]
        )
        XCTAssertFalse(clean.systemAppsGestureEnabled)
        XCTAssertFalse(clean.showDesktopGestureEnabled)
        XCTAssertFalse(clean.hasAnyConflict)
    }
}
