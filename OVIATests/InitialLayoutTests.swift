import XCTest
@testable import OVIA

final class InitialLayoutTests: XCTestCase {
    func testPerModeDefaultsAndFixedOverride() {
        var layout = Workspace().active
        func capacity(_ full: Bool) -> Int {
            let m = GridMetrics(size: .init(width: 1080, height: 720), layout: layout, caption: 25, fullScreen: full)
            return m.columns * m.rows
        }
        XCTAssertEqual(capacity(false), 24)
        XCTAssertEqual(capacity(true), 35)
        layout.columns = 9
        layout.rows = 6
        XCTAssertEqual(capacity(false), 54)
        XCTAssertEqual(capacity(true), 54)
    }

    @MainActor func testRealBootstrapAndRelaunch() async throws {
        let root = TestPaths.unique("InitialLayout")
        let session = Session(directory: root)
        session.start()
        XCTAssertTrue(session.flush())
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("state.json").path))
        for _ in 0..<100 where !session.index.ready { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertTrue(session.index.ready)
        let initial = session.state.active
        let records = session.index.records
        XCTAssertEqual(initial.appIDs.prefix(3).compactMap { records[$0]?.bundleID },
                       ["com.apple.AppStore", "com.apple.Safari", "com.apple.mail"])
        XCTAssertTrue(initial.pages[0].contains { tile in tile.children.contains { records[$0]?.bundleID == "com.apple.Terminal" } })
        XCTAssertEqual(Set(initial.appIDs), Set(records.values.filter { $0.available && !$0.filtered }.map(\.id)))
        XCTAssertTrue(session.state.panel.appIDs.isEmpty)
        XCTAssertEqual(Session(directory: root).state.active, initial)

        session.move([initial.appIDs[1]], to: .group(initial.appIDs[0], "Custom"))
        XCTAssertTrue(session.flush())
        let restored = Session(directory: root)
        restored.start()
        for _ in 0..<100 where !restored.index.ready { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertTrue(restored.index.ready)
        XCTAssertEqual(restored.state.active, session.state.active)
        XCTAssertEqual(restored.state.active.pages[0].first?.name, "Custom")
    }
}

extension InitialLayoutTests {
    func testClassificationAndStableOrdering() {
        let safari = AppRecord(path: "/Applications/Safari.app", name: "Browser", bundleID: "com.apple.Safari", system: true)
        let store = AppRecord(path: "/System/Applications/App Store.app", name: "商店", bundleID: "com.apple.AppStore", system: true)
        let apps = ["/B", "/C", "/A"].map { AppRecord(path: $0, name: $0 == "/C" ? "Tool 10" : "Tool 2", bundleID: "com.apple.Safari") }
        let tools = ["Terminal", "ActivityMonitor"].map { AppRecord(path: "/System/Applications/Utilities/\($0).app", name: $0, bundleID: "com.apple.\($0)", system: true) }
        let games = ["games", "board-games"].map { AppRecord(path: "/\($0)", name: $0, bundleID: $0, category: "public.app-category.\($0)") }
        let helper = AppRecord(path: "/Helper", name: "Hidden", bundleID: "hidden", filtered: true)
        var state = Workspace()
        state.reconcile([])
        XCTAssertTrue(state.awaitingInitialLayout)
        state.reconcile([helper, safari, store] + apps + tools + games)
        XCTAssertEqual(state.active.pages.count, 2)
        XCTAssertEqual(state.active.pages[0].prefix(2).map(\.id), [store.id, safari.id])
        XCTAssertEqual(state.active.pages[0].filter(\.isFolder).map { Set($0.children) }, [Set(tools.map(\.id)), Set(games.map(\.id))])
        XCTAssertEqual(state.active.pages.last?.map(\.id), [apps[2].id, apps[0].id, apps[1].id])
        XCTAssertTrue(state.valid())
        state.reconcile([games[0], tools[0], helper], reset: true)
        XCTAssertEqual(state.active.appIDs, [tools[0].id, games[0].id])
        XCTAssertTrue(state.active.pages.joined().allSatisfy { !$0.isFolder })
    }

    func testConservativeMigrationAndReset() throws {
        let app = AppRecord(path: "/App", name: "App", bundleID: "test")
        var state = Workspace()
        state.active.columns = 9
        state.active.rows = 6
        state.reconcile([app])
        XCTAssertEqual(state.active.appIDs, [app.id])
        state.active.remove([app.id])
        state.reconcile([app])
        XCTAssertTrue(state.active.appIDs.isEmpty)
        state.presets.append(Layout(name: "Extra"))
        state.panel.move([app.id], to: .end(0))
        let old = try JSONDecoder().decode(Workspace.self, from: JSONEncoder().encode(state))
        state.reconcile([app], reset: true)
        XCTAssertEqual(state.active.appIDs, [app.id])
        XCTAssertEqual(state.active.columns, 9)
        XCTAssertEqual(state.active.rows, 6)
        XCTAssertEqual(state.presets.last, old.presets.last)
        XCTAssertEqual(state.panel, old.panel)
        state.begin(quick: false, empty: true)
        let draft = state
        state.reconcile([app], reset: true)
        XCTAssertEqual(state, draft)
    }
}
