import AppKit

// Explicit local integration check. Re-activate Finder without opening a document.
@main enum LaunchCheck {
    @MainActor static func main() async throws {
        let root = ProcessInfo.processInfo.environment["OVIA_OUTPUT_DIR"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("OVIA-LaunchCheck")
        let index = ApplicationIndex(directory:root)
        index.start(roots:[])
        for _ in 0..<100 where !index.ready { try await Task.sleep(for:.milliseconds(60)) }
        guard let finder = index.records.values.first(where:{ $0.bundleID == "com.apple.finder" && $0.available }) else {
            print("Finder not indexed")
            exit(2)
        }
        let workspace = NSWorkspace.shared
        let active = workspace.frontmostApplication?.bundleIdentifier == finder.bundleID
        var failed = false
        index.launch(finder.id) { message in failed = true; print(message) }
        for _ in 0..<40 {
            try await Task.sleep(for:.milliseconds(50))
            if workspace.frontmostApplication?.bundleIdentifier == finder.bundleID { break }
        }
        let front = workspace.frontmostApplication?.bundleIdentifier == finder.bundleID
        print("Finder previously active",active,"active after launch",front,"error",failed)
        if !front || failed { exit(1) }
    }
}
