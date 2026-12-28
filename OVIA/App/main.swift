import AppKit

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let controller = Controller()
    app.delegate = controller
    withExtendedLifetime(controller) { app.run() }
}
