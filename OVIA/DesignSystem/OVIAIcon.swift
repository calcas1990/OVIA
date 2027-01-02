import SwiftUI

struct OVIAIcon: View {
    enum Glyph: CaseIterable {
        case brandMark
        case search, organize, settings, done, cancel, back, previous, next, lock, unlock
        case add, delete, edit, folder, importFile, exportFile, restore, refresh, presets
        case keyboard, show, hide, full, window, panel, grid, about, storage, empty
        case returnAll, putAllBack, savePreset, quit
    }

    let glyph: Glyph
    let size: CGFloat
    init(_ glyph: Glyph, size: CGFloat = 18) {
        self.glyph = glyph
        self.size = size
    }

    var scaledPath: Path {
        geometry.applying(.init(scaleX: size / 24, y: size / 24))
    }

    private var strokeWidth: CGFloat {
        glyph == .brandMark ? max(1.25, size * 1.65 / 24) : max(1.1, size * 1.7 / 24)
    }

    var body: some View {
        scaledPath
            .stroke(style: StrokeStyle(lineWidth: strokeWidth, lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }

    /// Renders concrete @2x and @3x opaque-black bitmap representations so macOS 26/27
    /// Liquid Glass NSMenu items always display crisp template icons without blank gutters.
    static func templateImage(_ glyph: Glyph, size: CGFloat) -> NSImage {
        let icon = OVIAIcon(glyph, size: size)
        let lineWidth = glyph == .brandMark ? max(1.3, size * 1.65 / 24) : max(1.3, size * 1.8 / 24)
        let image = NSImage(size: NSSize(width: size, height: size))
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        for scale in [2, 3] {
            let px = max(1, Int((size * CGFloat(scale)).rounded()))
            guard let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: px,
                pixelsHigh: px,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            ) else { continue }
            rep.size = NSSize(width: size, height: size)
            guard let ctx = CGContext(
                data: rep.bitmapData,
                width: px,
                height: px,
                bitsPerComponent: 8,
                bytesPerRow: rep.bytesPerRow,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { continue }
            ctx.clear(CGRect(x: 0, y: 0, width: px, height: px))
            ctx.setShouldAntialias(true)
            ctx.setAllowsAntialiasing(true)
            // Flip Y so geometry coordinates match SwiftUI top-left origin.
            ctx.translateBy(x: 0, y: CGFloat(px))
            ctx.scaleBy(x: CGFloat(scale), y: -CGFloat(scale))
            ctx.addPath(icon.scaledPath.cgPath)
            ctx.setLineWidth(lineWidth)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.setStrokeColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
            ctx.strokePath()
            image.addRepresentation(rep)
        }
        image.isTemplate = true
        return image
    }

    private var geometry: Path {
        var path = Path()
        func line(_ points: (CGFloat, CGFloat)...) {
            path.addLines(points.map { CGPoint(x: $0.0, y: $0.1) })
        }
        func box(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ radius: CGFloat = 2) {
            path.addRoundedRect(in: CGRect(x: x, y: y, width: width, height: height),
                                cornerSize: CGSize(width: radius, height: radius), style: .continuous)
        }
        func circle(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat) {
            path.addEllipse(in: CGRect(x: x-radius, y: y-radius, width: radius*2, height: radius*2))
        }

        switch glyph {
        case .brandMark:
            box(2.5, 2.5, 19, 19, 5.0)
            path.addEllipse(in: CGRect(x: 7.45, y: 7.25, width: 9.1, height: 9.5))
        case .search:
            circle(10.5,10.5,7)
            line((16,16),(21,21))
        case .settings:
            line((3,8),(7,8)); circle(10,8,3); line((13,8),(21,8))
            line((3,16),(11,16)); circle(14,16,3); line((17,16),(21,16))
        case .done: line((4,12),(10,18),(20,6))
        case .cancel: line((5,5),(19,19)); line((5,19),(19,5))
        case .back, .previous:
            line((15,5),(8,12),(15,19))
            if glyph == .back { line((8,12),(21,12)) }
        case .next: line((9,5),(16,12),(9,19))
        case .lock, .unlock:
            box(4,10,16,11,3)
            path.move(to: CGPoint(x: 7,y: 10))
            path.addLine(to: CGPoint(x: 7,y: 7))
            path.addArc(center: CGPoint(x: 12,y: 7), radius: 5, startAngle: .degrees(180), endAngle: .degrees(360), clockwise: false)
            if glyph == .lock { path.addLine(to: CGPoint(x: 17,y: 10)) }
            line((12,15),(12,17))
        case .add: line((12,4),(12,20)); line((4,12),(20,12))
        case .delete:
            line((3,6),(21,6)); line((9,3),(15,3))
            line((5,6),(6,20),(18,20),(19,6))
            line((10,10),(10,16)); line((14,10),(14,16))
        case .organize, .grid:
            box(3,3,7,7); box(14,3,7,7); box(3,14,7,7)
            if glyph == .grid { box(14,14,7,7) }
            else { line((14,17.5),(21,17.5)); line((17.5,14),(17.5,21)) }
        case .edit: line((4,20),(5,15),(17,3),(21,7),(9,19),(4,20))
        case .folder:
            box(2.5,7,19,13,3); line((4,7),(4,4),(10,4),(13,7))
        case .importFile, .exportFile:
            line((3,15),(3,20),(21,20),(21,15)); line((12,3),(12,15))
            if glyph == .importFile { line((7,10),(12,15),(17,10)) }
            else { line((7,8),(12,3),(17,8)) }
        case .restore, .refresh:
            path.addArc(center: CGPoint(x: 12,y: 12), radius: 8.5, startAngle: .degrees(155), endAngle: .degrees(-155), clockwise: true)
            line((4,3),(4,9),(10,9))
            if glyph == .restore { line((12,8),(12,13),(15,15)) }
        case .presets: box(3,4,15,12,3); line((7,20),(18,20),(21,17),(21,9))
        case .keyboard:
            box(2,5,20,14,3)
            for x in stride(from: CGFloat(6), through: 18, by: 4) { line((x,10),(x+0.2,10)) }
            line((8,15),(16,15))
        case .show, .hide:
            path.move(to: CGPoint(x: 2,y: 12))
            path.addQuadCurve(to: CGPoint(x: 22,y: 12), control: CGPoint(x: 12,y: -1))
            path.addQuadCurve(to: CGPoint(x: 2,y: 12), control: CGPoint(x: 12,y: 25))
            circle(12,12,3)
            if glyph == .hide { line((4,4),(20,20)) }
        case .full:
            line((3,9),(3,4),(9,4)); line((15,4),(21,4),(21,9))
            line((3,15),(3,20),(9,20)); line((15,20),(21,20),(21,15))
        case .window: box(2,4,20,16,3); line((2,9),(22,9))
        case .panel: box(4,3,16,12,3); line((10,15),(12,17),(14,15)); line((4,21),(20,21))
        case .about: circle(12,12,9); line((12,8),(12,8.2)); line((12,12),(12,16))
        case .storage: box(3,4,18,16,3); line((3,13),(21,13)); line((16,16.5),(17,16.5))
        case .empty: circle(12,12,8)
        case .putAllBack, .returnAll:
            // Direction-independent stacked-card `+` (Put All Back) and `-` (Return All) glyphs
            // so moving the Unorganized window left/right/above/below never makes arrows misleading.
            box(3.5, 3.5, 13.5, 13.5, 3.0)
            path.move(to: CGPoint(x: 8.0, y: 20.5))
            path.addLine(to: CGPoint(x: 17.5, y: 20.5))
            path.addArc(tangent1End: CGPoint(x: 20.5, y: 20.5),
                        tangent2End: CGPoint(x: 20.5, y: 17.5),
                        radius: 3.0)
            path.addLine(to: CGPoint(x: 20.5, y: 8.0))
            line((7.0, 10.25), (13.5, 10.25))
            if glyph == .putAllBack {
                line((10.25, 7.0), (10.25, 13.5))
            }
        case .savePreset:
            box(4, 4, 16, 16, 3)
            line((8, 4), (8, 9), (15.5, 9), (15.5, 4))
            box(7.5, 13.5, 9, 6.5, 1.5)
        case .quit:
            path.addArc(center: CGPoint(x: 12, y: 13), radius: 7.5, startAngle: .degrees(-50), endAngle: .degrees(230), clockwise: false)
            line((12, 3.5), (12, 12))
        }
        return path
    }
}

struct IconActionStyle: ButtonStyle {
    var dimWhenDisabled: Bool = true
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        Feedback(label: configuration.label,
                 pressed: configuration.isPressed,
                 reduced: reduced,
                 enabled: enabled,
                 dimWhenDisabled: dimWhenDisabled)
    }

    private struct Feedback: View {
        let label: ButtonStyleConfiguration.Label
        let pressed, reduced, enabled, dimWhenDisabled: Bool
        @State private var hovered = false

        var body: some View {
            label
            .frame(minWidth: 28, minHeight: 28)
            .contentShape(Rectangle())
            .onHover { hovered = $0 }
            .background(.primary.opacity(pressed ? 0.12 : hovered && enabled ? 0.07 : 0), in: Circle())
            .scaleEffect(pressed && !reduced ? 0.94 : 1)
            .opacity(enabled || !dimWhenDisabled ? 1 : 0.4)
            .animation(reduced ? nil : .easeOut(duration: 0.08), value: pressed)
            .animation(reduced ? nil : .easeOut(duration: 0.12), value: hovered)
        }
    }
}

extension Button where Label == SwiftUI.Label<Text, OVIAIcon> {
    init(_ title: String, icon: OVIAIcon.Glyph, role: ButtonRole? = nil, action: @escaping () -> Void) {
        self.init(role: role, action: action) {
            SwiftUI.Label { Text(title) } icon: { OVIAIcon(icon, size: 16) }
        }
    }
}

/// Pure vector geometry derived directly from OVIA-Brand-Kit/Wordmark/OVIA-Rounded-Ink.svg
/// (viewBox 1320x504, group translate(110, 100)) for razor-sharp Retina rendering.
struct OVIAWordmarkShape: Shape {
    private static let designWidth: CGFloat = 1320
    private static let designHeight: CGFloat = 504

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width / Self.designWidth, rect.height / Self.designHeight)
        let offsetX = rect.minX + (rect.width - Self.designWidth * scale) * 0.5
        let offsetY = rect.minY + (rect.height - Self.designHeight * scale) * 0.5
        let base = CGAffineTransform(translationX: offsetX, y: offsetY)
            .scaledBy(x: scale, y: scale)
            .translatedBy(x: 110, y: 100)

        var path = Path()

        // O (even-odd outer and inner ellipses)
        var oPath = Path()
        oPath.addEllipse(in: CGRect(x: 0, y: -3, width: 304, height: 310))
        oPath.addEllipse(in: CGRect(x: 37, y: 32, width: 230, height: 240))
        path.addPath(oPath, transform: base)

        // V and rotated A share the same rounded stroke geometry
        var vShape = Path()
        vShape.move(to: CGPoint(x: 1, y: 24))
        vShape.addCurve(to: CGPoint(x: 11, y: 1), control1: CGPoint(x: -3, y: 14), control2: CGPoint(x: 2, y: 4))
        vShape.addCurve(to: CGPoint(x: 35, y: 12), control1: CGPoint(x: 21, y: -3), control2: CGPoint(x: 31, y: 2))
        vShape.addLine(to: CGPoint(x: 139, y: 252))
        vShape.addQuadCurve(to: CGPoint(x: 149, y: 252), control: CGPoint(x: 144, y: 265))
        vShape.addLine(to: CGPoint(x: 253, y: 12))
        vShape.addCurve(to: CGPoint(x: 277, y: 1), control1: CGPoint(x: 257, y: 2), control2: CGPoint(x: 267, y: -3))
        vShape.addCurve(to: CGPoint(x: 287, y: 24), control1: CGPoint(x: 286, y: 4), control2: CGPoint(x: 291, y: 14))
        vShape.addLine(to: CGPoint(x: 174, y: 283))
        vShape.addCurve(to: CGPoint(x: 144, y: 304), control1: CGPoint(x: 168, y: 297), control2: CGPoint(x: 158, y: 304))
        vShape.addCurve(to: CGPoint(x: 114, y: 283), control1: CGPoint(x: 130, y: 304), control2: CGPoint(x: 120, y: 297))
        vShape.closeSubpath()

        path.addPath(vShape, transform: base.translatedBy(x: 338, y: 0))

        // I (capsule bar)
        var iPath = Path()
        iPath.addRoundedRect(in: CGRect(x: 701, y: 0, width: 36, height: 304), cornerSize: CGSize(width: 18, height: 18))
        path.addPath(iPath, transform: base)

        // A (V rotated 180 deg around origin then translated (1100, 304))
        let aTransform = base.translatedBy(x: 1100, y: 304).rotated(by: .pi)
        path.addPath(vShape, transform: aTransform)

        return path
    }
}

struct OVIAWordmarkView: View {
    var body: some View {
        OVIAWordmarkShape()
            .fill(.primary, style: FillStyle(eoFill: true, antialiased: true))
            .aspectRatio(1320.0 / 504.0, contentMode: .fit)
            .accessibilityLabel("OVIA")
    }
}

/// Crisp dark-circle white `+` / `-` corner badge rendered in Organize Mode (Dual-Window and Expanded Organize).
struct QuickOrganizeBadge: View {
    enum Kind { case add, remove }
    let kind: Kind
    var isPressed: Bool = false
    var isHovered: Bool = false

    static let visualDiameter: CGFloat = 19
    static let hitTargetSize: CGFloat = 26
    /// Center inset from the icon's top-right corner so the badge sits cleanly on the squircle shoulder.
    static let cornerCenterInset: CGFloat = 4

    var body: some View {
        ZStack {
            Circle()
                .fill(Color.black.opacity(isHovered ? 0.95 : 0.88))
                .overlay {
                    Circle()
                        .strokeBorder(Color.white.opacity(isHovered ? 0.45 : 0.28), lineWidth: 0.85)
                }
                .shadow(color: Color.black.opacity(0.24), radius: 2.2, x: 0, y: 1)

            Canvas { context, size in
                let cx = size.width * 0.5
                let cy = size.height * 0.5
                let arm: CGFloat = 4.1
                var p = Path()
                p.move(to: CGPoint(x: cx - arm, y: cy))
                p.addLine(to: CGPoint(x: cx + arm, y: cy))
                if kind == .add {
                    p.move(to: CGPoint(x: cx, y: cy - arm))
                    p.addLine(to: CGPoint(x: cx, y: cy + arm))
                }
                context.stroke(p, with: .color(.white), style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
            }
        }
        .frame(width: Self.visualDiameter, height: Self.visualDiameter)
        .scaleEffect(isPressed ? 0.88 : (isHovered ? 1.05 : 1.0))
        .animation(.easeOut(duration: 0.10), value: isPressed)
        .animation(.easeOut(duration: 0.12), value: isHovered)
    }
}
