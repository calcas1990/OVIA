import SwiftUI

@MainActor
final class IconCache {
    static let shared = IconCache()
    private let images = NSCache<NSString, CGImage>()
    private var inFlight = [String: Task<CGImage?, Never>]()
    private let pressure = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
    private var generation = 0

    private init() {
        images.countLimit = 160
        images.totalCostLimit = 16 * 1024 * 1024
        pressure.setEventHandler { [weak self] in self?.clear() }
        pressure.activate()
    }

    func clear() {
        generation &+= 1
        for request in inFlight.values { request.cancel() }
        inFlight.removeAll()
        images.removeAllObjects()
    }

    nonisolated private static func isCanonicalAppPath(_ path: String) -> Bool {
        guard path.hasPrefix("/"),
              path != "/Applications/Safari.app",
              path.lowercased().hasSuffix(".app"),
              !path.hasSuffix("/.app"),
              !path.contains("/../"),
              !path.contains("/./"),
              !path.contains("//")
        else { return false }
        return true
    }

    // Use the canonical bundle icon without Finder's alias badge on symbolic links or aliases.
    // Fast-paths already canonicalized `.app` paths to avoid redundant synchronous filesystem resolution.
    nonisolated private static func originalIcon(_ path: String) -> NSImage {
        let safari = "/System/Cryptexes/App/System/Applications/Safari.app"
        let source: String
        if path == "/Applications/Safari.app" && FileManager.default.fileExists(atPath: safari) {
            source = safari
        } else if isCanonicalAppPath(path) {
            source = path
        } else if let resolved = AppDiscovery.resolveBundleURL(URL(fileURLWithPath: path)) {
            source = resolved.path
        } else {
            source = path
        }
        return NSWorkspace.shared.icon(forFile: source)
    }

    /// Clean transparent NSImage for dragging previews — never captures cell chrome or labels.
    func cleanDragImage(for path: String, size: CGFloat) -> NSImage {
        let icon = Self.originalIcon(path)
        let target = NSSize(width: size, height: size)
        return NSImage(size: target, flipped: false) { rect in
            NSGraphicsContext.current?.imageInterpolation = .high
            icon.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1.0)
            return true
        }
    }

    /// Clean transparent composite thumbnail for dragging a folder tile.
    func cleanFolderDragImage(paths: [String], size: CGFloat) -> NSImage {
        let target = NSSize(width: size, height: size)
        return NSImage(size: target, flipped: false) { rect in
            NSGraphicsContext.current?.imageInterpolation = .high
            let box = rect.insetBy(dx: size * 0.05, dy: size * 0.05)
            let bg = NSBezierPath(roundedRect: box, xRadius: size * 0.2, yRadius: size * 0.2)
            NSColor.quaternaryLabelColor.withAlphaComponent(0.35).setFill()
            bg.fill()
            let unit = size * 0.24
            for (i, path) in paths.prefix(9).enumerated() {
                let col = i % 3
                let row = 2 - (i / 3)
                let x = box.midX + CGFloat(col - 1) * unit - unit * 0.45
                let y = box.midY + CGFloat(row - 1) * unit - unit * 0.45
                let icon = Self.originalIcon(path)
                icon.draw(in: NSRect(x: x, y: y, width: unit * 0.9, height: unit * 0.9),
                          from: .zero, operation: .sourceOver, fraction: 1.0)
            }
            return true
        }
    }

    func image(key: String, path: String, pixels: Int) async -> CGImage? {
        if let hit = images.object(forKey: key as NSString) { return hit }
        if let existing = inFlight[key] { return await existing.value }
        let current = generation
        let request = Task.detached(priority: .userInitiated) { () -> CGImage? in
            autoreleasepool {
                guard !Task.isCancelled else { return nil }
                let icon = Self.originalIcon(path)
                var rect = CGRect(x: 0, y: 0, width: pixels, height: pixels)
                guard !Task.isCancelled,
                      let source = icon.cgImage(forProposedRect: &rect, context: nil, hints: nil),
                      let bitmap = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
                                             bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                else { return nil }
                bitmap.interpolationQuality = .high
                bitmap.draw(source, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
                return bitmap.makeImage()
            }
        }
        inFlight[key] = request
        let image = await request.value
        guard current == generation else { return nil }
        inFlight[key] = nil
        if let image { images.setObject(image, forKey: key as NSString, cost: image.height * image.bytesPerRow) }
        return image
    }
}

struct AppIconView: View {
    let record: AppRecord
    let size: CGFloat
    @Environment(\.displayScale) private var displayScale
    @State private var image: CGImage?
    @State private var identity: UUID?

    private var pixels: Int {
        [32, 64, 96, 128, 160, 192, 256, 384, 512].first { CGFloat($0) >= size * displayScale } ?? 512
    }

    private var key: String {
        "\(record.id):\(record.fileID):\(record.available):\(record.version):\(record.modified?.timeIntervalSince1970 ?? 0):\(record.iconRevision):\(pixels)"
    }

    var body: some View {
        Group {
            if record.available, identity == record.id, let image {
                Image(decorative: image, scale: displayScale).resizable().interpolation(.high)
            } else {
                Image(systemName: record.available ? "app" : "questionmark.app")
                    .resizable().scaledToFit().foregroundStyle(.secondary).padding(size * 0.14)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
        .task(id: key) {
            guard record.available, !Task.isCancelled else { return }
            let rendered = await IconCache.shared.image(key: key, path: record.path, pixels: pixels)
            guard !Task.isCancelled else { return }
            identity = record.id
            image = rendered
        }
    }
}
