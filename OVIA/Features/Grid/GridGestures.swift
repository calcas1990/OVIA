import Foundation
import CoreGraphics

struct GridHover {
    enum Region: Equatable { case before(Int), center(Int), edge(Int), folderExit }
    private var current: Region?
    private var since: TimeInterval = 0

    mutating func dwell(_ region: Region, now: TimeInterval) -> Bool {
        if current != region {
            current = region
            since = now
        }
        switch region {
        case .center: return now - since >= 0.36
        case .before: return false
        case .folderExit: return now - since >= 0.18
        case .edge:
            guard now - since >= 0.48 else { return false }
            since = .infinity
            return true
        }
    }

    mutating func reset() {
        current = nil
        since = 0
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
