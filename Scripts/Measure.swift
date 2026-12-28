import AppKit

// A local observer for the specific test instance. No screen pixels or input monitoring.
let args = CommandLine.arguments
guard args.count == 5 else { exit(2) }
let appURL = URL(fileURLWithPath:args[1]).standardizedFileURL
let data = URL(fileURLWithPath:args[2]).standardizedFileURL
let cycles = Int(args[3]) ?? 0
let idle = Int(args[4]) ?? 0
guard appURL.path.hasSuffix("/OVIA.app"),
      NSRunningApplication.runningApplications(withBundleIdentifier:"local.ovia.OVIA").isEmpty else { exit(3) }
let now = { ProcessInfo.processInfo.systemUptime }
func run(_ command:String,_ arguments:[String]) throws -> String {
    let p = Process()
    p.executableURL = URL(fileURLWithPath:command)
    p.arguments = arguments
    let pipe = Pipe()
    p.standardOutput = pipe
    try p.run()
    let result = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(),as:UTF8.self)
    p.waitUntilExit()
    guard p.terminationStatus == 0 else { throw CocoaError(.executableLoad) }
    return result
}
func pause(_ seconds:Double) { RunLoop.main.run(until:Date(timeIntervalSinceNow:seconds)) }
func record(_ values:Any...) {
    print(values.map { String(describing:$0) }.joined(separator:" "))
    fflush(stdout)
}
let start = now()
let config = NSWorkspace.OpenConfiguration()
config.createsNewApplicationInstance = true
config.environment = ["OVIA_DATA":data.path]
var instance:NSRunningApplication?
NSWorkspace.shared.openApplication(at:appURL,configuration:config) { app,error in
    if error != nil { exit(4) }
    instance = app
}
while instance == nil && now()-start < 10 { pause(0.002) }
guard let app = instance, app.bundleURL?.standardizedFileURL == appURL else { exit(5) }
let pid = app.processIdentifier
func visible() -> Bool {
    let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]] ?? []
    return info.contains {
        guard $0["kCGWindowOwnerPID"] as? Int32 == pid,
              let bounds = $0["kCGWindowBounds"] as? [String:Double] else { return false }
        return bounds["Width",default:0] >= 200 && bounds["Height",default:0] > 75
    }
}
func waitFor(_ state:Bool) -> Bool {
    let t = now()
    while visible() != state {
        if now() - t > 3 { return false }
        pause(0.004)
    }
    return true
}
func stats(_ label:String) throws {
    let value = try run("/bin/ps",["-p",String(pid),"-o","rss=,%cpu=,time="])
    record(label,"rssKiB cpu% cpuTime",value.trimmingCharacters(in:.whitespacesAndNewlines))
}
func toggle(_ state:Bool) throws -> Double {
    let t = now()
    NSWorkspace.shared.openApplication(at:appURL,configuration:.init()) { running,error in
        if error != nil || running?.processIdentifier != pid { record("reopen error") }
    }
    guard waitFor(state) else { record("toggle failed",state,visible()); throw CocoaError(.executableRuntimeMismatch) }
    return (now()-t)*1000
}
do {
    let result = waitFor(true)
    record("pid",pid,"initialVisible",result,"elapsedMs",(now()-start)*1000)
    pause(1.6)
    try stats("display")
    guard result else { throw CocoaError(.executableRuntimeMismatch) }
    _ = try toggle(false)
    pause(1)
    try stats("hidden")
    var times = [Double]()
    for i in 1...max(1,cycles) {
        times.append(try toggle(true))
        pause(0.19)
        _ = try toggle(false)
        pause(0.05)
        if i % 10 == 0 { try stats("cycles \(i)") }
    }
    times.sort()
    record("wakeupMs median",times[times.count/2],"p95",times[Int(Double(times.count)*0.95)],"max",times.last!)
    pause(2)
    try stats("idleStart")
    for i in 0..<idle { pause(1); if (i+1)%10 == 0 { try stats("idle \(i+1)") } }
    try stats("idleEnd")
    record("terminated",app.terminate())
} catch {
    record("error",error)
    _ = app.terminate()
    exit(1)
}
