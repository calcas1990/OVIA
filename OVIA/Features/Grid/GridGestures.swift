import Foundation
import CoreGraphics

/// Two-stage continuous edge auto-paging while holding a dragged tile or folder
/// inside the left (`-1`) or right (`+1`) edge hotzone.
struct GridEdgeTurn {
    static let initialDelay: TimeInterval = 0.46
    static let repeatInterval: TimeInterval = 0.70

    private(set) var activeDirection: Int = 0
    private var enteredAt: TimeInterval = 0
    private var lastTurnAt: TimeInterval?

    mutating func reset() {
        activeDirection = 0
        enteredAt = 0
        lastTurnAt = nil
    }

    mutating func step(direction: Int, canTurn: Bool = true, now: TimeInterval) -> Bool {
        guard direction == -1 || direction == 1 else {
            reset()
            return false
        }
        if activeDirection != direction {
            activeDirection = direction
            enteredAt = now
            lastTurnAt = nil
        }
        guard canTurn else { return false }
        if let last = lastTurnAt {
            guard now - last >= Self.repeatInterval - 1e-9 else { return false }
            lastTurnAt = now
            return true
        }
        guard now - enteredAt >= Self.initialDelay - 1e-9 else { return false }
        lastTurnAt = now
        return true
    }
}

struct GridHover {
    enum Region: Equatable { case before(Int), center(Int), edge(Int), folderExit }
    private var current: Region?
    private var since: TimeInterval = 0
    private var edgeTurn = GridEdgeTurn()

    mutating func dwell(_ region: Region, canTurnEdge: Bool = true, now: TimeInterval) -> Bool {
        if current != region {
            current = region
            since = now
            if case .edge = region {
                // Handled by edgeTurn direction tracking below.
            } else {
                edgeTurn.reset()
            }
        }
        switch region {
        case .center: return now - since >= 0.36
        case .before: return false
        case .folderExit: return now - since >= 0.18
        case .edge(let dir):
            return edgeTurn.step(direction: dir, canTurn: canTurnEdge, now: now)
        }
    }

    mutating func reset() {
        current = nil
        since = 0
        edgeTurn.reset()
    }
}

/// Handles page turning via discrete mouse wheel or two-finger trackpad scroll while holding a dragged tile/folder.
struct GridDragWheel {
    private var lastTurnTime: TimeInterval = -.infinity
    private var lastTurnDirection: Int = 0
    private var trackpadAccumulated: CGFloat = 0
    private var trackpadLockedDirection: Int = 0
    let discreteCooldown: TimeInterval = 0.25
    let trackpadThreshold: CGFloat = 42
    let trackpadReverseThreshold: CGFloat = 56

    mutating func reset() {
        lastTurnTime = -.infinity
        lastTurnDirection = 0
        trackpadAccumulated = 0
        trackpadLockedDirection = 0
    }

    mutating func step(dx: CGFloat,
                       dy: CGFloat,
                       began: Bool,
                       endedOrCancelled: Bool,
                       isMomentum: Bool,
                       isTrackpadGesture: Bool,
                       now: TimeInterval) -> Int {
        guard !isMomentum else { return 0 }

        if isTrackpadGesture {
            if began {
                trackpadAccumulated = 0
                trackpadLockedDirection = 0
            }
            let primary = abs(dx) >= abs(dy) * 0.7 ? dx : dy
            if primary != 0 {
                if trackpadLockedDirection != 0 {
                    let currentDir = primary < 0 ? 1 : -1
                    if currentDir != trackpadLockedDirection {
                        trackpadAccumulated += primary
                        if abs(trackpadAccumulated) >= trackpadReverseThreshold {
                            trackpadLockedDirection = currentDir
                            trackpadAccumulated = 0
                            lastTurnTime = now
                            lastTurnDirection = currentDir
                            if endedOrCancelled {
                                trackpadAccumulated = 0
                                trackpadLockedDirection = 0
                            }
                            return currentDir
                        }
                    } else {
                        trackpadAccumulated = 0
                    }
                } else {
                    trackpadAccumulated += primary
                    if abs(trackpadAccumulated) >= trackpadThreshold && (now - lastTurnTime >= 0.18) {
                        let dir = trackpadAccumulated < 0 ? 1 : -1
                        trackpadLockedDirection = dir
                        trackpadAccumulated = 0
                        lastTurnTime = now
                        lastTurnDirection = dir
                        if endedOrCancelled {
                            trackpadAccumulated = 0
                            trackpadLockedDirection = 0
                        }
                        return dir
                    }
                }
            }
            if endedOrCancelled {
                trackpadAccumulated = 0
                trackpadLockedDirection = 0
            }
            return 0
        }

        let primary = abs(dx) > abs(dy) ? dx : dy
        guard abs(primary) >= 0.05 else { return 0 }
        let dir = primary < 0 ? 1 : -1
        let elapsed = now - lastTurnTime
        if dir == lastTurnDirection {
            guard elapsed >= discreteCooldown else { return 0 }
        } else {
            guard elapsed >= 0.08 else { return 0 }
        }
        lastTurnTime = now
        lastTurnDirection = dir
        return dir
    }
}

struct GridSwipe {
    private var tick = -TimeInterval.infinity
    private var last = -TimeInterval.infinity
    private var velocity: CGFloat = 0
    private var wheelEvent = -TimeInterval.infinity
    private var accumulatedWheel: CGFloat = 0
    private(set) var distance: CGFloat = 0

    /// Discrete mouse wheel coalescing with threshold and cooldown to prevent multi-page jumps.
    mutating func wheel(_ delta: CGFloat, now: TimeInterval) -> Int {
        guard delta != 0 else { return 0 }
        let pause = now - wheelEvent
        wheelEvent = now
        guard now - tick > 0.24 else { return 0 }
        if pause > 0.20 || accumulatedWheel.sign != delta.sign { accumulatedWheel = 0 }
        accumulatedWheel += delta
        if abs(accumulatedWheel) >= 1.5 {
            tick = now
            let dir = accumulatedWheel < 0 ? 1 : -1
            accumulatedWheel = 0
            return dir
        }
        return 0
    }

    mutating func track(_ delta: CGFloat, now: TimeInterval) {
        let elapsed = now - last
        if elapsed > 0 && elapsed < 0.1 {
            velocity = delta / max(0.008, elapsed)
        } else {
            velocity = 0
        }
        distance += delta
        last = now
    }

    /// Evaluates whether a trackpad/Magic Mouse swipe commits a page turn or snaps back.
    mutating func finish(width: CGFloat, now: TimeInterval) -> Int {
        defer { self = GridSwipe() }
        let safeW = max(120, width)
        let recent = (now - last) < 0.09
        let projection = recent ? velocity * 0.095 : 0
        let flick = recent && abs(distance) > 18 && abs(velocity) > 260
        let effective = abs(distance) + (flick ? (distance * velocity > 0 ? abs(projection) : -abs(projection)) : 0)
        guard effective >= min(170, safeW * 0.22) else { return 0 }
        return distance < 0 ? 1 : -1
    }

    static func displayOffset(_ distance: CGFloat, page: Int, count: Int, width: CGFloat) -> CGFloat {
        if (page == 0 && distance > 0) || (page == count - 1 && distance < 0) {
            return rubberBand(distance, limit: width)
        }
        return max(-width, min(width, distance))
    }

    /// Subtle rubber-band resistance beyond the first/last page.
    static func rubberBand(_ value: CGFloat, limit: CGFloat) -> CGFloat {
        let safe = max(60, limit)
        let sign: CGFloat = value < 0 ? -1 : 1
        let absV = abs(value)
        return sign * (1 - (1 / ((absV * 0.55 / safe) + 1))) * safe * 0.35
    }
}

extension GridDrop {
    private func insertAfter(in items: [Tile]) -> Bool {
        switch hit {
        case .before: return false
        case .after: return true
        case .center: return items.prefix(hit.index).contains { ids.contains($0.id) }
        }
    }

    /// Only visual positions change during a drag. Preserve source slots under
    /// the lifted image until drop succeeds. When hovering inside a grouping
    /// target center zone, freeze layout positions so the target never flees.
    func positions(in items: [Tile]) -> [Int] {
        guard !group, !groupHover,
              items.indices.contains(hit.index),
              !items[hit.index].isGap,
              !ids.contains(items[hit.index].id) else {
            return Array(items.indices)
        }
        let index = hit.index + (insertAfter(in: items) ? 1 : 0)
        let moving = Set(ids)
        var shifted = 0
        return items.indices.map { i in
            if moving.contains(items[i].id) {
                shifted += 1
                return i
            }
            return i - shifted + (i >= index ? max(1, ids.count) : 0)
        }
    }

    func placement(in slice: GridSlice, folder: UUID?, name: String) -> Placement {
        let i = hit.index
        let after = insertAfter(in: slice.items)
        if let folder {
            let offset = min(slice.items.count, i + (after ? 1 : 0))
            return .inside(folder, slice.start + offset)
        }
        guard slice.items.indices.contains(i), !slice.items[i].isGap else {
            return .slot(slice.logicalPage, slice.start + i)
        }
        let id = slice.items[i].id
        if group { return .group(id, name) }
        return after ? .after(id) : .before(id)
    }
}
