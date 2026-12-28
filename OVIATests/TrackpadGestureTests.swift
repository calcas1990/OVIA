import XCTest
@testable import OVIA

final class TrackpadGestureTests: XCTestCase {
    func testMTTouchStructSizeMatchesArm64ABI() {
        XCTAssertEqual(MemoryLayout<MTTouch>.size, 96)
    }

    func testFewerThanFourFingersNeverTrigger() {
        var detector = TrackpadPinchDetector()
        for t in stride(from: 0.0, through: 1.0, by: 0.1) {
            XCTAssertNil(detector.process(points: [(0.2, 0.2), (0.8, 0.8), (0.5, 0.5)], timestamp: t))
        }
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
        // 4 contacts: thumb near bottom-left + three fingers spread in an arc
        let wide: [(x: Float, y: Float)] = [
            (0.24, 0.30), (0.42, 0.72), (0.56, 0.78), (0.72, 0.68)
        ]
        let tight: [(x: Float, y: Float)] = [
            (0.44, 0.56), (0.49, 0.65), (0.53, 0.66), (0.57, 0.63)
        ]
        XCTAssertNil(detector.process(points: wide, timestamp: 1.00))
        XCTAssertEqual(detector.process(points: tight, timestamp: 1.12), .open)
        // Must not re-fire before releasing (< 3 contacts) and waiting cooldown (0.55s).
        XCTAssertNil(detector.process(points: wide, timestamp: 1.24))
        XCTAssertNil(detector.process(points: [(0.5, 0.5), (0.55, 0.55)], timestamp: 1.35))
        XCTAssertNil(detector.process(points: tight, timestamp: 1.42))
        XCTAssertNil(detector.process(points: wide, timestamp: 1.50))
        // After cooldown + finger lift reset, 4-finger spread triggers .close.
        XCTAssertNil(detector.process(points: [(0.5, 0.5)], timestamp: 1.65))
        XCTAssertNil(detector.process(points: tight, timestamp: 1.72))
        XCTAssertEqual(detector.process(points: wide, timestamp: 1.88), .close)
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
        XCTAssertEqual(detector.process(points: tight, timestamp: 1.12), .open)
        // Still holding fingers together -> must not re-fire.
        XCTAssertNil(detector.process(points: wide, timestamp: 1.25))
        XCTAssertNil(detector.process(points: tight, timestamp: 1.30))
        // Lifting fingers (< 3) re-arms, but cooldown still blocks until +0.55s.
        XCTAssertNil(detector.process(points: [(0.5, 0.5)], timestamp: 1.40))
        XCTAssertNil(detector.process(points: tight, timestamp: 1.45))
        XCTAssertNil(detector.process(points: wide, timestamp: 1.50))
        // After cooldown and finger release, spread triggers .close.
        XCTAssertNil(detector.process(points: [(0.5, 0.5)], timestamp: 1.70))
        XCTAssertNil(detector.process(points: tight, timestamp: 1.75))
        XCTAssertEqual(detector.process(points: wide, timestamp: 1.90), .close)
    }
}
