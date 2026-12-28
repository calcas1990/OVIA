import Foundation
import CoreGraphics

enum DockSide: String, Equatable, Codable {
    case bottom
    case left
    case right
}

/// Read-only snapshot of public Dock preferences. Never writes or modifies system Dock settings.
struct DockConfiguration: Equatable {
    var orientation: DockSide
    var tileSize: CGFloat
    var magnificationEnabled: Bool
    var largeSize: CGFloat
    var autoHide: Bool

    static let fallback = DockConfiguration(
        orientation: .bottom,
        tileSize: 48,
        magnificationEnabled: false,
        largeSize: 80,
        autoHide: false
    )

    static func readCurrent() -> DockConfiguration {
        guard let defaults = UserDefaults(suiteName: "com.apple.dock") else {
            return .fallback
        }
        let rawOrientation = defaults.string(forKey: "orientation")?.lowercased() ?? "bottom"
        let orientation = DockSide(rawValue: rawOrientation) ?? .bottom
        let rawTile = defaults.double(forKey: "tilesize")
        let tile = rawTile > 16 ? CGFloat(min(128, rawTile)) : 48
        let magnified = defaults.bool(forKey: "magnification")
        let rawLarge = defaults.double(forKey: "largesize")
        let large = rawLarge > 16 ? CGFloat(min(160, max(tile, rawLarge))) : max(tile, 80)
        let autoHide = defaults.bool(forKey: "autohide")
        return DockConfiguration(
            orientation: orientation,
            tileSize: tile,
            magnificationEnabled: magnified,
            largeSize: large,
            autoHide: autoHide
        )
    }

    /// Approximate static thickness of the Dock shelf (icon size + padding + indicator strip).
    var estimatedBaseThickness: CGFloat {
        tileSize + 18
    }

    /// Approximate extent of the icon under magnification when cursor is at distance `d`
    /// along the Dock axis from the icon center.
    func magnifiedExtent(distanceFromCursor d: CGFloat) -> CGFloat {
        guard magnificationEnabled, largeSize > tileSize else { return tileSize }
        let influence = max(tileSize * 3.8, largeSize * 2.2)
        if abs(d) >= influence { return tileSize }
        // Smooth cosine bell curve matching Dock magnification falloff.
        let t = (cos(.pi * abs(d) / influence) + 1) * 0.5
        return tileSize + (largeSize - tileSize) * t
    }

    /// Approximate lateral displacement of an anchor icon caused by a nearby magnified icon.
    /// When the cursor is to the left of OVIA (d > 0), OVIA shifts slightly right (+);
    /// when the cursor is to the right of OVIA (d < 0), OVIA shifts slightly left (-).
    func lateralShiftForAnchor(anchorCoord: CGFloat, cursorCoord: CGFloat) -> CGFloat {
        guard magnificationEnabled, largeSize > tileSize else { return 0 }
        let delta = anchorCoord - cursorCoord
        let distance = abs(delta)
        let radius = max(tileSize * 3.8, largeSize * 2.2)
        guard distance < radius * 2 else { return 0 }
        // Integrate the extra width of all intervening tiles, using their mean
        // magnified pitch. The previous single-neighbor cap lost the arrow.
        let d = min(distance, radius)
        let pitch = (tileSize + largeSize) * 0.5
        let extra = (largeSize - tileSize) * (d + radius / .pi * sin(.pi * d / radius)) / (2 * pitch)
        let falloff = min(1, 2 - distance / radius)
        return (delta > 0 ? extra : -extra) * falloff
    }
}
