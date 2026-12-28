import CoreServices
import Foundation

/// Dispatches coalesced paths; no polling or observation of other applications' activity.
final class ApplicationEvents {
    private final class Callback {
        let notify: ([String]?) -> Void
        init(_ notify: @escaping ([String]?) -> Void) { self.notify = notify }
    }
    private var stream: FSEventStreamRef?
    private var watched = Set<String>()

    @discardableResult
    func watch(_ paths: Set<String>, notify: @escaping ([String]?) -> Void) -> Bool {
        if stream != nil, watched == paths { return true }
        stop()
        guard !paths.isEmpty else { return true }
        let box = Callback(notify)
        var context = FSEventStreamContext(
            version: 0, info: Unmanaged.passUnretained(box).toOpaque(),
            retain: { ptr in
                guard let ptr else { return nil }
                return UnsafeRawPointer(Unmanaged<Callback>.fromOpaque(ptr).retain().toOpaque())
            },
            release: { ptr in if let ptr { Unmanaged<Callback>.fromOpaque(ptr).release() } },
            copyDescription: nil
        )
        let flags = kFSEventStreamCreateFlagWatchRoot | kFSEventStreamCreateFlagUseCFTypes
            | kFSEventStreamCreateFlagIgnoreSelf | kFSEventStreamCreateFlagFileEvents
        let created = withExtendedLifetime(box) {
            FSEventStreamCreate(nil, { _, info, count, rawPaths, flags, _ in
                guard let info else { return }
                let receiver = Unmanaged<Callback>.fromOpaque(info).takeUnretainedValue()
                let dropped = UInt32(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagRootChanged)
                if (0..<count).contains(where: { flags[$0] & dropped != 0 }) {
                    receiver.notify(nil)
                } else {
                    receiver.notify(Unmanaged<NSArray>.fromOpaque(rawPaths).takeUnretainedValue() as? [String])
                }
            }, &context, Array(paths) as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.5, UInt32(flags))
        }
        guard let created else { return false }
        FSEventStreamSetDispatchQueue(created, .main)
        guard FSEventStreamStart(created) else {
            FSEventStreamInvalidate(created)
            FSEventStreamRelease(created)
            return false
        }
        stream = created
        watched = paths
        return true
    }

    func stop() {
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            self.stream = nil
        }
    }

    deinit { stop() }
}
