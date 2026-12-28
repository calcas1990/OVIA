import SwiftUI

struct OVIAIcon: View {
    enum Glyph: CaseIterable {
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
        max(1.1, size * 1.7 / 24)
    }

    var body: some View {
        scaledPath
            .stroke(style: StrokeStyle(lineWidth: strokeWidth, lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }

    static func templateImage(_ glyph: Glyph, size: CGFloat) -> NSImage {
        let icon = OVIAIcon(glyph, size: size)
        let image = NSImage(size: NSSize(width: size, height: size), flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.addPath(icon.scaledPath.cgPath)
            context.setLineWidth(max(1.2, size * 1.7 / 24))
            context.setLineCap(.round)
            context.setLineJoin(.round)
            NSColor.labelColor.setStroke()
            context.strokePath()
            return true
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
        case .returnAll:
            line((3.5, 12), (16, 12))
            line((11, 7), (16, 12), (11, 17))
            line((20, 5.5), (20, 18.5))
        case .putAllBack:
            line((4, 5.5), (4, 18.5))
            line((20.5, 12), (8, 12))
            line((13, 7), (8, 12), (13, 17))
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
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        Feedback(label: configuration.label, pressed: configuration.isPressed, reduced: reduced, enabled: enabled)
    }

    private struct Feedback: View {
        let label: ButtonStyleConfiguration.Label
        let pressed, reduced, enabled: Bool
        @State private var hovered = false

        var body: some View {
            label
            .frame(minWidth: 28, minHeight: 28)
            .contentShape(Rectangle())
            .onHover { hovered = $0 }
            .background(.primary.opacity(pressed ? 0.12 : hovered && enabled ? 0.07 : 0), in: Circle())
            .scaleEffect(pressed && !reduced ? 0.94 : 1)
            .opacity(enabled ? 1 : 0.4)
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
