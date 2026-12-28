import XCTest
import AppKit
@testable import OVIA

#if !DEBUG
final class StressTests: XCTestCase {
    @MainActor func testRepeatedPresentation() async throws {
        let root = TestPaths.root
        let session = Session(directory:root.appendingPathComponent("Work/Bench-\(UUID())"))
        let host = Controller()
        host.s = session; session.host = host
        session.state.preferences.pinned = true
        session.start()
        for _ in 0..<100 where !session.index.ready { try await Task.sleep(for:.milliseconds(80)) }
        XCTAssertTrue(session.index.ready)
        let installed = session.state.active.appIDs
        XCTAssertGreaterThan(installed.count,10)
        var result = [String]()
        let timer = { ProcessInfo.processInfo.systemUptime }
        let start = timer()
        for _ in 0..<100 { _ = session.index.search("jsq",aliases:[:]) }
        result.append("search mean ms \((timer()-start)*10), installed \(installed.count)")
        var durations = [Double]()
        var dismissals = [Double]()
        weak var first:NSWindow?
        weak var firstContent:NSView?
        let original = session.state.active
        for n in 1...100 {
            let begin = timer()
            host.show(.window)
            let w = try XCTUnwrap(host.main)
            if n == 1 { first = w; firstContent = w.contentView } else { XCTAssertTrue(first === w) }
            w.displayIfNeeded()
            durations.append((timer()-begin)*1000)
            XCTAssertTrue(w.isVisible)
            try await Task.sleep(for:.milliseconds(175))
            if n % 10 == 0 {
                result.append("window \(n) visible footprint MiB \(footprint())")
                w.setContentSize(CGSize(width:590,height:440))
                w.setContentSize(CGSize(width:940,height:648))
            }
            let hideStart = timer()
            host.dismiss()
            while host.main != nil && timer() - hideStart < 1 {
                try await Task.sleep(for: .milliseconds(8))
            }
            dismissals.append((timer() - hideStart) * 1000)
            XCTAssertNil(host.main)
            if n % 10 == 0 { result.append("hidden \(n) footprint MiB \(footprint())") }
        }
        dismissals.sort()
        result.append("window hide median ms \(dismissals[50]), p95 \(dismissals[95]), max \(dismissals[99])")
        durations.sort()
        result.append("controller show through displayIfNeeded median ms \(durations[50]) p95 \(durations[95])")
        XCTAssertEqual(session.layout,original)
        try await Task.sleep(for:.seconds(13))
        result.append("12s cleanup window alive \(first != nil), content alive \(firstContent != nil)")
        XCTAssertFalse(first?.isVisible == true)
        XCTAssertNil(firstContent?.window)
        XCTAssertNil(first?.delegate)
        result.append("after release footprint MiB \(footprint())")
        host.show(.window)
        session.move([installed[1]],to:.group(installed[0],"Group"))
        let group = try XCTUnwrap(session.layout.pages[0].first(where:\.isFolder))
        for _ in 0..<12 {
            session.folder = group.id
            try await Task.sleep(for:.milliseconds(260))
            session.folder = nil
            try await Task.sleep(for:.milliseconds(260))
        }
        session.undo(redo:false)
        XCTAssertEqual(session.layout,original)
        var other = original
        other.id = UUID()
        other.pages[0].reverse()
        session.state.presets.append(other)
        for i in 0..<30 {
            host.select(i.isMultiple(of:2) ? other.id : original.id)
            try await Task.sleep(for:.milliseconds(60))
        }
        XCTAssertEqual(session.layout,original)
        for _ in 0..<4 {
            host.organize(quick:false,empty:true)
            session.add(Array(installed.prefix(8)))
            try await Task.sleep(for:.milliseconds(180))
            host.endEdit(save:false)
            try await Task.sleep(for:.milliseconds(180))
            XCTAssertEqual(session.layout,original)
        }
        host.closeSurfaces()
        result.append("after further presentations original window alive \(first != nil), content alive \(firstContent != nil)")
        result.append("12 folder cycles, 30 switches, 4 edits cancelled, state valid \(session.state.valid())")
        session.state.preferences.animate = false
        session.state.panel.move(Array(installed.prefix(6)), to: .end(0))
        for i in 1...100 {
            host.show(.quick)
            let panel = try XCTUnwrap(host.main)
            panel.displayIfNeeded()
            XCTAssertTrue(panel.isVisible)
            host.dismiss()
            XCTAssertNil(host.main)
            try await Task.sleep(for: .milliseconds(16))
            if i % 20 == 0 { result.append("panel \(i) footprint MiB \(footprint())") }
        }
        host.closeSurfaces()
        for _ in 0..<4 {
            host.organize(quick: false)
            host.endEdit(save: true)
            XCTAssertFalse(session.editing)
            XCTAssertTrue(session.state.valid())
        }
        host.closeSurfaces()
        let records = (1...640).map { AppRecord(path: "/Fixture/\($0)", name: "App \($0)", bundleID: "test.\($0)") }
        var large = Workspace()
        let begin = timer()
        large.reconcile(records)
        XCTAssertEqual(large.active.appIDs.count, 640)
        XCTAssertTrue(large.valid())
        result.append("640 apps initial layout ms \((timer()-begin)*1000)")
        var search = SearchIndex(records: records)
        let queryStart = timer()
        for _ in 0..<100 { XCTAssertFalse(search.find("App 6", aliases: [:]).isEmpty) }
        result.append("640 apps search mean ms \((timer()-queryStart)*10), 4 edits saved")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("03_Reports/Performance"), withIntermediateDirectories: true)
        try result.joined(separator:"\n").write(to:root.appendingPathComponent("03_Reports/Performance/window-stress.txt"),atomically:true,encoding:.utf8)
    }

    func footprint() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue:info)/MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to:&info) { p in
            p.withMemoryRebound(to:integer_t.self,capacity:Int(count)) {
                task_info(mach_task_self_,task_flavor_t(TASK_VM_INFO),$0,&count)
            }
        }
        return result == KERN_SUCCESS ? Double(info.phys_footprint)/1048576 : -1
    }
}
#endif
