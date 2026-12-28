import Foundation

enum TestPaths {
    static var root: URL {
        if let custom = ProcessInfo.processInfo.environment["OVIA_TEST_ROOT"], !custom.isEmpty {
            return URL(fileURLWithPath: custom)
        }
        return FileManager.default.temporaryDirectory.appendingPathComponent("OVIA-Tests")
    }

    static func unique(_ name: String) -> URL {
        let url = root.appendingPathComponent(name).appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
