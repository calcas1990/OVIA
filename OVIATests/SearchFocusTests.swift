import AppKit
import XCTest
@testable import OVIA

final class SearchFocusTests: XCTestCase {
    @MainActor func testAutoFocusSearchAndDoubleEscapeFlow() async throws {
        let dir = TestPaths.unique("SearchFocus")
        let host = Controller()
        let session = Session(directory: dir)
        host.s = session
        session.host = host
        session.state.preferences.pinned = true
        session.state.preferences.animate = false
        defer {
            host.closeSurfaces()
            try? FileManager.default.removeItem(at: dir)
        }

        // 1. Window mode auto-focuses search field
        host.show(.window)
        try await Task.sleep(for: .milliseconds(150))
        let windowField = try XCTUnwrap(host.searchField)
        XCTAssertNotNil(windowField.currentEditor(), "Window mode should auto-focus search field")
        XCTAssertTrue(host.main?.firstResponder === windowField.currentEditor())

        // 2. First Escape clears query while keeping window visible; second Escape dismisses
        session.query = "Safari"
        host.escape()
        XCTAssertTrue(session.query.isEmpty)
        XCTAssertNotNil(host.main)
        host.escape()
        try await Task.sleep(for: .milliseconds(120))
        XCTAssertNil(host.main)

        // 3. Reopen clears old query and auto-focuses again
        session.query = "Notes"
        host.show(.window)
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertTrue(session.query.isEmpty)
        let reopenedField = try XCTUnwrap(host.searchField)
        XCTAssertNotNil(reopenedField.currentEditor(), "Reopening window mode should re-focus search field")

        // 4. Full Screen mode also auto-focuses search field
        host.show(.full)
        try await Task.sleep(for: .milliseconds(150))
        let fullField = try XCTUnwrap(host.searchField)
        XCTAssertNotNil(fullField.currentEditor(), "Full Screen mode should auto-focus search field")

        // 5. Organize mode does NOT auto-focus search field
        host.organize(quick: false)
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertFalse(host.shouldAutoFocusSearch)
        if let editField = host.searchField {
            XCTAssertNil(editField.currentEditor(), "Organize mode must not auto-focus main search field")
        }
        host.endEdit(save: false)

        // 6. Expanded mode has no search field
        session.state.panel = Layout.panel(icon: 64)
        session.state.panel.move([UUID()], to: .end(0))
        host.show(.quick)
        try await Task.sleep(for: .milliseconds(120))
        XCTAssertFalse(host.shouldAutoFocusSearch)
    }
}
