import XCTest
@testable import OVIA

final class IndexTests: XCTestCase {
    private func app(_ path: String, identity: String, name: String = "访达") -> AppRecord {
        var item = AppRecord(path: path, name: name, bundleID: "test.suite")
        item.fileID = identity
        return item
    }

    func testStableIdentityAndOfflineVersions() throws {
        let current = app("/Apps/One.app", identity: "volume:1")
        let older = app("/Apps/Two.app", identity: "volume:2")
        var catalog = CatalogSnapshot()
        catalog.merge([current, older], scopes: ["/Apps"])
        XCTAssertEqual(catalog.records.count, 2)
        catalog.merge([app("/Apps/Renamed.app", identity: "volume:1")], scopes: ["/Apps"])
        XCTAssertEqual(catalog.records[current.id]?.path, "/Apps/Renamed.app")
        XCTAssertEqual(catalog.records[older.id]?.available, false)
        catalog.merge([app("/Apps/Two.app", identity: "volume:3")], scopes: ["/Apps/Two.app"])
        XCTAssertEqual(catalog.records[older.id]?.available, true)
        XCTAssertEqual(catalog.records[current.id]?.available, true)
        XCTAssertEqual(catalog.records.count, 2)
        let bytes = try JSONEncoder().encode(catalog)
        XCTAssertEqual(try JSONDecoder().decode(CatalogSnapshot.self, from: bytes), catalog)
    }

    func testSearchAndAliases() {
        let mail = app("/Apps/Mail.app", identity: "1", name: "邮件")
        let calendar = app("/Apps/Calendar.app", identity: "2", name: "日历")
        var results = SearchIndex(records: [calendar, mail])
        for term in ["邮", "YOUJIAN", "yj", "maiL", "ml"] {
            XCTAssertEqual(results.find(term, aliases: [:]), [mail.id])
        }
        XCTAssertEqual(results.find("日历", aliases: [mail.id: "日历扩展"]), [calendar.id, mail.id])
        XCTAssertEqual(results.find("xj", aliases: [mail.id: "信件"]), [mail.id])
        XCTAssertTrue(results.find("xj", aliases: [:]).isEmpty)
    }

    func testSystemFinderPackage() throws {
        let url = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")
        XCTAssertTrue(AppDiscovery.defaults.contains(url))
        let finder = try XCTUnwrap(AppDiscovery.read(url))
        XCTAssertEqual(finder.bundleID, "com.apple.finder")
        XCTAssertFalse(finder.filtered)
    }

    func testRealApplicationMetadata() throws {
        let source = URL(fileURLWithPath: "/System/Applications/Calculator.app")
        let item = try XCTUnwrap(AppDiscovery.read(source))
        XCTAssertEqual(item.bundleID, "com.apple.calculator")
        XCTAssertTrue(item.system)
        XCTAssertFalse(item.filtered)
        XCTAssertFalse(item.name.isEmpty)
        XCTAssertNil(AppDiscovery.read(URL(fileURLWithPath: "/System/Applications")))
    }

    func testRestrictedRootsAndNestedUpdates() {
        for path in ["/", "/Applications/Projects", "/Users/example/Documents/PROJECTS/Hidden/Subfolder",
                     "/System/Volumes/Data/Users/example/Documents/Projects", "/Applications/Other/../Projects",
                     "/var/tmp/ExcludedByParentLink"] {
            XCTAssertFalse(AppDiscovery.permitted(URL(fileURLWithPath: path, isDirectory: true)), path)
        }
        XCTAssertTrue(AppDiscovery.permitted(URL(fileURLWithPath: "/Applications")))
        let item = "/System/Volumes/Data/Applications/One.app/Contents/Helpers/Inner.app"
        XCTAssertEqual(AppDiscovery.scopeForEvent(item, roots: ["/Applications"]), "/Applications/One.app")
        XCTAssertNil(AppDiscovery.scopeForEvent("/Applications Other/One.app", roots: ["/Applications"]))
    }

    func testOfflineDoesNotRemoveRecords() {
        let entry = app("/Volumes/External/Test.app", identity: "external:1")
        var catalog = CatalogSnapshot()
        catalog.merge([entry], scopes: ["/Volumes/External"])
        catalog.merge([], scopes: ["/Volumes/External"])
        XCTAssertEqual(catalog.records.count, 1)
        XCTAssertEqual(catalog.records[entry.id]?.available, false)
        catalog.merge([app(entry.path, identity: entry.fileID)], scopes: ["/Volumes/External"])
        XCTAssertEqual(catalog.records[entry.id]?.available, true)
        XCTAssertEqual(catalog.records.count, 1)
    }

    func testCorruptCatalogKeepsIdentityAndRefusesFutureSchema() throws {
        let root = TestPaths.unique("Index")
        let catalog = CatalogStorage(directory: root)
        _ = try catalog.open()
        let app = URL(fileURLWithPath: "/System/Applications/Calculator.app")
        let id = try XCTUnwrap(catalog.process(.add([app, app]))?.added.first)
        let file = root.appendingPathComponent("Applications.json")
        try Data("bad-json".utf8).write(to: file, options: .atomic)
        let recovered = try XCTUnwrap(CatalogStorage(directory: root).open())
        XCTAssertEqual(recovered.records[id]?.manual, true)
        XCTAssertEqual(recovered.records.count, 1)
        let data = Data(#"{"schemaVersion":99,"replacedRecordFormat":true}"#.utf8)
        try data.write(to: file, options: .atomic)
        XCTAssertThrowsError(try CatalogStorage(directory: root).open())
        XCTAssertEqual(try Data(contentsOf: file), data)
    }
}
