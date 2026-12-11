import CoreServices
import Foundation

public struct FileEvent: Sendable {
    public let path: String
    public let mustScanSubDirs: Bool
}

/// One FSEvents stream over several paths. The handler runs on a private serial queue.
public final class FileWatcher: @unchecked Sendable {
    private let paths: [String]
    private let latency: Double
    private let handler: @Sendable ([FileEvent]) -> Void
    private let queue = DispatchQueue(label: "gitviewer.fsevents")
    private var stream: FSEventStreamRef?

    public init(paths: [String], latency: Double = 0.3, handler: @escaping @Sendable ([FileEvent]) -> Void) {
        self.paths = paths
        self.latency = latency
        self.handler = handler
    }

    public func start() {
        guard stream == nil, !paths.isEmpty else { return }
        var ctx = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                       retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, rawPaths, flags, _ in
            guard let info else { return }
            let me = Unmanaged<FileWatcher>.fromOpaque(info).takeUnretainedValue()
            let paths = Unmanaged<CFArray>.fromOpaque(rawPaths).takeUnretainedValue() as? [String] ?? []
            let mustScan = FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs)
            let events = (0..<min(count, paths.count)).map { i in
                var p = paths[i]
                if p.count > 1 && p.hasSuffix("/") { p.removeLast() }
                return FileEvent(path: p, mustScanSubDirs: flags[i] & mustScan != 0)
            }
            me.handler(events)
        }
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes
            | kFSEventStreamCreateFlagNoDefer | kFSEventStreamCreateFlagWatchRoot)
        guard let s = FSEventStreamCreate(nil, callback, &ctx, paths as CFArray,
                                          FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency, flags) else { return }
        FSEventStreamSetDispatchQueue(s, queue)
        FSEventStreamStart(s)
        stream = s
    }

    public func stop() {
        guard let s = stream else { return }
        FSEventStreamStop(s)
        FSEventStreamInvalidate(s)
        FSEventStreamRelease(s)
        stream = nil
    }

    deinit { stop() }
}
