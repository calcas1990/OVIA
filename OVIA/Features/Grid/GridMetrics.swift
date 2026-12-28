import Foundation
import CoreGraphics

/// A physical page is a viewport onto a logical page. Never store its limits.
struct GridSlice {
    var logicalPage: Int
    var start: Int
    var items: [Tile]

    static func split(_ pages: [[Tile]], capacity: Int) -> [GridSlice] {
        var result: [GridSlice] = []
        for (page, tiles) in (pages.isEmpty ? [[]] : pages).enumerated() {
            for start in stride(from: 0, to: max(1, tiles.count), by: max(1, capacity)) {
                result.append(GridSlice(logicalPage: page, start: start,
                                        items: Array(tiles.dropFirst(start).prefix(capacity))))
            }
        }
        return result
    }
}

enum GridHit: Equatable {
    case before(Int), after(Int), center(Int)

    var index: Int {
        switch self {
        case .before(let n), .after(let n), .center(let n): n
        }
    }
}

struct GridInsets: Equatable {
    let horizontal: CGFloat
    let topGap: CGFloat
    let bottomGap: CGFloat
    let dotsBottom: CGFloat
    let headerHeight: CGFloat

    static func window(for size: CGSize) -> GridInsets {
        let h = min(110, max(48, (size.width * 0.11).rounded()))
        let top = min(60, max(30, (size.height * 0.062).rounded()))
        let bottom = min(50, max(24, (size.height * 0.052).rounded()))
        let dots = min(32, max(20, (size.height * 0.036).rounded()))
        return GridInsets(horizontal: h, topGap: max(12, top - 22), bottomGap: bottom, dotsBottom: dots, headerHeight: 76)
    }

    static func fullScreen(for size: CGSize) -> GridInsets {
        let h = min(220, max(80, (size.width * 0.11).rounded()))
        let top = min(84, max(40, (size.height * 0.06).rounded()))
        let bottom = min(72, max(32, (size.height * 0.05).rounded()))
        let dots = min(44, max(28, (size.height * 0.036).rounded()))
        // Move the search field into the existing gap without shifting the icon rows.
        return GridInsets(horizontal: h, topGap: 8, bottomGap: bottom, dotsBottom: dots, headerHeight: 76 + top)
    }
}

struct GridMetrics: Equatable {
    let columns: Int, rows: Int
    let icon: CGFloat, width: CGFloat, height: CGFloat
    let origin: CGPoint
    let caption: CGFloat

    /// Computes proportional minimum window size for fixed columns/rows so icons,
    /// captions, margins, and top toolbar never clip or overlap.
    static func minimumWindowSize(columns: Int = Layout.defaultColumns,
                                  rows: Int = Layout.defaultRows,
                                  showNames: Bool = true,
                                  fontSize: Double = 13.0) -> CGSize {
        let cols = max(1, columns)
        let rws = max(1, rows)
        let minIcon: CGFloat = 44
        let minColGap: CGFloat = 20
        let minRowGap: CGFloat = 14
        let caption: CGFloat = showNames ? ceil(fontSize * 1.45) + 6 : 0
        let minGridW = CGFloat(cols) * minIcon + CGFloat(max(0, cols - 1)) * minColGap
        let minGridH = CGFloat(rws) * (minIcon + caption) + CGFloat(max(0, rws - 1)) * minRowGap
        let minW = max(560, minGridW + 48 * 2 + 24)
        let minH = max(460, minGridH + 76 + 12 + 24 + 22 + 22)
        return CGSize(width: ceil(minW), height: ceil(minH))
    }

    init(size: CGSize,
         layout: Layout,
         caption: CGFloat,
         previous: GridMetrics? = nil,
         quickCount: Int? = nil,
         fullScreen: Bool = false) {
        let density = min(2, max(layout.density, 0))
        if let count = quickCount {
            // Compact auto-sized Quick Panel layout (never shows app names, exact row/col spacing).
            self.caption = 0
            let gap = CGFloat([18, 24, 32][density])
            let targetIcon = min(84, max(48, CGFloat(layout.icon)))
            let desiredCols = layout.columns > 0 ? layout.columns : QuickPanelPositioner.columns(for: max(1, count))
            let fitCols = max(1, min(desiredCols, Int((size.width + gap + 0.5) / (targetIcon + gap))))
            columns = max(1, fitCols)
            rows = max(1, (max(1, count) + columns - 1) / columns)
            let cellW = (size.width - CGFloat(max(0, columns - 1)) * gap) / CGFloat(columns)
            let cellH = (size.height - CGFloat(max(0, rows - 1)) * gap) / CGFloat(rows)
            let side = min(targetIcon, max(40, min(cellW, cellH)))
            icon = side
            width = side + gap
            height = side + gap
            let gridW = CGFloat(columns) * side + CGFloat(max(0, columns - 1)) * gap
            let gridH = CGFloat(rows) * side + CGFloat(max(0, rows - 1)) * gap
            origin = CGPoint(x: (size.width - gridW) * 0.5 - gap * 0.5,
                             y: max(0, (size.height - gridH) * 0.5 - gap * 0.5))
            return
        }

        // Fixed logical columns & rows during resize (default 6×4 window, 7×5 full screen).
        let defaultCols = fullScreen ? 7 : Layout.defaultColumns
        let defaultRows = fullScreen ? 5 : Layout.defaultRows
        let fixedCols = layout.columns > 0 ? layout.columns : defaultCols
        let fixedRows = layout.rows > 0 ? layout.rows : defaultRows
        columns = max(1, fixedCols)
        rows = max(1, fixedRows)

        // Baseline design-space grid metrics scaled uniformly to fit available space.
        let baseIcon = min(104, max(56, CGFloat(layout.icon)))
        let baseColGap = CGFloat([24, 36, 48][density])
        let baseRowGap = CGFloat([16, 26, 36][density])
        let baseCaption = caption

        // Include full per-column/per-row cell stride so `columns * width <= size.width`
        // and `rows * height <= size.height` always hold.
        let baseCellW = baseIcon + baseColGap
        let baseCellH = baseIcon + baseCaption + baseRowGap
        let baseGridW = CGFloat(columns) * baseCellW
        let baseGridH = CGFloat(rows) * baseCellH

        let scaleX = max(0.1, size.width / max(1, baseGridW))
        let scaleY = max(0.1, size.height / max(1, baseGridH))
        let maxScale: CGFloat = fullScreen ? 1.55 : 1.32
        let uniformScale = min(maxScale, min(scaleX, scaleY))

        let maxIcon: CGFloat = fullScreen ? 128 : 96
        let minIcon: CGFloat = 40
        let computedIcon = min(maxIcon, max(minIcon, baseIcon * uniformScale))
        // Keep generous balanced spacing on ultra-wide Full Screen displays.
        let effectiveScale = computedIcon / baseIcon
        let colGap = baseColGap * effectiveScale * (fullScreen ? 1.35 : 1.0)
        let rowGap = baseRowGap * effectiveScale * (fullScreen ? 1.35 : 1.0)
        let scaledCaption = baseCaption > 0 ? max(16, baseCaption * effectiveScale) : 0

        let rawWidth = computedIcon + colGap
        let rawHeight = computedIcon + scaledCaption + rowGap
        self.width = min(rawWidth, size.width / CGFloat(columns))
        self.height = min(rawHeight, size.height / CGFloat(rows))
        self.icon = min(computedIcon, max(minIcon, min(self.width - 8, self.height - scaledCaption - 4)))
        self.caption = scaledCaption

        let totalW = CGFloat(columns) * self.width
        let totalH = CGFloat(rows) * self.height
        self.origin = CGPoint(x: (size.width - totalW) / 2,
                              y: (size.height - totalH) / 2)
    }

    func iconCenter(_ index: Int) -> CGPoint {
        .init(x: origin.x + (CGFloat(index % columns) + 0.5) * width,
              y: origin.y + (CGFloat(index / columns) + 0.5) * height - caption * 0.5)
    }

    /// Distinguishes the central grouping zone (~62% of icon width/height)
    /// from left/right insertion edges.
    func hit(_ point: CGPoint) -> GridHit {
        let col = min(columns - 1, max(0, Int((point.x - origin.x) / width)))
        let row = min(rows - 1, max(0, Int((point.y - origin.y) / height)))
        let index = row * columns + col
        let center = iconCenter(index)
        let dx = point.x - center.x
        let dy = point.y - center.y
        if abs(dx) <= icon * 0.31 && abs(dy) <= icon * 0.31 {
            return .center(index)
        }
        return dx < 0 ? .before(index) : .after(index)
    }

    /// Slightly wider exit radius (hysteresis) so folder hover doesn't flicker.
    func isInsideFolderExitZone(_ point: CGPoint, index: Int) -> Bool {
        let center = iconCenter(index)
        return abs(point.x - center.x) <= icon * 0.38 && abs(point.y - center.y) <= icon * 0.38
    }
}
