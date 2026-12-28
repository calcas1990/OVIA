import XCTest
import Carbon
@testable import OVIA

final class LayoutTests: XCTestCase {
    private let a = UUID(), b = UUID(), c = UUID(), d = UUID(), e = UUID()

    func testBatchMovePaginationAndGaps() {
        var layout = Layout()
        layout.move([a,b,c,d,a], to: .end(0))
        XCTAssertEqual(layout.appIDs, [a,b,c,d])
        layout.move([c,a], to: .before(b))
        XCTAssertEqual(layout.appIDs, [c,a,b,d])
        layout.move([a], to: .after(d))
        XCTAssertEqual(layout.appIDs, [c,b,d,a])
        layout.move([a,b], to: .slot(1, 2))
        XCTAssertEqual(layout.pages[1].map(\.isGap), [true,true,false,false])
        layout.move([c], to: .slot(1, 1))
        XCTAssertEqual(layout.pages[1].map(\.isGap), [true,false,false,false])
        layout.defaultPage = 1
        layout.pages.append([])
        layout.move([d], to: .end(1))
        XCTAssertEqual(layout.pages.count, 2)
        XCTAssertEqual(layout.defaultPage, 1)
        XCTAssertEqual(layout.appIDs, [c,a,b,d])
        layout.move([a], to: .slot(1, 9), allowGaps: false)
        XCTAssertEqual(layout.pages[1], [Tile(id: a)])
        XCTAssertTrue(layout.valid())
    }

    func testFolderTransactions() throws {
        var layout = Layout()
        layout.move([a,b,c,d,e], to: .end(0))
        layout.move([c,d], to: .group(b, "设计"))
        let folder = try XCTUnwrap(layout.pages[0].first(where: \.isFolder)?.id)
        layout.move([b], to: .inside(folder, 3))
        XCTAssertEqual(layout.pages[0][1].children, [c,d,b])
        let committed = layout
        var preview = committed
        preview.move([d,b], to: .after(e))
        XCTAssertEqual(preview.pages[0][1], Tile(id: c))
        XCTAssertEqual(preview.appIDs, [a,c,e,d,b])
        XCTAssertEqual(committed.pages[0][1].name, "设计")
        layout.move([b], to: .group(e, "日常"))
        let other = layout.pages[0][2].id
        let beforeInvalid = layout
        layout.move([folder], to: .inside(other, 1))
        layout.move([c], to: .before(UUID()))
        layout.move([c], to: .inside(other, -1))
        layout.move([folder], to: .group(e, ""))
        XCTAssertEqual(layout, beforeInvalid)
        layout.move([c], to: .inside(other, 1))
        XCTAssertEqual(layout.pages[0][1], Tile(id: d))
        XCTAssertEqual(layout.pages[0][2].children, [e,c,b])
        layout.move([other], to: .before(a))
        layout.remove([c])
        XCTAssertEqual(layout.pages[0][0].children, [e,b])
        layout.remove([e,b])
        XCTAssertEqual(layout.appIDs, [a,d])
        XCTAssertTrue(layout.valid())
    }

    func testLockHiddenAndInvalidInput() {
        var layout = Layout()
        layout.hidden.insert(a)
        layout.move([a,b,c], to: .end(0))
        XCTAssertFalse(layout.hidden.contains(a))
        layout.locked = true
        let prior = layout
        layout.remove([b])
        layout.move([c], to: .before(a))
        XCTAssertEqual(layout, prior)
        layout.pages[0].append(Tile(id: a))
        XCTAssertFalse(layout.valid())
        layout = prior
        layout.pages[0][0].children = [UUID()]
        XCTAssertFalse(layout.valid())
        layout = prior
        layout.columns = Int.max
        XCTAssertFalse(layout.valid())
    }

    func testSlotPreservesExplicitPositionAndDefaultPage() {
        var layout = Layout()
        layout.move([a,b], to: .end(0))
        layout.defaultPage = 1
        layout.move([a], to: .slot(0, 2))
        XCTAssertEqual(layout.defaultPage, 1)
        XCTAssertEqual(layout.pages[0].last?.id, a)
        XCTAssertEqual(layout.pages[0].map(\.isGap), [false,true,false])
        layout.move([b], to: .slot(0, 1))
        XCTAssertEqual(layout.pages[0].map(\.isGap), [true,false,false])
        layout.move([a,b], to: .end(1))
        XCTAssertEqual(layout.pages.count, 1)
        XCTAssertEqual(layout.appIDs, [a,b])
    }

    func testManyMovesKeepIdentity() {
        var layout = Layout()
        let ids = (0..<500).map { _ in UUID() }
        layout.move(ids, to: .end(0))
        for i in 1..<500 {
            let target = layout.pages[0][0].id
            layout.move([ids[i]], to: i.isMultiple(of: 3) ? .group(target, "x") : .after(target))
            layout.move([ids[i-1]], to: .end(0))
        }
        XCTAssertEqual(Set(layout.appIDs), Set(ids))
        XCTAssertTrue(layout.valid())
    }
}

final class StoreTests: XCTestCase {
    private var directory: URL!
    private var store: LayoutStore<Layout>!

    override func setUpWithError() throws {
        directory = TestPaths.unique("Store")
        store = LayoutStore(directory: directory, validate: { $0.valid() })
    }

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    func testRelaunchBackupAndCorruptDataRecovery() throws {
        XCTAssertNil(try store.load())
        var layout = Layout()
        layout.move([UUID(), UUID()], to: .end(0))
        let initial = layout
        try store.save(initial, automatic: true)
        layout.move([initial.appIDs[0]], to: .group(initial.appIDs[1], "常用"))
        try store.save(layout, automatic: true)
        let reopened = LayoutStore<Layout>(directory: directory, validate: { $0.valid() })
        XCTAssertEqual(try reopened.load(), layout)
        try Data("{".utf8).write(to: directory.appendingPathComponent("state.json"))
        XCTAssertEqual(try reopened.load(), initial)
        try reopened.save(initial, automatic: true)
        XCTAssertEqual(try store.load(), initial)
        try reopened.backup(layout)
        XCTAssertEqual(try reopened.read(XCTUnwrap(reopened.history().first)), layout)
    }

    func testImportExportAndInvalidWrite() throws {
        let original = Layout()
        try store.save(original, automatic: false)
        let file = directory.appendingPathComponent("transfer.json")
        try store.export(original, to: file)
        XCTAssertEqual(try store.read(file), original)
        var invalid = original
        invalid.pages = []
        XCTAssertThrowsError(try store.save(invalid, automatic: true))
        XCTAssertEqual(try store.load(), original)
        try Data("broken".utf8).write(to: file)
        XCTAssertThrowsError(try store.read(file))
        let old = try JSONEncoder().encode(original)
        try old.write(to: file)
        XCTAssertEqual(try store.read(file), original)
        try Data(#"{"schemaVersion":100}"#.utf8).write(to: file)
        XCTAssertThrowsError(try store.read(file))
        XCTAssertEqual(try store.load(), original)
    }

    func testInterruptedSnapshotAndStaleWriter() throws {
        let sample = Layout()
        try store.save(sample, automatic: true)
        let reader = LayoutStore<Layout>(directory: directory, validate: { $0.valid() })
        XCTAssertEqual(try reader.load(), sample)
        let blocked = directory.appendingPathComponent("History")
        try Data("occupied".utf8).write(to: blocked)
        XCTAssertThrowsError(try store.save(Layout(), automatic: true))
        XCTAssertEqual(try store.load(), sample)
        try store.save(Layout(), automatic: false)
        XCTAssertThrowsError(try reader.save(sample, automatic: true))
        XCTAssertNotEqual(try reader.load(), sample)
    }

    func testBoundedHistoryAndFutureVersionProtection() throws {
        let sample = Layout()
        try store.backup(sample)
        for _ in 0..<25 { try store.save(Layout(), automatic: true) }
        XCTAssertEqual(store.history().count, 21)
        XCTAssertEqual(try store.read(XCTUnwrap(store.history().last)), sample)
        let file = directory.appendingPathComponent("state.json")
        let future = Data(#"{"schemaVersion":23}"#.utf8)
        try future.write(to: file)
        XCTAssertThrowsError(try store.load())
        XCTAssertThrowsError(try store.save(sample, automatic: true))
        XCTAssertEqual(try Data(contentsOf: file), future)
    }

    func testAutoBackupThrottlingDeduplicationVisualExclusionAndClearHistory() throws {
        var fakeClock = Date(timeIntervalSince1970: 1_700_000_000)
        let wsStore = LayoutStore<Workspace>(
            directory: directory,
            validate: { $0.valid() },
            autoBackupMinInterval: 300,
            now: { fakeClock },
            isSubstantiveChange: Workspace.hasSubstantiveLayoutChange
        )

        var ws = Workspace()
        let app1 = UUID(), app2 = UUID(), app3 = UUID()
        ws.active.move([app1], to: .end(0))
        try wsStore.save(ws, automatic: true)
        XCTAssertEqual(wsStore.history().count, 0)

        // Pure appearance / slider tweaks must NOT create auto backups
        ws.preferences.opacity = 0.4
        ws.active.icon = 88
        ws.frames["window"] = CGRect(x: 10, y: 10, width: 900, height: 640)
        try wsStore.save(ws, automatic: true)
        XCTAssertEqual(wsStore.history().count, 0)

        // First substantive change writes exactly 1 auto backup
        ws.active.move([app2], to: .end(0))
        try wsStore.save(ws, automatic: true)
        XCTAssertEqual(wsStore.history().count, 1)

        // Repeated substantive changes within 5-minute throttle window must NOT spam backups
        fakeClock = fakeClock.addingTimeInterval(60)
        ws.active.move([app3], to: .end(0))
        try wsStore.save(ws, automatic: true)
        XCTAssertEqual(wsStore.history().count, 1)

        // After 5 minutes (>= 300s), next substantive change writes a new backup
        fakeClock = fakeClock.addingTimeInterval(300)
        ws.active.remove([app3])
        try wsStore.save(ws, automatic: true)
        XCTAssertEqual(wsStore.history().count, 2)

        // Clearing history deletes all snapshots while keeping state.json intact
        try wsStore.clearHistory()
        XCTAssertTrue(wsStore.history().isEmpty)
        XCTAssertEqual(try wsStore.load(), ws)
    }
}

final class EntryPointTests: XCTestCase {
    func testShortcutKeyValidation() throws {
        XCTAssertEqual(Shortcut().code, UInt32(kVK_ANSI_O))
        XCTAssertNil(Shortcut(key: "Q", modifiers: UInt32(controlKey | cmdKey)).code)
        XCTAssertNil(Shortcut(key: "F", modifiers: UInt32(controlKey | cmdKey)).code)
        XCTAssertNil(Shortcut(key: "A", modifiers: 0).code)
        XCTAssertNil(Shortcut(key: "invalid").code)
        let value = Shortcut(key: "F10")
        XCTAssertEqual(try JSONDecoder().decode(Shortcut.self, from: JSONEncoder().encode(value)), value)
    }

    @MainActor
    func testLoginAppleEventClassification() {
        XCTAssertFalse(LoginSwitch.isLoginEvent(nil))
        let open = NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass),
            eventID: AEEventID(kAEOpenApplication), targetDescriptor: nil,
            returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        XCTAssertFalse(LoginSwitch.isLoginEvent(open))
        open.setParam(NSAppleEventDescriptor(enumCode: keyAELaunchedAsServiceItem), forKeyword: keyAEPropData)
        XCTAssertFalse(LoginSwitch.isLoginEvent(open))
        open.setParam(NSAppleEventDescriptor(enumCode: keyAELaunchedAsLogInItem), forKeyword: keyAEPropData)
        XCTAssertTrue(LoginSwitch.isLoginEvent(open))
    }
}
