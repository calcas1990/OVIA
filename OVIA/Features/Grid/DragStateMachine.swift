import Foundation
import CoreGraphics

/// Explicit interaction state machine for Launchpad-style icon manipulation.
enum DragPhase: Equatable {
    case idle
    case pressed(id: UUID)
    case longPress(id: UUID)
    case lifting(ids: [UUID])
    case dragging(ids: [UUID])
    case reordering(ids: [UUID], hit: GridHit)
    case folderHover(targetID: UUID, index: Int, enteredAt: TimeInterval)
    case folderCreating(targetID: UUID)
    case folderOpening(folderID: UUID)
    case draggingInsideFolder(folderID: UUID)
    case draggingOutsideFolder(fromFolderID: UUID)
    case pageTransition(direction: Int)
    case crossWindowDragging(ids: [UUID])
    case dropping
    case cancelling
    case settling

    var isActiveDrag: Bool {
        switch self {
        case .lifting, .dragging, .reordering, .folderHover, .folderCreating,
             .folderOpening, .draggingInsideFolder, .draggingOutsideFolder,
             .pageTransition, .crossWindowDragging:
            return true
        default:
            return false
        }
    }

    var hoveredFolderTarget: Int? {
        if case .folderHover(_, let index, _) = self { return index }
        return nil
    }
}

/// Manages drag phase transitions with hysteresis locking so a hovered grouping
/// target is never pushed away by the reordering engine.
struct DragStateTracker {
    private(set) var phase: DragPhase = .idle
    let groupDwellDuration: TimeInterval = 0.36
    let folderOpenDuration: TimeInterval = 0.36
    let edgeTurnDuration: TimeInterval = 0.48
    let folderExitDuration: TimeInterval = 0.18

    mutating func beginPress(_ id: UUID) {
        phase = .pressed(id: id)
    }

    mutating func enterLongPress(_ id: UUID) {
        guard case .pressed(let current) = phase, current == id else { return }
        phase = .longPress(id: id)
    }

    mutating func lift(_ ids: [UUID], insideFolder: UUID?) {
        if let insideFolder {
            phase = .draggingInsideFolder(folderID: insideFolder)
        } else {
            phase = .lifting(ids: ids)
        }
    }

    mutating func enterCrossWindow(_ ids: [UUID]) {
        phase = .crossWindowDragging(ids: ids)
    }

    mutating func enterDropping() {
        phase = .dropping
    }

    mutating func cancel() {
        phase = .cancelling
    }

    mutating func settle() {
        phase = .settling
    }

    mutating func reset() {
        phase = .idle
    }

    mutating func exitFolder(from folderID: UUID) {
        phase = .draggingOutsideFolder(fromFolderID: folderID)
    }

    /// Evaluates whether the drag should stay locked in `folderHover`, promote to
    /// `folderCreating` / `folderOpening`, or fall back to `reordering`.
    mutating func updateHover(ids: [UUID],
                              hit: GridHit,
                              point: CGPoint,
                              metrics: GridMetrics,
                              items: [Tile],
                              canGroup: Bool,
                              folders: Set<UUID>,
                              now: TimeInterval) -> (groupReady: Bool, lockedTargetIndex: Int?) {
        guard canGroup, folders.isDisjoint(with: ids) else {
            phase = .reordering(ids: ids, hit: hit)
            return (false, nil)
        }

        // Hysteresis: if already hovering a target, stay locked until cursor clearly leaves exit zone.
        if case .folderHover(let targetID, let lockedIndex, let enteredAt) = phase,
           items.indices.contains(lockedIndex),
           items[lockedIndex].id == targetID,
           metrics.isInsideFolderExitZone(point, index: lockedIndex) {
            if now - enteredAt >= groupDwellDuration {
                phase = items[lockedIndex].isFolder ? .folderOpening(folderID: targetID) : .folderCreating(targetID: targetID)
                return (true, lockedIndex)
            }
            return (false, lockedIndex)
        }

        if case .folderCreating(let targetID) = phase,
           let idx = items.firstIndex(where: { $0.id == targetID }),
           metrics.isInsideFolderExitZone(point, index: idx) {
            return (true, idx)
        }

        if case .folderOpening(let targetID) = phase,
           let idx = items.firstIndex(where: { $0.id == targetID }),
           metrics.isInsideFolderExitZone(point, index: idx) {
            return (true, idx)
        }

        if case .center(let i) = hit,
           items.indices.contains(i),
           !items[i].isGap,
           !ids.contains(items[i].id) {
            let target = items[i]
            phase = .folderHover(targetID: target.id, index: i, enteredAt: now)
            return (false, i)
        }

        phase = .reordering(ids: ids, hit: hit)
        return (false, nil)
    }
}
